import Foundation
import LocalAuthentication
import Security
import ServiceManagement
import UserNotifications

enum LocalDataDeletionConfirmation {
    static let requiredPhrase = "永久删除"

    static func isValid(_ value: String) -> Bool {
        value == requiredPhrase
    }
}

enum LocalDataDeletionComponent: String, CaseIterable, Hashable, Sendable {
    case storage
    case keychain
    case preferences
    case systemRegistrations
}

enum LocalDataDeletionError: Error, Equatable, Sendable {
    case incomplete(Set<LocalDataDeletionComponent>)
}

protocol LocalDataComponentDeleting: Sendable {
    func delete() async throws
}

struct CompleteLocalDataDeletionService: Sendable {
    private let storage: any LocalDataComponentDeleting
    private let keychain: any LocalDataComponentDeleting
    private let preferences: any LocalDataComponentDeleting
    private let systemRegistrations: any LocalDataComponentDeleting

    init(
        storage: any LocalDataComponentDeleting,
        keychain: any LocalDataComponentDeleting,
        preferences: any LocalDataComponentDeleting,
        systemRegistrations: any LocalDataComponentDeleting = NoopLocalDataComponentPurger()
    ) {
        self.storage = storage
        self.keychain = keychain
        self.preferences = preferences
        self.systemRegistrations = systemRegistrations
    }

    static func live(
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) throws -> Self {
        guard let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first, let bundleIdentifier, !bundleIdentifier.isEmpty else {
            throw LocalDataDeletionError.incomplete([.storage, .preferences])
        }
        return Self(
            storage: PrismStoragePurger(applicationSupportURL: applicationSupportURL),
            keychain: SecurityPrismKeychainPurger(),
            preferences: PrismPreferencesPurger(
                defaults: defaults,
                domainName: bundleIdentifier
            ),
            systemRegistrations: PrismSystemRegistrationPurger()
        )
    }

    func deleteAll() async throws {
        var incomplete: Set<LocalDataDeletionComponent> = []
        for (component, purger) in [
            (LocalDataDeletionComponent.storage, storage),
            (.keychain, keychain),
            (.preferences, preferences),
            (.systemRegistrations, systemRegistrations)
        ] {
            do {
                try await purger.delete()
            } catch {
                incomplete.insert(component)
            }
        }
        guard incomplete.isEmpty else {
            throw LocalDataDeletionError.incomplete(incomplete)
        }
    }
}

struct NoopLocalDataComponentPurger: LocalDataComponentDeleting {
    func delete() async throws {}
}

struct PrismSystemRegistrationPurger: LocalDataComponentDeleting {
    func delete() async throws {
        let identifiers = [ReminderNotificationPlan.summaryIdentifier]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        try await MainActor.run {
            let service = SMAppService.mainApp
            switch service.status {
            case .enabled, .requiresApproval:
                try service.unregister()
            case .notRegistered, .notFound:
                break
            @unknown default:
                try service.unregister()
            }
        }
    }
}

struct PrismStoragePurger: LocalDataComponentDeleting {
    private let storageURL: URL

    init(applicationSupportURL: URL) {
        storageURL = applicationSupportURL
            .standardizedFileURL
            .appendingPathComponent(AppBootstrap.storageDirectoryName, isDirectory: true)
    }

    func delete() async throws {
        let target = storageURL
        try await Task.detached(priority: .userInitiated) {
            let manager = FileManager.default
            guard manager.fileExists(atPath: target.path) else { return }
            try manager.removeItem(at: target)
        }.value
    }
}

enum PrismKeychainServices {
    static let distributionOnly = [
        KeychainLedgerKeyProvider.defaultService,
        KeychainMarketCacheKeyProvider.defaultService,
        KeychainIntelligenceCacheKeyProvider.defaultService,
        KeychainLocalDiagnosticsKeyManager.defaultService,
        KeychainProviderAPIKeyStore.defaultService,
        KeychainAdvisorReportKeyProvider.defaultService
    ]
    static let always = [
        KeychainOpenAIAdvisorCredentialStore.service,
        KeychainDeepSeekAdvisorCredentialStore.service,
        KeychainAdvisorReportEpochAnchor.service
    ]
    static let all = distributionOnly + always
}

enum PrismKeychainDeletionError: Error, Equatable, Sendable {
    case failed([Int32])
}

protocol PrismKeychainDeleting: Sendable {
    func delete(_ query: [CFString: Any]) -> OSStatus
}

struct SecurityPrismKeychainDeletionClient: PrismKeychainDeleting {
    func delete(_ query: [CFString: Any]) -> OSStatus {
        SecItemDelete(query as CFDictionary)
    }
}

struct SecurityPrismKeychainPurger: LocalDataComponentDeleting {
    private let client: any PrismKeychainDeleting
    private let services: [String]

    init(
        client: any PrismKeychainDeleting = SecurityPrismKeychainDeletionClient(),
        services: [String] = Self.servicesForCurrentBuild
    ) {
        self.client = client
        self.services = services
    }

    func delete() async throws {
        let client = client
        let services = services
        try await Task.detached(priority: .userInitiated) {
            var failures: [Int32] = []
            for service in services {
                let status = client.delete(Self.deleteQuery(service: service))
                if status != errSecSuccess && status != errSecItemNotFound {
                    failures.append(status)
                }
            }
            guard failures.isEmpty else {
                throw PrismKeychainDeletionError.failed(failures)
            }
        }.value
    }

    private static var servicesForCurrentBuild: [String] {
#if PRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN
        PrismKeychainServices.all
#else
        PrismKeychainServices.always
#endif
    }

    static func deleteQuery(service: String) -> [CFString: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrSynchronizable: false,
            kSecUseDataProtectionKeychain: true,
            kSecUseAuthenticationContext: context
        ]
    }
}

struct PrismPreferencesPurger: LocalDataComponentDeleting, @unchecked Sendable {
    private let defaults: UserDefaults
    private let domainName: String

    init(defaults: UserDefaults, domainName: String) {
        self.defaults = defaults
        self.domainName = domainName
    }

    func delete() async throws {
        defaults.removePersistentDomain(forName: domainName)
        defaults.synchronize()
    }
}
