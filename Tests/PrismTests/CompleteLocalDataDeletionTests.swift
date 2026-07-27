import Foundation
import LocalAuthentication
import Security
import Testing
@testable import Prism

@Suite("Complete local data deletion")
struct CompleteLocalDataDeletionTests {
    private enum Failure: Error { case expected }

    @Test("Deletion attempts every component and reports the exact incomplete set")
    func attemptsEveryComponent() async {
        let storage = RecordingDeletionComponent(error: Failure.expected)
        let keychain = RecordingDeletionComponent()
        let preferences = RecordingDeletionComponent(error: Failure.expected)
        let systemRegistrations = RecordingDeletionComponent(error: Failure.expected)
        let service = CompleteLocalDataDeletionService(
            storage: storage,
            keychain: keychain,
            preferences: preferences,
            systemRegistrations: systemRegistrations
        )

        await #expect(throws: LocalDataDeletionError.incomplete([
            .storage, .preferences, .systemRegistrations
        ])) {
            try await service.deleteAll()
        }
        #expect(await storage.callCount == 1)
        #expect(await keychain.callCount == 1)
        #expect(await preferences.callCount == 1)
        #expect(await systemRegistrations.callCount == 1)
    }

    @Test("Complete deletion removes storage before Keychain anchors and keys")
    func deletionOrder() async throws {
        let order = DeletionOrderRecorder()
        let service = CompleteLocalDataDeletionService(
            storage: OrderedDeletionComponent(name: "storage", recorder: order),
            keychain: OrderedDeletionComponent(name: "keychain", recorder: order),
            preferences: OrderedDeletionComponent(name: "preferences", recorder: order),
            systemRegistrations: OrderedDeletionComponent(name: "system", recorder: order)
        )

        try await service.deleteAll()
        #expect(order.values == ["storage", "keychain", "preferences", "system"])
    }

    @Test("Storage deletion is exact, sibling-safe, and idempotent")
    func exactStorageScope() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-delete-\(UUID().uuidString)", isDirectory: true)
        let target = root.appendingPathComponent(AppBootstrap.storageDirectoryName, isDirectory: true)
        let sibling = root.appendingPathComponent("Do Not Delete", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        for managedFile in [
            "prism.sqlite3", "advisor-latest.enc", "advisor-history.enc",
            "daily-analysis-journal.enc",
        ] {
            try Data("managed Account data".utf8).write(
                to: target.appendingPathComponent(managedFile)
            )
        }
        let userExports = [
            "Account-Ledger.prismbackup", "Account-Ledger.json", "Account-Ledger.csv",
            "Advisor-Report.md", "Advisor-Report.html",
        ]
        for exportedFile in userExports {
            try Data("user-owned export".utf8).write(
                to: sibling.appendingPathComponent(exportedFile)
            )
        }
        defer { try? FileManager.default.removeItem(at: root) }

        let purger = PrismStoragePurger(applicationSupportURL: root)
        try await purger.delete()
        try await purger.delete()

        #expect(!FileManager.default.fileExists(atPath: target.path))
        for exportedFile in userExports {
            #expect(FileManager.default.fileExists(
                atPath: sibling.appendingPathComponent(exportedFile).path
            ))
        }

        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: sibling)
        try await purger.delete()
        #expect(!FileManager.default.fileExists(atPath: target.path))
        for exportedFile in userExports {
            #expect(FileManager.default.fileExists(
                atPath: sibling.appendingPathComponent(exportedFile).path
            ))
        }
    }

    @Test("Preference deletion removes only the configured persistent domain")
    func preferenceDomainScope() async throws {
        let domain = "com.wadesheng.Prism.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set("secret", forKey: "ledger.preference")
        defaults.set(
            Data("authorization".utf8),
            forKey: AdvisorDailyAnalysisPreferences.StorageKey.authorization
        )
        defaults.set(
            480,
            forKey: AdvisorDailyAnalysisPreferences.StorageKey.scheduleMinuteOfDay
        )
        defaults.set(
            Data("journal".utf8),
            forKey: AdvisorDailyExecutionJournal.StorageKey.records
        )
        UserDefaults.standard.set("safe", forKey: domain)
        defer {
            defaults.removePersistentDomain(forName: domain)
            UserDefaults.standard.removeObject(forKey: domain)
        }

        try await PrismPreferencesPurger(defaults: defaults, domainName: domain).delete()

        #expect(defaults.persistentDomain(forName: domain) == nil)
        #expect(UserDefaults.standard.string(forKey: domain) == "safe")
    }

    @Test("Keychain deletion uses device-only noninteractive queries for exact services")
    func keychainDeletionScope() {
        #expect(PrismKeychainServices.all == [
            KeychainLedgerKeyProvider.defaultService,
            KeychainMarketCacheKeyProvider.defaultService,
            KeychainIntelligenceCacheKeyProvider.defaultService,
            KeychainLocalDiagnosticsKeyManager.defaultService,
            KeychainProviderAPIKeyStore.defaultService,
            KeychainAdvisorReportKeyProvider.defaultService,
            KeychainOpenAIAdvisorCredentialStore.service,
            KeychainDeepSeekAdvisorCredentialStore.service,
            KeychainAdvisorReportEpochAnchor.service
        ])
        for service in PrismKeychainServices.all {
            let query = SecurityPrismKeychainPurger.deleteQuery(service: service)
            #expect(query[kSecClass] as? String == kSecClassGenericPassword as String)
            #expect(query[kSecAttrService] as? String == service)
            #expect(query[kSecAttrSynchronizable] as? Bool == false)
            #expect(query[kSecUseDataProtectionKeychain] as? Bool == true)
            #expect(query[kSecAttrAccount] == nil)
            let context = query[kSecUseAuthenticationContext] as? LAContext
            #expect(context?.interactionNotAllowed == true)
            #expect(query[kSecUseAuthenticationUI] == nil)
        }
    }

    @Test("Debug deletion always attempts both independent advisor credential services")
    func openAICredentialDeletionIsNotDistributionGated() async {
        let client = RecordingPrismKeychainDeletionClient(status: errSecAuthFailed)
        let purger = SecurityPrismKeychainPurger(client: client)

        await #expect(throws: PrismKeychainDeletionError.failed([errSecAuthFailed])) {
            try await purger.delete()
        }

        #expect(client.services.contains(KeychainOpenAIAdvisorCredentialStore.service))
        #expect(client.services.contains(KeychainDeepSeekAdvisorCredentialStore.service))
        #expect(client.services.contains(KeychainAdvisorReportEpochAnchor.service))
