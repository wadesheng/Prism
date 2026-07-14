import Foundation
import Testing
@testable import Prism

@Suite("Advisor runtime lifecycle")
@MainActor
struct AdvisorRuntimeLifecycleTests {
    @Test("Advisor report path is isolated inside the current build storage root")
    func reportPath() {
        let base = URL(fileURLWithPath: "/Library/Application Support", isDirectory: true)
        let url = AppBootstrap.advisorReportURL(applicationSupportURL: base)
        #expect(url.lastPathComponent == EncryptedLatestAdvisorReportRepository.fileName)
        #expect(url.deletingLastPathComponent().lastPathComponent == AppBootstrap.storageDirectoryName)
    }

    @Test("Prepare restore revision scene and retry lifecycle never generate")
    func prepareRestoresWithoutGenerating() async throws {
        let store = try makeStore()
        let service = RuntimeAdvisorService()
        let provider = RuntimeAdvisorProvider()
        let runtime = makeRuntime(service: service, provider: provider)
        let factory = RuntimeAdvisorFactory(runtime)
        let context = SharedAppContext(
            makeStore: { store },
            makeAdvisorRuntime: { _ in await factory.make() }
        )

        await context.retry()
        await store.load()
        await context.prepareAdvisor()
        await runtime.controller.restoreLatest()
        await context.prepareAdvisor()
        await context.retry()
        let initialRevision = try #require(store.snapshot?.revision)
        await store.addAsset(try Asset(
            name: "仅用于修订测试",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            quantity: 1
        ))

        #expect(context.advisorController === runtime.controller)
        #expect(context.advisorFailureMessage == nil)
        #expect(!context.isPreparingAdvisor)
        #expect(store.snapshot?.revision == initialRevision + 1)
        #expect(await service.restoreCount == 2)
        #expect(await service.generateCount == 0)
        #expect(await provider.generateCount == 0)
        #expect(runtime.controller.keyStatus == .configured)
    }

    @Test("Replacing store identity awaits old advisor shutdown before releasing runtime")
    func storeReplacementShutdown() async throws {
        let first = try makeStore()
        let second = try makeStore()
        let service = RuntimeAdvisorService(blockShutdown: true)
        let runtime = makeRuntime(service: service)
        let stores = RuntimeStoreSelection(first)
        let context = SharedAppContext(
            makeStore: { stores.current },
            makeAdvisorRuntime: { _ in runtime }
        )

        await context.retry()
        await first.load()
        await context.prepareAdvisor()
        stores.current = second
        let retry = Task { await context.retry() }
        await service.waitUntilShutdownStarted()
        #expect(context.advisorController === runtime.controller)
        #expect(context.store === first)
        await service.finishShutdown()
        await retry.value

        #expect(context.advisorController == nil)
        #expect(context.store === second)
    }

    @Test("Explicit app shutdown awaits advisor before dropping it")
    func appShutdown() async throws {
        let store = try makeStore()
        let service = RuntimeAdvisorService(blockShutdown: true)
        let runtime = makeRuntime(service: service)
        let context = SharedAppContext(
            makeStore: { store },
            makeAdvisorRuntime: { _ in runtime }
        )
        await context.retry()
        await store.load()
        await context.prepareAdvisor()

        let shutdown = Task { await context.shutdown() }
        await service.waitUntilShutdownStarted()
        #expect(context.advisorController === runtime.controller)
        await service.finishShutdown()
        await shutdown.value
        #expect(context.advisorController == nil)
    }

    @Test("Complete deletion waits out a late advisor write before removing storage")
    func deletionPreventsStorageRecreation() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-advisor-delete-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let storageRoot = base.appendingPathComponent(
            AppBootstrap.storageDirectoryName,
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: storageRoot, withIntermediateDirectories: true)
        let marker = storageRoot.appendingPathComponent("late-advisor-write")
        let store = try makeStore()
        let service = LateWritingAdvisorService(marker: marker)
        let runtime = makeRuntime(service: service)
        let context = SharedAppContext(
            makeStore: { store },
            makeAdvisorRuntime: { _ in runtime }
        )
        await context.retry()
        await store.load()
        await context.prepareAdvisor()

        let generation = Task { await runtime.controller.generate() }
        await service.waitUntilGenerationStarted()
        let deletionService = CompleteLocalDataDeletionService(
            storage: PrismStoragePurger(applicationSupportURL: base),
            keychain: NoopLocalDataComponentPurger(),
            preferences: NoopLocalDataComponentPurger()
        )
        let deletion = Task { await context.deleteAllLocalData(using: deletionService) }
        await service.waitUntilShutdownStarted()
        #expect(FileManager.default.fileExists(atPath: storageRoot.path))
        await service.releaseLateWrite()
        #expect(await deletion.value)
        await generation.value

