import Foundation
import SQLite3
import Testing
@testable import Prism

private actor BootstrapDiagnosticsManager: LocalDiagnosticsManaging {
    func load() async throws -> LocalDiagnosticsHistory? { nil }
    func record(
        event: LocalDiagnosticEventCode,
        result: LocalDiagnosticResult,
        failure: LocalDiagnosticFailure?
    ) async -> LocalDiagnosticRecordingOutcome {
        .failed(.diagnosticWriteFailed)
    }
    func clear() async throws {}
}

private let sqliteIOErrorShortRead: Int32 = SQLITE_IOERR | (2 << 8)
private let sqliteIOErrorWrite: Int32 = SQLITE_IOERR | (3 << 8)
private let sqliteIOErrorData: Int32 = SQLITE_IOERR | (32 << 8)
private let sqliteIOErrorCorruptFileSystem: Int32 = SQLITE_IOERR | (33 << 8)

@Suite("AppBootstrapTests")
struct AppBootstrapTests {
    private enum Failure: Error { case expected }

    @Test("Shared app context returns one store identity to every window")
    @MainActor
    func sharedStoreIdentity() async throws {
        let expectedStore = try makeStore()
        let context = SharedAppContext { expectedStore }
        #expect(context.store == nil)
        #expect(!context.isLoading)

        await context.retry()
        let first = try #require(context.store)
        let second = try #require(context.store)

        #expect(first === second)
        #expect(first === expectedStore)
    }

    @Test("Concurrent market setup is latest-wins for entitlement revocation")
    @MainActor
    func marketSetupLatestWins() async throws {
        let expectedStore = try makeStore()
        await expectedStore.load()
        #expect(await expectedStore.updateReportingCurrency(.usd))
        let asset = try Asset(
            name: "Apple",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high,
            instrumentIdentifier: InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL"),
            quantity: 1
        )
        await expectedStore.addAsset(asset)
        let runtime = AppBootstrap.MarketDataRuntime(
            cacheRepository: BootstrapMarketCacheRepository()
        )
        let factory = BootstrapRuntimeFactory(runtime: runtime)
        let context = SharedAppContext(
            makeStore: { expectedStore },
            makeMarketDataRuntime: { await factory.make() }
        )
        await context.retry()

        let suite = "prism-bootstrap-market-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MarketDataProviderPreferences(defaults: defaults)
        preferences.save(
            try TwelveDataProviderConfiguration(
                licenseID: "commercial-test",
                approvedVenues: [.nasdaq],
                expiresAt: Date().addingTimeInterval(3_600),
                commercialDisplayConfirmed: true
            )
        )

        let first = Task { await context.prepareMarketData(providerPreferences: preferences) }
        await factory.waitUntilFirstStarted()
        preferences.clear()
        let latest = Task { await context.prepareMarketData(providerPreferences: preferences) }
        await latest.value
        await factory.releaseFirst()
        await first.value

        let controller = try #require(context.marketDataController)
        await controller.refresh()
        #expect(controller.presentation?.overallStatus == .unlicensed)
        #expect(context.marketDataFailureMessage == nil)
        #expect(!context.isPreparingMarketData)
    }

    @Test("Failed bootstrap can retry with the same safe factory boundary")
    @MainActor
    func retryAfterFailure() async throws {
        let expectedStore = try makeStore()
        var attempts = 0
        let context = SharedAppContext {
            attempts += 1
            if attempts == 1 { throw Failure.expected }
            return expectedStore
        }

        #expect(context.store == nil)
        #expect(context.failure == nil)
        await context.retry()
        #expect(context.store == nil)
        #expect(context.failure == .storageUnavailable)
        await context.retry()
        #expect(context.store === expectedStore)
        #expect(context.failure == nil)
    }

