import Foundation
import LocalAuthentication
import Security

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

    init(
        storage: any LocalDataComponentDeleting,
        keychain: any LocalDataComponentDeleting,
        preferences: any LocalDataComponentDeleting
    ) {
        self.storage = storage
        self.keychain = keychain
        self.preferences = preferences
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
            )
        )
    }

    func deleteAll() async throws {
        var incomplete: Set<LocalDataDeletionComponent> = []
        for (component, purger) in [
            (LocalDataDeletionComponent.storage, storage),
            (.keychain, keychain),
            (.preferences, preferences)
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
    static let all = [
        KeychainLedgerKeyProvider.defaultService,
        KeychainMarketCacheKeyProvider.defaultService,
        KeychainIntelligenceCacheKeyProvider.defaultService,
        KeychainProviderAPIKeyStore.defaultService
    ]
}

enum PrismKeychainDeletionError: Error, Equatable, Sendable {
    case failed([Int32])
}

struct SecurityPrismKeychainPurger: LocalDataComponentDeleting {
    func delete() async throws {
#if PRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN
        try await Task.detached(priority: .userInitiated) {
            var failures: [Int32] = []
            for service in PrismKeychainServices.all {
                let status = SecItemDelete(Self.deleteQuery(service: service) as CFDictionary)
                if status != errSecSuccess && status != errSecItemNotFound {
                    failures.append(status)
                }
            }
            guard failures.isEmpty else {
                throw PrismKeychainDeletionError.failed(failures)
            }
        }.value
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