        #expect(!FileManager.default.fileExists(atPath: storageRoot.path))
        try await Task.sleep(for: .milliseconds(20))
        #expect(!FileManager.default.fileExists(atPath: storageRoot.path))
        #expect(await service.generateCount == 1)
        #expect(await service.restoreCount == 1)
        await runtime.controller.generate()
        await runtime.controller.restoreLatest()
        #expect(await service.generateCount == 1)
        #expect(await service.restoreCount == 1)
        #expect(!FileManager.default.fileExists(atPath: storageRoot.path))
    }

    @Test("Coordinated restore replaces ledger and report history without merging")
    func coordinatedRestoreReplacesBothStores() async throws {
        let originalStore = try makeStore()
        await originalStore.load()
        let originalSnapshot = try #require(originalStore.snapshot)
        let ledgerRepository = InMemoryLedgerRepository(snapshot: originalSnapshot)
        let history = RuntimeHistoryRepository(records: [
            try historyRecord(id: "d5000000-0000-0000-0000-000000000001")
        ])
        let context = SharedAppContext(
            makeStore: { AppStore(repository: ledgerRepository) },
            makeAdvisorRuntime: { _ in Self.makeHistoryRuntime(history: history) }
        )
        await context.retry()
        await context.store?.load()
        await context.prepareAdvisor()

        let importedSnapshot = try replacingReportingCurrency(
            in: originalSnapshot,
            with: .usd,
            revision: 90
        )
        let importedRecord = try historyRecord(
            id: "d5000000-0000-0000-0000-000000000002"
        )
        let payload = PrismBackupPayload(
            version: PrismBackupService.payloadVersion,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000),
            snapshot: importedSnapshot,
            advisorReportHistory: [importedRecord]
        )

        #expect(await context.restoreCoordinatedBackup(payload))
        #expect(context.store?.snapshot?.reportingCurrency == .usd)
        #expect(await history.allRecords() == [importedRecord])
    }

    @Test("Coordinated restore clears device-local daily authorization and execution journal")
    func coordinatedRestoreClearsDailyAutomationState() async throws {
        let domain = "AdvisorRuntimeLifecycleTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        let firstPreferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try firstPreferences.enable(
            providerID: OpenAIAdvisorConfiguration.providerID,
            disclosureVersion: AdvisorAutomaticAuthorization.currentDisclosureVersion,
            privacyVersion: AdvisorAutomaticAuthorization.currentPrivacyVersion,
            enabledAt: Date(timeIntervalSince1970: 100)
        )
        let firstJournal = AdvisorDailyExecutionJournal(defaults: defaults)
        try firstJournal.save(AdvisorDailyExecutionRecord(
            beijingDay: "2026-07-14",
            status: .failed,
            attemptedAt: Date(timeIntervalSince1970: 1_783_987_200),
            origin: .automatic,
            inputDigest: nil,
            errorCode: .providerUnavailable
        ))
        let replacementPreferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        let replacementJournal = AdvisorDailyExecutionJournal(defaults: defaults)
        let history = RuntimeHistoryRepository(records: [])

        func runtime(
            preferences: AdvisorDailyAnalysisPreferences,
            journal: AdvisorDailyExecutionJournal
        ) -> AppBootstrap.AdvisorRuntime {
            let credentials = RuntimeCredentialStore()
            let provider = RuntimeAdvisorProvider()
            let service = RuntimeAdvisorService()
            return AppBootstrap.AdvisorRuntime(
                credentials: credentials,
                provider: provider,
                historyRepository: history,
                service: service,
                controller: AdvisorAnalysisController(
                    credentials: credentials,
                    provider: provider,
                    service: service,
                    dailyPreferences: preferences,
                    dailyJournal: journal
                )
            )
        }
        var runtimes = [
            runtime(preferences: firstPreferences, journal: firstJournal),
            runtime(preferences: replacementPreferences, journal: replacementJournal),
        ]
        let originalStore = try makeStore()
        await originalStore.load()
        let snapshot = try #require(originalStore.snapshot)
        let ledgerRepository = InMemoryLedgerRepository(snapshot: snapshot)
        let context = SharedAppContext(
            makeStore: { AppStore(repository: ledgerRepository) },
            makeAdvisorRuntime: { _ in runtimes.removeFirst() }
        )
        await context.retry()
        await context.store?.load()
        await context.prepareAdvisor()
        let payload = PrismBackupPayload(
            version: PrismBackupService.payloadVersion,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000),
            snapshot: snapshot,
            advisorReportHistory: []
        )

        #expect(await context.restoreCoordinatedBackup(payload))
        #expect(replacementPreferences.isEnabled == false)
        #expect(replacementJournal.records.isEmpty)
        #expect(defaults.data(
            forKey: AdvisorDailyAnalysisPreferences.StorageKey.authorization
        ) == nil)
        #expect(defaults.data(
            forKey: AdvisorDailyExecutionJournal.StorageKey.records
        ) == nil)
    }

    @Test("A failed runtime replacement preserves daily authorization and journal")
    func failedRestorePreservesDailyAutomationState() async throws {
        enum ExpectedFailure: Error { case runtimeUnavailable }
        let domain = "AdvisorRuntimeLifecycleTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try preferences.enable(
            providerID: OpenAIAdvisorConfiguration.providerID,
            disclosureVersion: AdvisorAutomaticAuthorization.currentDisclosureVersion,
            privacyVersion: AdvisorAutomaticAuthorization.currentPrivacyVersion,
            enabledAt: Date(timeIntervalSince1970: 100)
        )
        let journal = AdvisorDailyExecutionJournal(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_784_022_400)
        try journal.save(AdvisorDailyExecutionRecord(
            beijingDay: AdvisorDailySchedule.default.beijingDay(at: now),
            status: .failed,
            attemptedAt: now,
            origin: .automatic,
            inputDigest: nil,
            errorCode: .providerUnavailable
        ))
        let history = RuntimeHistoryRepository(records: [])
        let credentials = RuntimeCredentialStore()
        let provider = RuntimeAdvisorProvider()
        let service = RuntimeAdvisorService()
        let runtime = AppBootstrap.AdvisorRuntime(
            credentials: credentials,
            provider: provider,
            historyRepository: history,
            service: service,
            controller: AdvisorAnalysisController(
                credentials: credentials,
                provider: provider,
                service: service,
                dailyPreferences: preferences,
                dailyJournal: journal
            )
        )
        var runtimeCreationCount = 0
        let originalStore = try makeStore()
        await originalStore.load()
        let snapshot = try #require(originalStore.snapshot)
        let ledgerRepository = InMemoryLedgerRepository(snapshot: snapshot)
        let context = SharedAppContext(
            makeStore: { AppStore(repository: ledgerRepository) },
            makeAdvisorRuntime: { _ in
                runtimeCreationCount += 1
                guard runtimeCreationCount == 1 else {
                    throw ExpectedFailure.runtimeUnavailable
                }
                return runtime
            }
        )
        await context.retry()
        await context.store?.load()
        await context.prepareAdvisor()
        let payload = PrismBackupPayload(
            version: PrismBackupService.payloadVersion,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000),
            snapshot: snapshot,
            advisorReportHistory: []
        )

        #expect(!(await context.restoreCoordinatedBackup(payload)))
        #expect(preferences.isEnabled)
        #expect(journal.records.count == 1)
    }

    @Test("Coordinated backup waits for the validated in-flight report")
    func coordinatedBackupWaitsForHistoryCommit() async throws {
        let store = try makeStore()
        let record = try historyRecord(
            id: "d5000000-0000-0000-0000-000000000021"
        )
        let report = try record.storedReport.restoreArchived()
        let history = RuntimeHistoryRepository(records: [])
        let service = BackupWritingRuntimeService(
            report: report,
            record: record,
            history: history
        )
        let credentials = RuntimeCredentialStore()
        let provider = RuntimeAdvisorProvider()
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: provider,
            service: service
        )
        let runtime = AppBootstrap.AdvisorRuntime(
            credentials: credentials,
            provider: provider,
            historyRepository: history,
            service: service,
            controller: controller
        )
        let context = SharedAppContext(
            makeStore: { store },
            makeAdvisorRuntime: { _ in runtime }
        )
        await context.retry()
        await store.load()
        await context.prepareAdvisor()

        let generation = Task { await controller.generate() }
        await service.waitUntilGenerationStarted()
        let completion = RuntimeCompletionCounter()
        let backup = Task { @MainActor in
            let payload = try await context.makeCoordinatedBackupPayload()
            await completion.record()
            return payload
        }
        for _ in 0..<10 { await Task.yield() }
        #expect(await completion.value == 0)
        #expect(await history.allRecords().isEmpty)

        await service.finishGeneration()
        let payload = try await backup.value
        await generation.value
        #expect(payload.advisorReportHistory == [record])
        #expect(await completion.value == 1)
    }

    @Test("History replacement failure rolls ledger back and never reports success")
    func coordinatedRestoreRollsBackLedger() async throws {
        let originalStore = try makeStore()
        await originalStore.load()
        let originalSnapshot = try #require(originalStore.snapshot)
        let ledgerRepository = InMemoryLedgerRepository(snapshot: originalSnapshot)
        let originalRecord = try historyRecord(
            id: "d5000000-0000-0000-0000-000000000011"
        )
        let history = RuntimeHistoryRepository(
            records: [originalRecord],
            failReplacement: true
        )
        let context = SharedAppContext(
            makeStore: { AppStore(repository: ledgerRepository) },
            makeAdvisorRuntime: { _ in Self.makeHistoryRuntime(history: history) }
        )
        await context.retry()
        await context.store?.load()
        await context.prepareAdvisor()
        let payload = PrismBackupPayload(
            version: PrismBackupService.payloadVersion,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000),
            snapshot: try replacingReportingCurrency(
                in: originalSnapshot,
                with: .usd,
                revision: 91
            ),
            advisorReportHistory: [try historyRecord(
                id: "d5000000-0000-0000-0000-000000000012"
            )]
        )

        #expect(!(await context.restoreCoordinatedBackup(payload)))
        #expect(context.store?.snapshot?.reportingCurrency == originalSnapshot.reportingCurrency)
        #expect(await history.allRecords() == [originalRecord])
    }

    @Test("Post-commit anchor failure keeps imported stores paired without reporting success")
    func coordinatedRestoreKeepsCommittedPair() async throws {
        let originalStore = try makeStore()
        await originalStore.load()
        let originalSnapshot = try #require(originalStore.snapshot)
        let ledgerRepository = InMemoryLedgerRepository(snapshot: originalSnapshot)
        let history = RuntimeHistoryRepository(
            records: [],
            failAfterReplacementCommit: true
        )
        let context = SharedAppContext(
            makeStore: { AppStore(repository: ledgerRepository) },
            makeAdvisorRuntime: { _ in Self.makeHistoryRuntime(history: history) }
        )
        await context.retry(); await context.store?.load(); await context.prepareAdvisor()
        let importedRecord = try historyRecord(
            id: "d5000000-0000-0000-0000-000000000031"
        )
        let payload = PrismBackupPayload(
            version: PrismBackupService.payloadVersion,
            exportedAt: Date(),
            snapshot: try replacingReportingCurrency(
                in: originalSnapshot, with: .usd, revision: 92
            ),
            advisorReportHistory: [importedRecord]
        )

        #expect(!(await context.restoreCoordinatedBackup(payload)))
        #expect(context.store?.snapshot?.reportingCurrency == .usd)
        #expect(await history.allRecords() == [importedRecord])
    }

    @Test("Application shutdown waits for coordinated restore and closes its published stores")
    func shutdownJoinsCoordinatedRestore() async throws {
        let originalStore = try makeStore()
        await originalStore.load()
        let originalSnapshot = try #require(originalStore.snapshot)
        let ledgerRepository = InMemoryLedgerRepository(snapshot: originalSnapshot)
        let history = RuntimeHistoryRepository(records: [], blockReplacement: true)
        let context = SharedAppContext(
            makeStore: { AppStore(repository: ledgerRepository) },
            makeAdvisorRuntime: { _ in Self.makeHistoryRuntime(history: history) }
        )
        await context.retry(); await context.store?.load(); await context.prepareAdvisor()
        let payload = PrismBackupPayload(
            version: PrismBackupService.payloadVersion,
            exportedAt: Date(),
            snapshot: try replacingReportingCurrency(
                in: originalSnapshot, with: .usd, revision: 93
            ),
            advisorReportHistory: []
        )
        let restore = Task { await context.restoreCoordinatedBackup(payload) }
        await history.waitUntilReplacementStarted()
        let completion = RuntimeCompletionCounter()
        let shutdown = Task { await context.shutdown(); await completion.record() }
        for _ in 0..<10 { await Task.yield() }
        #expect(await completion.value == 0)

        await history.releaseReplacement()
        #expect(await restore.value)
        await shutdown.value
        #expect(await completion.value == 1)
        #expect(context.store == nil)
        #expect(context.advisorController == nil)
    }

    @Test("Complete deletion also awaits an in-flight runtime factory")
    func deletionAwaitsRuntimeFactory() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-advisor-factory-delete-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let store = try makeStore()
        let runtime = makeRuntime(service: RuntimeAdvisorService())
        let factory = BlockingRuntimeAdvisorFactory(runtime: runtime, base: base)
        let context = SharedAppContext(
            makeStore: { store },
            makeAdvisorRuntime: { _ in try await factory.make() }
        )
        await context.retry()
        await store.load()
        let preparation = Task { await context.prepareAdvisor() }
        await factory.waitUntilStarted()

        let deletionService = CompleteLocalDataDeletionService(
            storage: PrismStoragePurger(applicationSupportURL: base),
            keychain: NoopLocalDataComponentPurger(),
            preferences: NoopLocalDataComponentPurger()
        )
        let deletion = Task { await context.deleteAllLocalData(using: deletionService) }
        await Task.yield()
        #expect(context.localDataDeletionState == .deleting)
        await factory.release()
        #expect(await deletion.value)
        await preparation.value

        let storageRoot = base.appendingPathComponent(
            AppBootstrap.storageDirectoryName,
            isDirectory: true
        )
        #expect(!FileManager.default.fileExists(atPath: storageRoot.path))
    }

    @Test("Context shutdown joins a late factory and permanently blocks preparation")
    func shutdownJoinsFactoryAndIsTerminal() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-advisor-shutdown-factory-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let store = try makeStore()
        let runtime = makeRuntime(service: RuntimeAdvisorService())
        let factory = BlockingRuntimeAdvisorFactory(runtime: runtime, base: base)
        let context = SharedAppContext(
            makeStore: { store },
            makeAdvisorRuntime: { _ in try await factory.make() }
        )
        await context.retry(); await store.load()
        let preparation = Task { await context.prepareAdvisor() }
        await factory.waitUntilStarted()
        let completions = RuntimeCompletionCounter()
        let first = Task { await context.shutdown(); await completions.record() }
        let second = Task { await context.shutdown(); await completions.record() }
        for _ in 0..<10 { await Task.yield() }
        #expect(await completions.value == 0)
        await factory.release()
        await first.value; await second.value; await preparation.value
        #expect(await completions.value == 2)
        #expect(context.advisorController == nil)
        let calls = await factory.callCount
        await context.prepareAdvisor()
        await context.retry()
        #expect(await factory.callCount == calls)
    }

    @Test("Context shutdown joins one retained complete deletion")
    func shutdownJoinsDeletion() async throws {
        let store = try makeStore()
        let context = SharedAppContext(makeStore: { store })
        await context.retry(); await store.load()
        let storage = BlockingDeletionComponent()
        let service = CompleteLocalDataDeletionService(
            storage: storage,
            keychain: NoopLocalDataComponentPurger(),
            preferences: NoopLocalDataComponentPurger()
        )
        let firstDelete = Task { await context.deleteAllLocalData(using: service) }
        await storage.waitUntilStarted()
        let secondDelete = Task { await context.deleteAllLocalData(using: service) }
        let completions = RuntimeCompletionCounter()
        let shutdown = Task { await context.shutdown(); await completions.record() }
        for _ in 0..<10 { await Task.yield() }
        #expect(await completions.value == 0)
        #expect(await storage.callCount == 1)
        await storage.release()
        #expect(await firstDelete.value)
        #expect(await secondDelete.value)
        await shutdown.value
        #expect(await completions.value == 1)
        #expect(await storage.callCount == 1)
    }

    @Test("A failed complete deletion clears its task identity and a real retry runs")
    func deletionRetryIdentity() async throws {
        let store = try makeStore()
        let context = SharedAppContext(makeStore: { store })
        await context.retry(); await store.load()
        let storage = SequencedDeletionComponent()
        let service = CompleteLocalDataDeletionService(
            storage: storage,
            keychain: NoopLocalDataComponentPurger(),
            preferences: NoopLocalDataComponentPurger()
        )
        #expect(!(await context.deleteAllLocalData(using: service)))
        #expect(await context.deleteAllLocalData(using: service))
        #expect(await storage.callCount == 2)
    }

    @Test("Deletion joins every concurrent market and intelligence factory")
    func deletionJoinsAllExternalFactories() async throws {
        let store = try makeStore(); await store.load()
        let market = DoubleBlockedMarketFactory()
        let intelligence = DoubleBlockedIntelligenceFactory()
        let context = SharedAppContext(
            makeStore: { store },
            makeMarketDataRuntime: { await market.make() },
            makeIntelligenceRuntime: { await intelligence.make() }
        )
        await context.retry()
        let suite = "advisor-multifactory-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MarketDataProviderPreferences(defaults: defaults)
        let tasks = [
            Task { await context.prepareMarketData(providerPreferences: preferences) },
            Task { await context.prepareMarketData(providerPreferences: preferences) },
            Task { await context.prepareIntelligence() },
            Task { await context.prepareIntelligence() }
        ]
        await market.waitForTwo(); await intelligence.waitForTwo()
        let purger = CountingDeletionComponent()
        let service = CompleteLocalDataDeletionService(
            storage: purger, keychain: NoopLocalDataComponentPurger(),
            preferences: NoopLocalDataComponentPurger()
        )
        let deletion = Task { await context.deleteAllLocalData(using: service) }
        await market.releaseOne(); await intelligence.releaseOne()
        for _ in 0..<10 { await Task.yield() }
        #expect(await purger.callCount == 0)
        await market.releaseAll(); await intelligence.releaseAll()
        #expect(await deletion.value)
        for task in tasks { await task.value }
        #expect(await purger.callCount == 1)
        #expect(context.marketDataController == nil)
        #expect(context.intelligenceController == nil)
    }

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

    private func makeRuntime(
        service: any AdvisorAnalysisServicing,
        provider: any AdvisorCandidateProviding = RuntimeAdvisorProvider()
    ) -> AppBootstrap.AdvisorRuntime {
        let credentials = RuntimeCredentialStore()
        let repository = RuntimeAdvisorRepository()
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: provider,
            service: service
        )
        return AppBootstrap.AdvisorRuntime(
            credentials: credentials,
            provider: provider,
            repository: repository,
            service: service,
            controller: controller
        )
    }

    private static func makeHistoryRuntime(
        history: any AdvisorReportHistoryRepository
    ) -> AppBootstrap.AdvisorRuntime {
        let credentials = RuntimeCredentialStore()
        let provider = RuntimeAdvisorProvider()
        let service = RuntimeAdvisorService()
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: provider,
            service: service
        )
        return AppBootstrap.AdvisorRuntime(
            credentials: credentials,
            provider: provider,
            historyRepository: history,
            service: service,
            controller: controller
        )
    }

    private func historyRecord(id: String) throws -> AdvisorReportHistoryRecord {
        let fixture = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_783_987_200)
        )
        return try AdvisorReportHistoryRecord(
            id: UUID(uuidString: id)!,
            origin: .manual,
            report: fixture.1,
            input: fixture.0
        )
    }

    private func replacingReportingCurrency(
        in snapshot: LedgerSnapshot,
        with currency: Currency,
        revision: Int
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: snapshot.portfolio,
            exchangeRateBook: snapshot.exchangeRateBook,
            reportingCurrency: currency,
            analysisInputState: snapshot.analysisInputState,
            importHistory: snapshot.importHistory,
            reportHistory: snapshot.reportHistory,
            actionPlanHistory: snapshot.actionPlanHistory,
            institutions: snapshot.institutions,
            accounts: snapshot.accounts,
            transfers: snapshot.transfers,
            referencedInstitutionIDs: snapshot.referencedInstitutionIDs,
            referencedAccountIDs: snapshot.referencedAccountIDs,
            revision: revision,
            updatedAt: snapshot.updatedAt
        )
    }
}