    @Test("Build type isolates production and development Application Support")
    func applicationSupportPath() {
        let base = URL(fileURLWithPath: "/Library/Application Support", isDirectory: true)
        let database = AppBootstrap.databaseURL(applicationSupportURL: base)
        let market = AppBootstrap.marketCacheURL(applicationSupportURL: base)
        let intelligence = AppBootstrap.intelligenceCacheURL(applicationSupportURL: base)
        let diagnostics = AppBootstrap.localDiagnosticsURL(applicationSupportURL: base)
        let advisorHistory = AppBootstrap.advisorReportHistoryURL(applicationSupportURL: base)

#if PRISM_DISTRIBUTION_RELEASE
        let expectedDirectory = "/Library/Application Support/Prism"
#elseif PRISM_LOCAL_PERSONAL_RELEASE
        let expectedDirectory = "/Library/Application Support/Prism Local"
#else
        let expectedDirectory = "/Library/Application Support/Prism Development"
#endif
        #expect(database.path == "\(expectedDirectory)/prism.sqlite3")
        #expect(market.path == "\(expectedDirectory)/market-cache.enc")
        #expect(intelligence.path == "\(expectedDirectory)/intelligence-cache.enc")
        #expect(diagnostics.path == "\(expectedDirectory)/diagnostics.enc")
        #expect(advisorHistory.path == "\(expectedDirectory)/advisor-history.enc")
    }

