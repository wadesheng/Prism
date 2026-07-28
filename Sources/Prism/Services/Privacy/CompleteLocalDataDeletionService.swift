import Foundation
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
    private let preferences: any LocalDataComponentDeleting
    private let systemRegistrations: any LocalDataComponentDeleting

    init(
        storage: any LocalDataComponentDeleting,
        preferences: any LocalDataComponentDeleting,
        systemRegistrations: any LocalDataComponentDeleting = NoopLocalDataComponentPurger()
    ) {
        self.storage = storage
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