@MainActor
private final class RuntimeStoreSelection {
    var current: AppStore
    init(_ current: AppStore) { self.current = current }
}

private actor LateWritingAdvisorService: AdvisorAnalysisServicing {
    private let marker: URL
    private var generationStarted = false
    private var generationWaiters: [CheckedContinuation<Void, Never>] = []
    private var shutdownStarted = false
    private var shutdownWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private var generationFinished = false
    private var finishWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var generateCount = 0
    private(set) var restoreCount = 0

    init(marker: URL) { self.marker = marker }
    func generate() async throws -> AdvisorReport {
        generateCount += 1
        generationStarted = true
        generationWaiters.forEach { $0.resume() }
        generationWaiters.removeAll()
        if !released { await withCheckedContinuation { releaseWaiters.append($0) } }
        try Data("late".utf8).write(to: marker)
        generationFinished = true
        finishWaiters.forEach { $0.resume() }
        finishWaiters.removeAll()
        throw AdvisorAnalysisServiceError.cancelled
    }
    func restoreLatest() async throws -> AdvisorRestoreResult {
        restoreCount += 1
        return .none
    }
    func cancel() async { await waitForGenerationFinish() }
    func shutdown() async {
        shutdownStarted = true
        shutdownWaiters.forEach { $0.resume() }
        shutdownWaiters.removeAll()
        await waitForGenerationFinish()
    }
    func clearLatest() async throws {}
    func waitUntilGenerationStarted() async {
        if generationStarted { return }
        await withCheckedContinuation { generationWaiters.append($0) }
    }
    func waitUntilShutdownStarted() async {
        if shutdownStarted { return }
        await withCheckedContinuation { shutdownWaiters.append($0) }
    }
    func releaseLateWrite() {
        released = true
        releaseWaiters.forEach { $0.resume() }
        releaseWaiters.removeAll()
    }
    private func waitForGenerationFinish() async {
        if generationFinished { return }
        await withCheckedContinuation { finishWaiters.append($0) }
    }
}