    @Test("Opening the new Advisor runtime migrates the legacy latest report once")
    @MainActor
    func successfulLegacyAdvisorMigration() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-successful-advisor-migration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let legacyURL = AppBootstrap.advisorReportURL(applicationSupportURL: base)
        let historyURL = AppBootstrap.advisorReportHistoryURL(applicationSupportURL: base)
        let key = Data(repeating: 0x24, count: 32)
        let legacyAnchor = InMemoryAdvisorReportEpochAnchor()
        let historyAnchor = InMemoryAdvisorReportEpochAnchor()
        let fixture = try latestAdvisorFixture()
        let legacyRepository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: legacyURL.deletingLastPathComponent(),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: legacyAnchor
        )
        _ = try await legacyRepository.save(fixture.1)

        let runtime = try await AppBootstrap.makeAdvisorRuntime(
            applicationSupportURL: base,
            store: try makeStore(),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: legacyAnchor,
            historyEpochAnchor: historyAnchor
        )
        let history = try #require(runtime.historyRepository)
        let migrated = try #require(await history.latest())
        let expectedStored = try StoredLatestAdvisorReport(report: fixture.1)

        #expect(try await history.count() == 1)
        #expect(migrated.legacyReportID == fixture.1.id)
        #expect(migrated.storedReport == expectedStored)
        #expect(FileManager.default.fileExists(atPath: historyURL.path))
        #expect(!FileManager.default.fileExists(atPath: legacyURL.path))

        let reopened = try await AppBootstrap.makeAdvisorRuntime(
            applicationSupportURL: base,
            store: try makeStore(),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            historyEpochAnchor: historyAnchor
        )
        #expect(try await reopened.historyRepository?.count() == 1)
    }

    @Test("Corrupt legacy Advisor storage fails before creating an empty history")
    @MainActor
    func corruptLegacyDoesNotCreateHistory() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-corrupt-advisor-migration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let legacyURL = AppBootstrap.advisorReportURL(applicationSupportURL: base)
        let historyURL = AppBootstrap.advisorReportHistoryURL(applicationSupportURL: base)
        try FileManager.default.createDirectory(
            at: legacyURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try Data("corrupt legacy".utf8).write(to: legacyURL)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: legacyURL.path
        )

        await #expect(throws: (any Error).self) {
            _ = try await AppBootstrap.makeAdvisorRuntime(
                applicationSupportURL: base,
                store: try makeStore(),
                keyProvider: FixedAdvisorReportKeyProvider(key: Data(repeating: 0x25, count: 32)),
                epochAnchor: InMemoryAdvisorReportEpochAnchor(),
                historyEpochAnchor: InMemoryAdvisorReportEpochAnchor()
            )
        }
        #expect(FileManager.default.fileExists(atPath: legacyURL.path))
        #expect(!FileManager.default.fileExists(atPath: historyURL.path))
    }

    @Test("Deeply corrupt legacy report fails validation before history creation")
    @MainActor
    func corruptLegacyReportDoesNotCreateHistory() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-corrupt-advisor-report-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let legacyURL = AppBootstrap.advisorReportURL(applicationSupportURL: base)
        let historyURL = AppBootstrap.advisorReportHistoryURL(applicationSupportURL: base)
        let key = Data(repeating: 0x26, count: 32)
        let legacyAnchor = InMemoryAdvisorReportEpochAnchor()
        let legacyRepository = try await EncryptedLatestAdvisorReportRepository.open(
            storageDirectory: legacyURL.deletingLastPathComponent(),
            keyProvider: FixedAdvisorReportKeyProvider(key: key),
            epochAnchor: legacyAnchor
        )
        let fixture = try latestAdvisorFixture()
        let valid = try StoredLatestAdvisorReport(report: fixture.1)
        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(valid)) as? [String: Any]
        )
        object["reportData"] = Data("tampered rendered report".utf8).base64EncodedString()
        let corrupt = try JSONDecoder().decode(
            StoredLatestAdvisorReport.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        _ = try await legacyRepository.save(corrupt)

        await #expect(throws: (any Error).self) {
            _ = try await AppBootstrap.makeAdvisorRuntime(
                applicationSupportURL: base,
                store: try makeStore(),
                keyProvider: FixedAdvisorReportKeyProvider(key: key),
                epochAnchor: legacyAnchor,
                historyEpochAnchor: InMemoryAdvisorReportEpochAnchor()
            )
        }
        #expect(FileManager.default.fileExists(atPath: legacyURL.path))
        #expect(!FileManager.default.fileExists(atPath: historyURL.path))
    }

    @Test("Local vault tables may precede the ledger without losing stored values")
    @MainActor
    func localVaultMayPrecedeLedger() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-vault-first-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let databaseURL = AppBootstrap.databaseURL(applicationSupportURL: base)
        let providerKeys = LocalDatabaseProviderAPIKeyStore(databaseURL: databaseURL)
        try providerKeys.saveAPIKey("vault-first-secret", for: "twelve-data")

        #expect(try LocalDatabaseValueStore.containsTable(
            LocalDatabaseValueStore.tableName,
            at: databaseURL
        ))
        #expect(try !LocalDatabaseValueStore.containsTable(
            "ledger_state",
            at: databaseURL
        ))

        let store = try await AppBootstrap.makeStore(applicationSupportURL: base)
        await store.load()

        #expect(store.loadState == .loaded)
        #expect(try providerKeys.apiKey(for: "twelve-data") == "vault-first-secret")
        #expect(try LocalDatabaseValueStore.containsTable(
            "ledger_state",
            at: databaseURL
        ))
    }

    @Test("Legacy DevelopmentKeys migrate byte-for-byte into the local vault")
    @MainActor
    func legacyDevelopmentKeysMigration() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-legacy-key-migration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let storageRoot = base.appendingPathComponent(
            AppBootstrap.storageDirectoryName,
            isDirectory: true
        )
        let keyDirectory = storageRoot.appendingPathComponent(
            "DevelopmentKeys",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: keyDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let expectedKeys: [(file: String, name: String, value: Data)] = [
            ("ledger.key", "ledger", Data(repeating: 0x11, count: 32)),
            ("market-cache.key", "market-cache", Data(repeating: 0x22, count: 32)),
            (
                "intelligence-cache.key",
                "intelligence-cache",
                Data(repeating: 0x33, count: 32)
            ),
            ("diagnostics.key", "diagnostics", Data(repeating: 0x44, count: 32)),
            ("advisor-report.key", "advisor-report", Data(repeating: 0x55, count: 32)),
        ]
        for key in expectedKeys {
            let fileURL = keyDirectory.appendingPathComponent(key.file)
            try key.value.write(to: fileURL)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
        }

        let store = try await AppBootstrap.makeStore(applicationSupportURL: base)
        await store.load()
        _ = try await AppBootstrap.makeMarketDataRuntime(applicationSupportURL: base)
        _ = try await AppBootstrap.makeIntelligenceRuntime(applicationSupportURL: base)
        _ = try await AppBootstrap.makeLocalDiagnosticsRuntime(applicationSupportURL: base)
        _ = try await AppBootstrap.makeAdvisorRuntime(
            applicationSupportURL: base,
            store: store,
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )

        let vault = LocalDatabaseValueStore(
            databaseURL: AppBootstrap.databaseURL(applicationSupportURL: base)
        )
        for key in expectedKeys {
            #expect(try vault.value(
                namespace: LocalDatabaseKeyMaterialProvider.namespace,
                name: key.name
            ) == key.value)
            #expect(!FileManager.default.fileExists(
                atPath: keyDirectory.appendingPathComponent(key.file).path
            ))
        }
        #expect(!FileManager.default.fileExists(atPath: keyDirectory.path))
    }

    @Test("Repository opening resolves its key provider off the main thread")
    @MainActor
    func productionRepositoryOpenLeavesMainActorResponsive() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-bootstrap-thread-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let keyProvider = ThreadRecordingLedgerKeyProvider()

        let store = try await AppBootstrap.makeStore(
            applicationSupportURL: base,
            keyProvider: keyProvider
        )

        #expect(keyProvider.wasCalled)
        #expect(!keyProvider.wasCalledOnMainThread)
        await store.load()
        #expect(store.loadState == .loaded)
    }

    @Test("Market data runtime uses an independent encrypted Application Support cache")
    func marketDataRuntimeComposition() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-bootstrap-cache-\(UUID().uuidString)")
        let expectedURL = AppBootstrap.marketCacheURL(applicationSupportURL: base)
        #expect(expectedURL.deletingLastPathComponent().lastPathComponent == AppBootstrap.storageDirectoryName)
        #expect(expectedURL.lastPathComponent != "prism.sqlite3")

        let runtime = try await AppBootstrap.makeMarketDataRuntime(
            applicationSupportURL: base,
            keyProvider: FixedMarketCacheKeyProvider(
                key: Data(repeating: 0x41, count: 32)
            )
        )
        #expect(try await runtime.cacheRepository.load() == nil)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let cache = try MarketCacheSnapshot(
            quotes: [],
            fxRates: [],
            revision: 0,
            updatedAt: now
        )
        try await runtime.cacheRepository.save(cache, expectedRevision: nil)
        #expect(try await runtime.cacheRepository.load() == cache)
        #expect(FileManager.default.fileExists(atPath: expectedURL.path))

        _ = runtime.makeRefreshService()
    }

    @Test("Holdings intelligence runtime uses a third independent encrypted cache")
    func intelligenceRuntimeComposition() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-bootstrap-intelligence-\(UUID().uuidString)")
        let expectedURL = AppBootstrap.intelligenceCacheURL(applicationSupportURL: base)
        #expect(expectedURL.deletingLastPathComponent().lastPathComponent == AppBootstrap.storageDirectoryName)
        #expect(expectedURL.lastPathComponent != "market-cache.enc")
        #expect(expectedURL.lastPathComponent != "prism.sqlite3")

        let runtime = try await AppBootstrap.makeIntelligenceRuntime(
            applicationSupportURL: base,
            keyProvider: FixedIntelligenceCacheKeyProvider(
                key: Data(repeating: 0x51, count: 32)
            )
        )
        #expect(try await runtime.repository.load() == nil)
        _ = runtime.makeRefreshService(
            sources: OfficialNewsSources.all,
            httpClient: BootstrapFailingHTTPClient()
        )
    }

    @Test("Local diagnostics runtime uses an independent encrypted current-Mac file")
    func diagnosticsRuntimeComposition() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-bootstrap-diagnostics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let expectedURL = AppBootstrap.localDiagnosticsURL(applicationSupportURL: base)
        let runtime = try await AppBootstrap.makeLocalDiagnosticsRuntime(
            applicationSupportURL: base,
            keyManager: FixedLocalDiagnosticsKeyManager(
                key: Data(repeating: 0x71, count: 32)
            ),
            replacementKeyManager: {
                FixedLocalDiagnosticsKeyManager(key: Data(repeating: 0x72, count: 32))
            },
            appVersion: "1.0.0"
        )

        #expect(try await runtime.manager.load() == nil)
        let outcome = await runtime.manager.record(
            event: .appLaunched,
            result: .succeeded,
            failure: nil
        )
        guard case .recorded(let history) = outcome else {
            Issue.record("Expected diagnostics recording to succeed")
            return
        }
        #expect(history.records.count == 1)
        #expect(FileManager.default.fileExists(atPath: expectedURL.path))
        #expect(expectedURL.lastPathComponent == "diagnostics.enc")
        #expect(expectedURL.lastPathComponent != "prism.sqlite3")
    }

    @Test("Diagnostics bootstrap failure leaves the ledger usable")
    @MainActor
    func diagnosticsFailureIsolation() async throws {
        let expectedStore = try makeStore()
        let context = SharedAppContext(
            makeStore: { expectedStore },
            makeLocalDiagnosticsRuntime: { throw Failure.expected }
        )

        await context.retry()

        #expect(context.store === expectedStore)
        #expect(context.localDiagnosticsController == nil)
        #expect(context.localDiagnosticsFailureMessage?.contains("账本仍可正常使用") == true)
    }

    @Test("Unrecoverable diagnostics can be discarded without deleting the ledger")
    @MainActor
    func diagnosticsRecoveryEntryPoint() async throws {
        let expectedStore = try makeStore()
        let replacement = BootstrapDiagnosticsManager()
        let context = SharedAppContext(
            makeStore: { expectedStore },
            makeLocalDiagnosticsRuntime: { throw Failure.expected },
            recoverLocalDiagnosticsRuntime: {
                AppBootstrap.LocalDiagnosticsRuntime(manager: replacement)
            }
        )

        await context.retry()
        #expect(context.store === expectedStore)
        #expect(context.localDiagnosticsController == nil)

        #expect(await context.discardUnavailableLocalDiagnostics())
        #expect(context.store === expectedStore)
        #expect(context.localDiagnosticsController != nil)
        #expect(context.localDiagnosticsFailureMessage == nil)
    }

    @Test("Intelligence bootstrap failure leaves the ledger usable")
    @MainActor
    func intelligenceFailureIsolation() async throws {
        let expectedStore = try makeStore()
        await expectedStore.load()
        let context = SharedAppContext(
            makeStore: { expectedStore },
            makeIntelligenceRuntime: { throw Failure.expected }
        )
        await context.retry()
        await context.prepareIntelligence()

        #expect(context.store === expectedStore)
        #expect(context.intelligenceController == nil)
        #expect(context.intelligenceFailureMessage?.contains("账本仍可正常使用") == true)
        #expect(!context.isPreparingIntelligence)
    }

    @Test("Intelligence bootstrap hydrates cached reads and clear rebuilds empty state")
    @MainActor
    func intelligenceReadStateLifecycle() async throws {
        let expectedStore = try makeStore()
        await expectedStore.load()
        let ledger = try #require(expectedStore.snapshot)
        let fixture = try makeIntelligenceState(ledger: ledger)
        let repository = BootstrapIntelligenceRepository(state: fixture.state)
        let runtime = AppBootstrap.IntelligenceRuntime(repository: repository)
        let context = SharedAppContext(
            makeStore: { expectedStore },
            makeIntelligenceRuntime: { runtime }
        )
        await context.retry()

        await context.prepareIntelligence()

        #expect(
            context.intelligenceController?.readNewsEventIDs
                == [NewsEventTargetID(rawValue: fixture.eventID)]
        )
        #expect(context.intelligenceController?.snapshot == fixture.state.snapshot)

        #expect(await context.clearIntelligenceCache())
        await context.prepareIntelligence()

        #expect(context.intelligenceController?.readNewsEventIDs.isEmpty == true)
        #expect(context.intelligenceController?.snapshot == nil)
    }

    @Test("Bootstrap preserves safe actionable persistence failure categories")
    func bootstrapFailureClassification() {
        #expect(AppBootstrap.classify(LedgerKeyProviderError.missing) == .keyMissingOrMalformed)
        #expect(AppBootstrap.classify(LedgerKeyProviderError.malformed) == .keyMissingOrMalformed)
        #expect(
            AppBootstrap.classify(LedgerKeyProviderError.migrationConflict)
                == .keyMissingOrMalformed
        )
        #expect(AppBootstrap.classify(LedgerKeyProviderError.unsafeStorage) == .accessDenied)
        #expect(
            AppBootstrap.classify(LedgerKeyProviderError.storage(EIO))
                == .storageUnavailable
        )
        #expect(
            AppBootstrap.classify(LedgerKeyProviderError.cryptographyUnavailable)
                == .encryptionUnavailable
        )
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.corruptState) == .databaseCorrupt)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.decryptionFailed) == .decryptionFailed)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.unsupportedSchema(2)) == .incompatibleSchema)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.connectionUnavailable) == .storageUnavailable)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "read", code: SQLITE_CORRUPT | 0x100)) == .databaseCorrupt)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "read", code: SQLITE_NOTADB)) == .databaseCorrupt)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "read", code: SQLITE_SCHEMA)) == .databaseCorrupt)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "open", code: SQLITE_BUSY)) == .storageUnavailable)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "open", code: SQLITE_LOCKED)) == .storageUnavailable)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "write", code: sqliteIOErrorWrite)) == .storageUnavailable)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "open", code: SQLITE_CANTOPEN)) == .storageUnavailable)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "write", code: SQLITE_FULL)) == .storageFull)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.stateTooLarge(maximumBytes: 4)) == .dataTooLarge)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.encryptionFailed) == .encryptionUnavailable)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "read", code: sqliteIOErrorData)) == .databaseCorrupt)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "read", code: sqliteIOErrorCorruptFileSystem)) == .databaseCorrupt)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "read", code: sqliteIOErrorShortRead)) == .databaseCorrupt)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "write", code: sqliteIOErrorWrite)) == .storageUnavailable)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.database(operation: "write", code: SQLITE_TOOBIG)) == .dataTooLarge)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.transactionRecoveryFailed(original: .stateTooLarge, rollbackCode: SQLITE_IOERR)) == .dataTooLarge)
        #expect(AppBootstrap.classify(EncryptedSQLiteLedgerRepositoryError.transactionRecoveryFailed(original: .encryptionFailed, rollbackCode: SQLITE_IOERR)) == .encryptionUnavailable)
    }

    @Test("Only transient bootstrap failures expose retry and messages are actionable")
    func bootstrapFailurePresentation() {
        #expect(AppBootstrapFailure.storageUnavailable.isRetryable)
        #expect(!AppBootstrapFailure.accessDenied.isRetryable)
        #expect(!AppBootstrapFailure.keyMissingOrMalformed.isRetryable)
        #expect(!AppBootstrapFailure.databaseCorrupt.isRetryable)
        #expect(!AppBootstrapFailure.decryptionFailed.isRetryable)
        #expect(!AppBootstrapFailure.incompatibleSchema.isRetryable)
        #expect(AppBootstrapFailure.storageFull.isRetryable)
        #expect(!AppBootstrapFailure.dataTooLarge.isRetryable)
        #expect(!AppBootstrapFailure.encryptionUnavailable.isRetryable)
        #expect(AppBootstrapFailure.incompatibleSchema.message.contains("升级"))
        #expect(AppBootstrapFailure.databaseCorrupt.message.contains("备份"))
        #expect(AppBootstrapFailure.storageFull.message.contains("释放空间"))
    }

    @MainActor
    private func makeStore() throws -> AppStore {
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

    private func makeIntelligenceState(
        ledger: LedgerSnapshot
    ) throws -> (state: IntelligenceState, eventID: String) {
        let now = ledger.updatedAt
        let source = OfficialNewsSources.secPress
        let item = try NewsItem(
            sourceID: source.sourceID,
            sourceItemID: "bootstrap-read",
            canonicalURL: URL(string: "https://www.sec.gov/newsroom/press-releases/bootstrap-read")!,
            originalURL: URL(string: "https://www.sec.gov/newsroom/press-releases/bootstrap-read")!,
            title: "Bootstrap read event",
            excerpt: "Official bootstrap fixture.",
            publishedAt: now.addingTimeInterval(-60),
            updatedAt: nil,
            retrievedAt: now,
            language: "en-US",
            authors: [],
            sourceName: source.displayName,
            licenseID: source.licenseID,
            permittedUse: source.permittedUse,
            termsURL: source.termsURL
        )
        let relationship = try NewsRelationship(
            newsItemID: item.id,
            kind: .assetCategory,
            entityID: "category:stock",
            strength: .moderate,
            evidence: "official-category:stock",
            ruleID: "category.official-classification",
            ruleVersion: 1
        )
        let snapshot = try NewsSnapshot(
            revision: 0,
            generatedAt: now,
            sourceResults: [try NewsSourceRefreshResult(
                sourceID: source.sourceID,
                status: .success,
                retrievedAt: now,
                itemCount: 1,
                errorCode: nil,
                retryAfter: nil
            )],
            items: [item],
            deduplicationDecisions: [],
            relationships: [relationship],
            ledgerRevision: ledger.revision,
            exposureDigest: String(repeating: "a", count: 64)
        )
        let brief = try DailyBriefEngine().makeBrief(
            date: FinancialDate(year: 2023, month: 11, day: 14),
            timeZoneID: "UTC",
            snapshot: snapshot,
            generatedAt: now
        )
        let state = try IntelligenceState(
            revision: 0,
            updatedAt: now,
            sources: [source],
            snapshot: snapshot,
            briefs: [brief],
            conditionalStates: [:],
            readEventIDs: [item.id]
        )
        return (state, item.id)
    }
}