#if !PRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN
        #expect(client.services == [
            KeychainOpenAIAdvisorCredentialStore.service,
            KeychainDeepSeekAdvisorCredentialStore.service,
            KeychainAdvisorReportEpochAnchor.service
        ])
#endif
    }

    @Test("Ordinary and distribution deletion attempt exact services and aggregate failures")
    func buildSpecificDeletionAndFailures() async {
        let statuses: [String: OSStatus] = [
            KeychainAdvisorReportKeyProvider.defaultService: errSecAuthFailed,
            KeychainAdvisorReportEpochAnchor.service: errSecInteractionNotAllowed
        ]
        let distributionClient = RecordingPrismKeychainDeletionClient(statuses: statuses)
        let distribution = SecurityPrismKeychainPurger(
            client: distributionClient,
            services: PrismKeychainServices.all
        )
        await #expect(throws: PrismKeychainDeletionError.failed([
            errSecAuthFailed, errSecInteractionNotAllowed
        ])) { try await distribution.delete() }
        #expect(distributionClient.services == PrismKeychainServices.all)

        let ordinaryClient = RecordingPrismKeychainDeletionClient(statuses: statuses)
        let ordinary = SecurityPrismKeychainPurger(
            client: ordinaryClient,
            services: PrismKeychainServices.always
        )
        await #expect(throws: PrismKeychainDeletionError.failed([
            errSecInteractionNotAllowed
        ])) { try await ordinary.delete() }
        #expect(ordinaryClient.services == PrismKeychainServices.always)
    }

    @Test("Typed confirmation requires the exact irreversible phrase")
    func typedConfirmation() {
        #expect(LocalDataDeletionConfirmation.requiredPhrase == "永久删除")
        #expect(LocalDataDeletionConfirmation.isValid("永久删除"))
        #expect(!LocalDataDeletionConfirmation.isValid(" 永久删除"))
        #expect(!LocalDataDeletionConfirmation.isValid("删除"))
    }

    @Test("Application context releases its live store and prevents automatic recreation")
    @MainActor
    func lifecycleBoundary() async throws {
        let expectedStore = try await makeDeletionTestStore()
        let context = SharedAppContext(makeStore: { expectedStore })
        await context.retry()
        #expect(context.store === expectedStore)
        let service = CompleteLocalDataDeletionService(
            storage: RecordingDeletionComponent(),
            keychain: RecordingDeletionComponent(),
            preferences: RecordingDeletionComponent()
        )

        #expect(await context.deleteAllLocalData(using: service))
        #expect(context.store == nil)
        #expect(context.localDataDeletionState == .completed)
        await context.retry()
        #expect(context.store == nil)
    }
}

private final class RecordingPrismKeychainDeletionClient: PrismKeychainDeleting, @unchecked Sendable {
    private let lock = NSLock()
    private let status: OSStatus
    private let statuses: [String: OSStatus]
    private var recordedServices: [String] = []

    var services: [String] { lock.withLock { recordedServices } }

    init(status: OSStatus) { self.status = status; statuses = [:] }
    init(statuses: [String: OSStatus]) { status = errSecSuccess; self.statuses = statuses }

    func delete(_ query: [CFString: Any]) -> OSStatus {
        lock.withLock {
            guard let service = query[kSecAttrService] as? String else { return status }
            recordedServices.append(service)
            if let mapped = statuses[service] { return mapped }
            return service == KeychainOpenAIAdvisorCredentialStore.service ? status : errSecSuccess
        }
    }
}

@MainActor
private func makeDeletionTestStore() async throws -> AppStore {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let snapshot = try LedgerSnapshot(
        portfolio: Portfolio(),
        exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
        reportingCurrency: .cny,
        revision: 0,
        updatedAt: now
    )
    return AppStore(repository: InMemoryLedgerRepository(snapshot: snapshot))
}

private actor RecordingDeletionComponent: LocalDataComponentDeleting {
    private(set) var callCount = 0
    private let error: Error?

    init(error: Error? = nil) { self.error = error }

    func delete() async throws {
        callCount += 1
        if let error { throw error }
    }
}

private final class DeletionOrderRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    var values: [String] { lock.withLock { recorded } }
    func append(_ value: String) { lock.withLock { recorded.append(value) } }
}

private struct OrderedDeletionComponent: LocalDataComponentDeleting {
    let name: String
    let recorder: DeletionOrderRecorder
    func delete() async throws { recorder.append(name) }
}