private final class RuntimeCredentialStore: OpenAIAdvisorCredentialManaging, @unchecked Sendable {
    func apiKey() throws -> String { "configured" }
    func save(_ apiKey: String) throws {}
    func delete() throws {}
}

private actor RuntimeAdvisorProvider: AdvisorCandidateProviding {
    private(set) var generateCount = 0

    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult {
        generateCount += 1
        throw AdvisorProviderError.serviceUnavailable
    }
    func testConnection() async throws {}
}

private actor RuntimeAdvisorService: AdvisorAnalysisServicing {
    private(set) var restoreCount = 0
    private(set) var generateCount = 0
    private let blockShutdown: Bool
    private var shutdownStarted = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var finishWaiters: [CheckedContinuation<Void, Never>] = []
    private var finished = false

    init(blockShutdown: Bool = false) { self.blockShutdown = blockShutdown }
    func generate() async throws -> AdvisorReport {
        generateCount += 1
        throw AdvisorAnalysisServiceError.cancelled
    }
    func restoreLatest() async throws -> AdvisorRestoreResult {
        restoreCount += 1
        return .none
    }
    func cancel() async {}
    func shutdown() async {
        shutdownStarted = true
        startWaiters.forEach { $0.resume() }
        startWaiters.removeAll()
        if blockShutdown && !finished {
            await withCheckedContinuation { finishWaiters.append($0) }
        }
    }
    func clearLatest() async throws {}
    func waitUntilShutdownStarted() async {
        if shutdownStarted { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func finishShutdown() {
        finished = true
        finishWaiters.forEach { $0.resume() }
        finishWaiters.removeAll()
    }
}

private actor RuntimeAdvisorRepository: LatestAdvisorReportRepository {
    func snapshot() async throws -> AdvisorReportRepositorySnapshot { fatalError() }
    func load() async throws -> StoredLatestAdvisorReport? { nil }
    func save(_ report: AdvisorReport) async throws -> AdvisorReportWriteReceipt { fatalError() }
    func save(_ stored: StoredLatestAdvisorReport) async throws -> AdvisorReportWriteReceipt { fatalError() }
    func save(_ stored: StoredLatestAdvisorReport, expected anchor: AdvisorReportReadAnchor) async throws -> AdvisorReportWriteReceipt { fatalError() }
    func rollback(expected receipt: AdvisorReportWriteReceipt, restoring previous: StoredLatestAdvisorReport?) async throws {}
    func clear() async throws {}
}

private actor RuntimeHistoryRepository: AdvisorReportHistoryRepository {
    private var records: [AdvisorReportHistoryRecord]
    private let failReplacement: Bool
    private let failAfterReplacementCommit: Bool
    private let blockReplacement: Bool
    private var replacementStarted = false
    private var replacementStartWaiters: [CheckedContinuation<Void, Never>] = []
    private var replacementReleased = false
    private var replacementReleaseWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        records: [AdvisorReportHistoryRecord],
        failReplacement: Bool = false,
        failAfterReplacementCommit: Bool = false,
        blockReplacement: Bool = false
    ) {
        self.records = records
        self.failReplacement = failReplacement
        self.failAfterReplacementCommit = failAfterReplacementCommit
        self.blockReplacement = blockReplacement
    }

    func append(_ record: AdvisorReportHistoryRecord) async throws {
        records.append(record)
    }
    func page(offset: Int, limit: Int) async throws -> AdvisorReportHistoryPage {
        let newest = Array(records.reversed())
        let values = Array(newest.dropFirst(offset).prefix(limit))
        let consumed = offset + values.count
        return AdvisorReportHistoryPage(
            reports: values.map(\.summary),
            nextOffset: consumed < newest.count ? consumed : nil,
            totalCount: newest.count
        )
    }
    func page(
        query: AdvisorReportHistoryQuery,
        offset: Int,
        limit: Int
    ) async throws -> AdvisorReportHistoryPage {
        try await page(offset: offset, limit: limit)
    }
    func load(id: String) async throws -> AdvisorReportHistoryRecord? {
        records.first { $0.id == id }
    }
    func latest() async throws -> AdvisorReportHistoryRecord? { records.last }
    func count() async throws -> Int { records.count }
    func ensureCapacity() async throws {}
    func replaceAll(with records: [AdvisorReportHistoryRecord]) async throws {
        replacementStarted = true
        replacementStartWaiters.forEach { $0.resume() }
        replacementStartWaiters.removeAll()
        if blockReplacement && !replacementReleased {
            await withCheckedContinuation { replacementReleaseWaiters.append($0) }
        }
        if failReplacement { throw AdvisorReportHistoryRepositoryError.uncertainState }
        self.records = records
        if failAfterReplacementCommit {
            throw AdvisorReportHistoryRepositoryError.committedStateUncertain
        }
    }
    func remove(ids: [String]) async throws {
        records.removeAll { ids.contains($0.id) }
    }
    func allRecords() -> [AdvisorReportHistoryRecord] { records }
    func waitUntilReplacementStarted() async {
        if replacementStarted { return }
        await withCheckedContinuation { replacementStartWaiters.append($0) }
    }
    func releaseReplacement() {
        replacementReleased = true
        replacementReleaseWaiters.forEach { $0.resume() }
        replacementReleaseWaiters.removeAll()
    }
}

private actor BackupWritingRuntimeService: AdvisorAnalysisServicing {
    private let report: AdvisorReport
    private let record: AdvisorReportHistoryRecord
    private let history: RuntimeHistoryRepository
    private var started = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var finished = false
    private var finishWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        report: AdvisorReport,
        record: AdvisorReportHistoryRecord,
        history: RuntimeHistoryRepository
    ) {
        self.report = report
        self.record = record
        self.history = history
    }

    func generate() async throws -> AdvisorReport {
        started = true
        startWaiters.forEach { $0.resume() }
        startWaiters.removeAll()
        if !finished {
            await withCheckedContinuation { finishWaiters.append($0) }
        }
        try await history.append(record)
        return report
    }
    func restoreLatest() async throws -> AdvisorRestoreResult { .none }
    func cancel() async {}
    func shutdown() async {}
    func clearLatest() async throws {}
    func waitUntilGenerationStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func finishGeneration() {
        finished = true
        finishWaiters.forEach { $0.resume() }
        finishWaiters.removeAll()
    }
}