private final class ThreadRecordingLedgerKeyProvider: LedgerKeyProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var callThreadWasMain: Bool?

    var wasCalled: Bool { lock.withLock { callThreadWasMain != nil } }
    var wasCalledOnMainThread: Bool { lock.withLock { callThreadWasMain == true } }

    func key() throws -> Data {
        lock.withLock { callThreadWasMain = Thread.isMainThread }
        return Data(repeating: 0x73, count: 32)
    }
}

private actor BootstrapMarketCacheRepository: MarketCacheRepository {
    private var snapshot: MarketCacheSnapshot?

    func load() async throws -> MarketCacheSnapshot? { snapshot }

    func save(_ snapshot: MarketCacheSnapshot, expectedRevision: Int?) async throws {
        self.snapshot = snapshot
    }
}

private actor BootstrapIntelligenceRepository: IntelligenceRepository {
    private var state: IntelligenceState?

    init(state: IntelligenceState?) {
        self.state = state
    }

    func load() async throws -> IntelligenceState? { state }

    func save(_ state: IntelligenceState, expectedRevision: Int?) async throws {
        guard self.state?.revision == expectedRevision else {
            throw IntelligenceRepositoryError.staleRevision(
                current: self.state?.revision,
                attempted: expectedRevision
            )
        }
        self.state = state
    }

    func resetAfterCorruption() async throws { state = nil }
    func clear() async throws { state = nil }
}

private struct BootstrapFailingHTTPClient: HTTPClient {
    func send(
        _ request: URLRequest,
        timeout: TimeInterval,
        maximumResponseBytes: Int
    ) async throws -> HTTPResponse {
        throw HTTPClientError.transportUnavailable
    }
}

private actor BootstrapRuntimeFactory {
    private let runtime: AppBootstrap.MarketDataRuntime
    private var callCount = 0
    private var firstStarted = false
    private var firstStartWaiters: [CheckedContinuation<Void, Never>] = []
    private var firstReleaseWaiters: [CheckedContinuation<Void, Never>] = []
    private var firstReleased = false

    init(runtime: AppBootstrap.MarketDataRuntime) {
        self.runtime = runtime
    }

    func make() async -> AppBootstrap.MarketDataRuntime {
        callCount += 1
        guard callCount == 1 else { return runtime }
        firstStarted = true
        let waiters = firstStartWaiters
        firstStartWaiters.removeAll()
        waiters.forEach { $0.resume() }
        if !firstReleased {
            await withCheckedContinuation { firstReleaseWaiters.append($0) }
        }
        return runtime
    }

    func waitUntilFirstStarted() async {
        guard !firstStarted else { return }
        await withCheckedContinuation { firstStartWaiters.append($0) }
    }

    func releaseFirst() {
        firstReleased = true
        let waiters = firstReleaseWaiters
        firstReleaseWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }
}