private actor RuntimeAdvisorFactory {
    let runtime: AppBootstrap.AdvisorRuntime
    init(_ runtime: AppBootstrap.AdvisorRuntime) { self.runtime = runtime }
    func make() -> AppBootstrap.AdvisorRuntime { runtime }
}

private actor BlockingRuntimeAdvisorFactory {
    let runtime: AppBootstrap.AdvisorRuntime
    let base: URL
    private var started = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var callCount = 0

    init(runtime: AppBootstrap.AdvisorRuntime, base: URL) {
        self.runtime = runtime
        self.base = base
    }
    func make() async throws -> AppBootstrap.AdvisorRuntime {
        callCount += 1
        started = true
        startWaiters.forEach { $0.resume() }
        startWaiters.removeAll()
        if !released { await withCheckedContinuation { releaseWaiters.append($0) } }
        let root = base.appendingPathComponent(AppBootstrap.storageDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("factory-late".utf8).write(to: root.appendingPathComponent("factory-marker"))
        return runtime
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func release() {
        released = true
        releaseWaiters.forEach { $0.resume() }
        releaseWaiters.removeAll()
    }
}

private actor RuntimeCompletionCounter {
    private(set) var value = 0
    func record() { value += 1 }
}

private actor BlockingDeletionComponent: LocalDataComponentDeleting {
    private(set) var callCount = 0
    private var started = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
    func delete() async throws {
        callCount += 1; started = true
        startWaiters.forEach { $0.resume() }; startWaiters.removeAll()
        if !released { await withCheckedContinuation { releaseWaiters.append($0) } }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func release() {
        released = true
        releaseWaiters.forEach { $0.resume() }; releaseWaiters.removeAll()
    }
}

private actor SequencedDeletionComponent: LocalDataComponentDeleting {
    private(set) var callCount = 0
    func delete() async throws {
        callCount += 1
        if callCount == 1 { throw CocoaError(.fileWriteUnknown) }
    }
}

private actor RuntimeMarketRepository: MarketCacheRepository {
    func load() async throws -> MarketCacheSnapshot? { nil }
    func save(_ snapshot: MarketCacheSnapshot, expectedRevision: Int?) async throws {}
}
private actor RuntimeIntelligenceRepository: IntelligenceRepository {
    func load() async throws -> IntelligenceState? { nil }
    func save(_ state: IntelligenceState, expectedRevision: Int?) async throws {}
    func resetAfterCorruption() async throws {}
    func clear() async throws {}
}
private actor DoubleBlockedMarketFactory {
    private var calls = 0; private var waiters: [CheckedContinuation<Void, Never>] = []
    private var releases: [CheckedContinuation<Void, Never>] = []
    func make() async -> AppBootstrap.MarketDataRuntime {
        calls += 1; waiters.forEach { $0.resume() }; waiters.removeAll()
        await withCheckedContinuation { releases.append($0) }
        return AppBootstrap.MarketDataRuntime(cacheRepository: RuntimeMarketRepository())
    }
    func waitForTwo() async { while calls < 2 { await withCheckedContinuation { waiters.append($0) } } }
    func releaseOne() { if !releases.isEmpty { releases.removeFirst().resume() } }
    func releaseAll() { releases.forEach { $0.resume() }; releases.removeAll() }
}
private actor DoubleBlockedIntelligenceFactory {
    private var calls = 0; private var waiters: [CheckedContinuation<Void, Never>] = []
    private var releases: [CheckedContinuation<Void, Never>] = []
    func make() async -> AppBootstrap.IntelligenceRuntime {
        calls += 1; waiters.forEach { $0.resume() }; waiters.removeAll()
        await withCheckedContinuation { releases.append($0) }
        return AppBootstrap.IntelligenceRuntime(repository: RuntimeIntelligenceRepository())
    }
    func waitForTwo() async { while calls < 2 { await withCheckedContinuation { waiters.append($0) } } }
    func releaseOne() { if !releases.isEmpty { releases.removeFirst().resume() } }
    func releaseAll() { releases.forEach { $0.resume() }; releases.removeAll() }
}
private actor CountingDeletionComponent: LocalDataComponentDeleting {
    private(set) var callCount = 0
    func delete() async throws { callCount += 1 }
}
