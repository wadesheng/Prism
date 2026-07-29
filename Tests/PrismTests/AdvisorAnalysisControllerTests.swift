import Foundation
import Testing
@testable import Prism

@Suite("Advisor analysis controller")
@MainActor
struct AdvisorAnalysisControllerTests {
    @Test("Key lifecycle stores only in the credential store and deletion preserves reports")
    func keyLifecycle() async throws {
        let report = try Self.report()
        let credentials = ControllerCredentialStore()
        let service = ControllerAdvisorService(restore: .current(report))
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: ControllerProvider(),
            service: service
        )

        await controller.restoreLatest()
        await controller.saveKey("sk-private-draft")
        #expect(controller.keyStatus == .configured)
        #expect(credentials.savedValues == ["sk-private-draft"])
        #expect(!Mirror(reflecting: controller).children.contains {
            ($0.value as? String) == "sk-private-draft"
        })

        await controller.deleteKey()
        #expect(controller.keyStatus == .missing)
        #expect(controller.latestReport == report)
        #expect(credentials.deleteCount == 1)
    }

    @Test("Connection and generation failures preserve the existing report and each other's state")
    func independentFailureStates() async throws {
        let report = try Self.report()
        let provider = ControllerProvider(connectionError: AdvisorProviderError.invalidKey)
        let service = ControllerAdvisorService(
            generate: .failure(AdvisorAnalysisServiceError.provider(.rateLimitedOrQuota)),
            restore: .current(report)
        )
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(initial: "configured"),
            provider: provider,
            service: service
        )

        await controller.restoreLatest()
        await controller.testConnection()
        #expect(controller.connectionStatus == .failed(.invalidKey))
        #expect(controller.latestReport == report)

        await controller.generate()
        #expect(controller.generationStatus == .failed(.rateLimitedOrQuota))
        #expect(controller.connectionStatus == .failed(.invalidKey))
        #expect(controller.latestReport == report)
    }

    @Test("Changing OpenAI Base URL revokes destination-dependent readiness")
    func baseURLChangeRevokesReadiness() async throws {
        let providerDefaults = isolatedDefaults("provider")
        let automationDefaults = isolatedDefaults("automation")
        let preferences = CloudAdvisorProviderPreferences(
            defaults: providerDefaults,
            defaultSelection: .openAIResponses
        )
        preferences.confirmUse(
            of: .openAIResponses,
            at: Date(timeIntervalSince1970: 1_783_737_600)
        )
        let dailyPreferences = AdvisorDailyAnalysisPreferences(
            defaults: automationDefaults,
            providerID: CloudAdvisorProviderID.openAIResponses.rawValue
        )
        try dailyPreferences.enable(
            providerID: CloudAdvisorProviderID.openAIResponses.rawValue,
            disclosureVersion: AdvisorAutomaticAuthorization.currentDisclosureVersion,
            privacyVersion: AdvisorAutomaticAuthorization.currentPrivacyVersion,
            enabledAt: Date(timeIntervalSince1970: 1_783_737_601)
        )
        let credentials = ControllerCredentialStore(initial: "configured")
        let controller = AdvisorAnalysisController(
            credentialsByProvider: [
                .openAIResponses: credentials,
                .deepSeekChatCompletions: ControllerCredentialStore(),
            ],
            providerPreferences: preferences,
            provider: ControllerProvider(),
            service: ControllerAdvisorService(),
            dailyPreferences: dailyPreferences
        )
        await controller.refreshKeyStatus()
        await controller.testConnection()
        #expect(controller.connectionStatus == .succeeded)
        #expect(controller.hasCurrentProviderUseConfirmation)
        #expect(dailyPreferences.isEnabled)

        #expect(
            try controller.setOpenAIBaseURL(
                "http://gateway.example.com/openai/v1"
            )
        )

        #expect(
            controller.openAIBaseURLString
                == "http://gateway.example.com/openai/v1"
        )
        #expect(controller.connectionStatus == .idle)
        #expect(!controller.hasCurrentProviderUseConfirmation)
        #expect(!dailyPreferences.isEnabled)
    }

    @Test("Generation refuses a persisted confirmation for a different OpenAI destination")
    func generationRequiresDestinationConfirmation() async throws {
        let defaults = isolatedDefaults("destination-confirmation")
        let initial = CloudAdvisorProviderPreferences(
            defaults: defaults,
            defaultSelection: .openAIResponses
        )
        initial.confirmUse(
            of: .openAIResponses,
            at: Date(timeIntervalSince1970: 1_783_737_600)
        )
        defaults.set(
            "http://gateway.example.com/openai/v1",
            forKey: CloudAdvisorProviderPreferences.StorageKey.openAIBaseURL
        )
        let restored = CloudAdvisorProviderPreferences(
            defaults: defaults,
            defaultSelection: .openAIResponses
        )
        let service = CountingControllerAdvisorService()
        let controller = AdvisorAnalysisController(
            credentialsByProvider: [
                .openAIResponses: ControllerCredentialStore(
                    initial: "configured"
                ),
                .deepSeekChatCompletions: ControllerCredentialStore(),
            ],
            providerPreferences: restored,
            provider: ControllerProvider(),
            service: service
        )

        await controller.generate()

        #expect(
            controller.generationStatus
                == .failed(.providerConfirmationRequired)
        )
        #expect(await service.generateCount == 0)
    }

    @Test("Restore distinguishes current, stale, and absent reports")
    func restoreStates() async throws {
        let report = try Self.report()
        let metadata = try StoredLatestAdvisorReport(report: report).metadata
        let service = ControllerAdvisorService(restore: .current(report))
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )

        await controller.restoreLatest()
        #expect(controller.latestReport == report)
        #expect(controller.staleMetadata == nil)

        await service.setRestore(.stale(metadata))
        await controller.restoreLatest()
        #expect(controller.latestReport == nil)
        #expect(controller.staleMetadata == metadata)

        await service.setRestore(.none)
        await controller.restoreLatest()
        #expect(controller.latestReport == nil)
        #expect(controller.staleMetadata == nil)
    }

    @Test("Deleting a key cancels and awaits generation before touching credential storage")
    func deleteWaitsForGeneration() async {
        let order = ControllerOrderRecorder()
        let service = ControllerAdvisorService(blockGeneration: true, order: order)
        let credentials = ControllerCredentialStore(initial: "configured", order: order)
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: ControllerProvider(),
            service: service
        )

        let generation = Task { await controller.generate() }
        await service.waitUntilGenerationStarted()
        let deletion = Task { await controller.deleteKey() }
        await service.waitUntilCancelCalled()
        #expect(credentials.deleteCount == 0)
        await service.finishCancellation()
        await deletion.value
        await generation.value

        #expect(order.values == ["generate", "cancel", "cancel-finished", "delete-key"])
        #expect(controller.keyStatus == .missing)
        #expect(controller.generationStatus == .idle)
    }

    @Test("Shutdown cancels and awaits the in-flight generation")
    func shutdownWaits() async {
        let service = ControllerAdvisorService(blockGeneration: true)
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )
        let generation = Task { await controller.generate() }
        await service.waitUntilGenerationStarted()
        let shutdown = Task { await controller.shutdown() }
        await service.waitUntilCancelCalled()
        #expect(!(await service.shutdownReturned))
        await service.finishCancellation()
        await shutdown.value
        await generation.value
        #expect(await service.shutdownReturned)
        #expect(controller.generationStatus == .idle)
    }

    @Test("Backup lease waits for the current report and rejects new generation")
    func backupLeaseWaitsAndPausesGeneration() async throws {
        let report = try Self.report()
        let service = BackupLeaseControllerAdvisorService(report: report)
        let gate = ControllerAsyncGate()
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )

        let generation = Task { await controller.generate() }
        await service.waitUntilGenerationStarted()
        let backup = Task { @MainActor in
            try await controller.withGenerationPausedForBackup {
                await gate.enterAndWait()
                return "snapshot"
            }
        }

        await service.finishGeneration()
        await gate.waitUntilEntered()
        await controller.generate()
        #expect(await service.generateCount == 1)

        await gate.release()
        #expect(try await backup.value == "snapshot")
        await generation.value
        #expect(controller.generationStatus == .idle)
    }

    @Test("Stable error mapping does not expose provider or storage descriptions")
    func stableErrorMapping() {
        #expect(AdvisorAnalysisController.userError(for: AdvisorProviderError.missingKey) == .missingKey)
        #expect(AdvisorAnalysisController.userError(for: AdvisorProviderError.responseTooLarge) == .invalidResponse)
        #expect(AdvisorAnalysisController.userError(for: AdvisorAnalysisServiceError.staleInput) == .staleData)
        #expect(AdvisorAnalysisController.userError(for: AdvisorAnalysisServiceError.storageLocked) == .secureStorage)
        #expect(AdvisorAnalysisController.userError(for: SecretControllerError("raw-body sk-secret")) == .serviceUnavailable)
        #expect(!String(describing: AdvisorAnalysisController.userError(
            for: SecretControllerError("raw-body sk-secret")
        )).contains("secret"))
    }

    @Test("Credential mutations are ordered and a blocked save cannot recreate a deleted key")
    func credentialMutationOwnership() async {
        let credentials = SequencedControllerCredentialStore(blockFirstSave: true)
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: ControllerProvider(),
            service: ControllerAdvisorService()
        )
        let save = Task { await controller.saveKey("late-key") }
        await credentials.waitUntilSaveStarted()
        let deletion = Task { await controller.deleteKey() }
        await Task.yield()
        #expect(credentials.events == ["save-start"])
        credentials.releaseSave()
        await save.value
        await deletion.value

        #expect(credentials.events == [
            "save-start", "save-finish", "delete-start", "delete-finish"
        ])
        #expect(credentials.storedValue == nil)
        #expect(controller.keyStatus == .missing)
    }

    @Test("A late key refresh cannot overwrite a newer deletion")
    func staleRefreshCannotPublish() async {
        let credentials = SequencedControllerCredentialStore(
            initial: "configured",
            blockFirstRead: true
        )
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: ControllerProvider(),
            service: ControllerAdvisorService()
        )
        let refresh = Task { await controller.refreshKeyStatus() }
        await credentials.waitUntilReadStarted()
        let deletion = Task { await controller.deleteKey() }
        await Task.yield()
        credentials.releaseRead()
        await deletion.value
        await refresh.value
        #expect(controller.keyStatus == .missing)
    }

    @Test("Credential mutation failures publish only their owned stable status")
    func credentialErrorMatrix() async {
        let saveCredentials = SequencedControllerCredentialStore(failSave: true)
        let saveController = AdvisorAnalysisController(
            credentials: saveCredentials,
            provider: ControllerProvider(),
            service: ControllerAdvisorService()
        )
        await saveController.saveKey("not-stored")
        #expect(saveController.keyStatus == .failed)
        #expect(saveCredentials.storedValue == nil)

        let deleteCredentials = SequencedControllerCredentialStore(
            initial: "preserved",
            failDelete: true
        )
        let deleteController = AdvisorAnalysisController(
            credentials: deleteCredentials,
            provider: ControllerProvider(),
            service: ControllerAdvisorService()
        )
        await deleteController.deleteKey()
        #expect(deleteController.keyStatus == .unavailable)
        #expect(deleteCredentials.storedValue == "preserved")
    }

    @Test("A newer generation owns report publication over an older restore")
    func generationInvalidatesRestore() async throws {
        let old = try Self.report(generatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let newest = try Self.report(generatedAt: Date(timeIntervalSince1970: 1_700_000_100))
        let service = PublicationAdvisorService(
            restoreResult: .success(.current(old)),
            generationResult: .success(newest),
            suspendRestore: true
        )
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )
        let restore = Task { await controller.restoreLatest() }
        await service.waitUntilRestoreStarted()
        await controller.generate()
        #expect(controller.latestReport == newest)
        await service.releaseRestore()
        await restore.value
        #expect(controller.latestReport == newest)
        #expect(controller.staleMetadata == nil)
        await controller.restoreLatest()
        #expect(controller.latestReport == old)
    }

    @Test("A restore failure cannot replace an active generation state")
    func restoreFailureDuringGeneration() async {
        let service = PublicationAdvisorService(
            restoreResult: .failure(AdvisorAnalysisServiceError.corruptStorage),
            generationResult: .failure(AdvisorAnalysisServiceError.cancelled),
            suspendRestore: true,
            suspendGeneration: true
        )
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )
        let restore = Task { await controller.restoreLatest() }
        await service.waitUntilRestoreStarted()
        let generation = Task { await controller.generate() }
        await service.waitUntilGenerationStarted()
        await service.releaseRestore()
        await restore.value
        #expect(controller.generationStatus == .generating)
        await service.releaseGeneration()
        await generation.value
    }

    @Test("Shutdown is terminal and post-shutdown entry points perform no work")
    func shutdownIsTerminal() async {
        let credentials = SequencedControllerCredentialStore(initial: "configured")
        let provider = CountingControllerProvider()
        let service = CountingControllerAdvisorService()
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: provider,
            service: service
        )
        await controller.shutdown()
        let beforeCredentials = credentials.events
        await controller.refreshKeyStatus()
        await controller.saveKey("must-not-save")
        await controller.deleteKey()
        await controller.testConnection()
        await controller.generate()
        await controller.restoreLatest()

        #expect(credentials.events == beforeCredentials)
        #expect(await provider.connectionCount == 0)
        #expect(await service.generateCount == 0)
        #expect(await service.restoreCount == 0)
        #expect(await service.shutdownCount == 1)
    }

    @Test("Shutdown awaits an already-owned credential mutation and suppresses its late result")
    func shutdownAwaitsCredentialMutation() async {
        let credentials = SequencedControllerCredentialStore(blockFirstSave: true)
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: ControllerProvider(),
            service: ControllerAdvisorService()
        )
        let save = Task { await controller.saveKey("finishes-during-shutdown") }
        await credentials.waitUntilSaveStarted()
        let shutdown = Task { await controller.shutdown() }
        await Task.yield()
        #expect(credentials.events == ["save-start"])
        credentials.releaseSave()
        await shutdown.value
        await save.value
        #expect(credentials.storedValue == "finishes-during-shutdown")
        #expect(controller.keyStatus != .configured)
        await controller.deleteKey()
        #expect(credentials.storedValue == "finishes-during-shutdown")
    }

    @Test("Key deletion is exclusive and rejects every late operation until publication finishes")
    func deletionIsExclusive() async {
        let credentials = SequencedControllerCredentialStore(
            initial: "configured",
            blockFirstDelete: true
        )
        let provider = CountingControllerProvider()
        let service = CountingControllerAdvisorService()
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: provider,
            service: service
        )
        let deletion = Task { await controller.deleteKey() }
        await credentials.waitUntilDeleteStarted()
        let before = credentials.events

        let refresh = Task { await controller.refreshKeyStatus() }
        let save = Task { await controller.saveKey("must-not-save-during-delete") }
        let connection = Task { await controller.testConnection() }
        let generation = Task { await controller.generate() }
        let restore = Task { await controller.restoreLatest() }
        for _ in 0..<10 { await Task.yield() }
        #expect(credentials.events == before)
        #expect(await provider.connectionCount == 0)
        #expect(await service.generateCount == 0)
        #expect(await service.restoreCount == 0)

        credentials.releaseDelete()
        await deletion.value
        await refresh.value
        await save.value
        await connection.value
        await generation.value
        await restore.value
        #expect(controller.keyStatus == .missing)
        await controller.saveKey("configured-after-delete")
        #expect(controller.keyStatus == .configured)
        #expect(credentials.storedValue == "configured-after-delete")
    }

    @Test("Refresh physically follows a previously submitted blocked save")
    func refreshQueuesBehindSave() async {
        let credentials = SequencedControllerCredentialStore(blockFirstSave: true)
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: ControllerProvider(),
            service: ControllerAdvisorService()
        )
        let save = Task { await controller.saveKey("configured") }
        await credentials.waitUntilSaveStarted()
        let refresh = Task { await controller.refreshKeyStatus() }
        await Task.yield()
        #expect(credentials.events == ["save-start"])
        credentials.releaseSave()
        await save.value
        await refresh.value
        #expect(credentials.events == [
            "save-start", "save-finish", "read-start", "read-finish"
        ])
        #expect(controller.keyStatus == .configured)
    }

    @Test("Refresh during a blocked deletion is rejected and deletion remains authoritative")
    func refreshDuringDeleteIsNoop() async {
        let credentials = SequencedControllerCredentialStore(
            initial: "configured",
            blockFirstDelete: true
        )
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: ControllerProvider(),
            service: ControllerAdvisorService()
        )
        let deletion = Task { await controller.deleteKey() }
        await credentials.waitUntilDeleteStarted()
        let refresh = Task { await controller.refreshKeyStatus() }
        await Task.yield()
        #expect(credentials.events == ["delete-start"])
        credentials.releaseDelete()
        await deletion.value
        await refresh.value
        #expect(credentials.events == ["delete-start", "delete-finish"])
        #expect(controller.keyStatus == .missing)
    }

    @Test("A save submitted after a blocked refresh owns the final physical and published state")
    func saveQueuesBehindEarlierRefresh() async {
        let credentials = SequencedControllerCredentialStore(
            initial: "old",
            blockFirstRead: true
        )
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: ControllerProvider(),
            service: ControllerAdvisorService()
        )
        let refresh = Task { await controller.refreshKeyStatus() }
        await credentials.waitUntilReadStarted()
        let save = Task { await controller.saveKey("new") }
        await Task.yield()
        #expect(credentials.events == ["read-start"])
        credentials.releaseRead()
        await refresh.value
        await save.value
        #expect(credentials.events == [
            "read-start", "read-finish", "save-start", "save-finish"
        ])
        #expect(credentials.storedValue == "new")
        #expect(controller.keyStatus == .configured)
    }

    @Test("Shutdown intersecting deletion remains terminal after the physical delete")
    func shutdownDuringDelete() async {
        let credentials = SequencedControllerCredentialStore(
            initial: "configured",
            blockFirstDelete: true
        )
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: ControllerProvider(),
            service: ControllerAdvisorService()
        )
        let deletion = Task { await controller.deleteKey() }
        await credentials.waitUntilDeleteStarted()
        let shutdown = Task { await controller.shutdown() }
        await Task.yield()
        credentials.releaseDelete()
        await shutdown.value
        await deletion.value
        #expect(credentials.storedValue == nil)
        await controller.saveKey("must-not-return")
        await controller.refreshKeyStatus()
        #expect(credentials.storedValue == nil)
        #expect(credentials.events == ["delete-start", "delete-finish"])
    }

    @Test("Concurrent shutdown callers join the same complete shutdown")
    func concurrentShutdownJoins() async {
        let service = ControllerAdvisorService(blockGeneration: true)
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )
        let generation = Task { await controller.generate() }
        await service.waitUntilGenerationStarted()
        let completions = ControllerCompletionCounter()
        let first = Task { await controller.shutdown(); await completions.record() }
        let second = Task { await controller.shutdown(); await completions.record() }
        await service.waitUntilCancelCalled()
        for _ in 0..<10 { await Task.yield() }
        #expect(await completions.value == 0)
        await service.finishCancellation()
        await first.value
        await second.value
        await generation.value
        #expect(await completions.value == 2)
    }

    @Test("Shutdown awaits a tracked blocked refresh and suppresses its result")
    func shutdownAwaitsRefresh() async {
        let credentials = SequencedControllerCredentialStore(
            initial: "configured",
            blockFirstRead: true
        )
        let controller = AdvisorAnalysisController(
            credentials: credentials,
            provider: ControllerProvider(),
            service: ControllerAdvisorService()
        )
        let refresh = Task { await controller.refreshKeyStatus() }
        await credentials.waitUntilReadStarted()
        let shutdown = Task { await controller.shutdown() }
        await Task.yield()
        #expect(credentials.events == ["read-start"])
        credentials.releaseRead()
        await shutdown.value
        await refresh.value
        #expect(credentials.events == ["read-start", "read-finish"])
        #expect(controller.keyStatus != .configured)
    }

    @Test("History pagination is single-flight and a refresh supersedes an older page")
    func historyPaginationOwnership() async throws {
        let firstRecord = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000001")!
        )
        let olderRecord = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_699_999_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000002")!
        )
        let refreshedRecord = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_700_001_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000003")!
        )
        let service = SequencedHistoryControllerService(
            pages: [
                0: AdvisorReportHistoryPage(
                    reports: [firstRecord.summary], nextOffset: 1, totalCount: 2
                ),
                1: AdvisorReportHistoryPage(
                    reports: [olderRecord.summary], nextOffset: nil, totalCount: 2
                ),
            ],
            records: [:],
            blockedPageOffsets: [1]
        )
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )
        await controller.refreshHistory()

        let firstLoad = Task { await controller.loadMoreHistory() }
        await service.waitUntilPageStarted(offset: 1)
        let duplicateLoad = Task { await controller.loadMoreHistory() }
        await Task.yield()
        #expect(await service.pageCallCount(offset: 1) == 1)

        await service.setPage(
            AdvisorReportHistoryPage(
                reports: [refreshedRecord.summary], nextOffset: nil, totalCount: 1
            ),
            offset: 0
        )
        await controller.refreshHistory()
        await service.releasePage(offset: 1)
        await firstLoad.value
        await duplicateLoad.value

        #expect(controller.historyPage.reports.map(\.id) == [refreshedRecord.id])
        #expect(controller.historyPage.totalCount == 1)
    }

    @Test("History pagination refreshes when the repository generation changes")
    func historyPaginationSnapshotChange() async throws {
        let original = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000021")!
        )
        let shifted = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_699_999_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000022")!
        )
        let newest = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_700_001_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000023")!
        )
        let service = SequencedHistoryControllerService(
            pages: [
                0: AdvisorReportHistoryPage(
                    reports: [original.summary], nextOffset: 1, totalCount: 2,
                    snapshotGeneration: 1
                ),
                1: AdvisorReportHistoryPage(
                    reports: [shifted.summary], nextOffset: 2, totalCount: 3,
                    snapshotGeneration: 2
                ),
            ],
            records: [:]
        )
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )
        await controller.refreshHistory()
        await service.setPage(
            AdvisorReportHistoryPage(
                reports: [newest.summary], nextOffset: 1, totalCount: 3,
                snapshotGeneration: 2
            ),
            offset: 0
        )

        await controller.loadMoreHistory()

        #expect(controller.historyPage.reports.map(\.id) == [newest.id])
        #expect(controller.historyPage.snapshotGeneration == 2)
        #expect(await service.pageCallCount(offset: 0) == 2)
    }

    @Test("A late history detail cannot replace a newer selection")
    func historySelectionOwnership() async throws {
        let old = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000011")!
        )
        let newest = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_001),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000012")!
        )
        let service = SequencedHistoryControllerService(
            pages: [:],
            records: [old.id: old, newest.id: newest],
            blockedRecordIDs: [old.id]
        )
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )

        let firstSelection = Task { await controller.selectHistoryRecord(id: old.id) }
        await service.waitUntilRecordStarted(id: old.id)
        await controller.selectHistoryRecord(id: newest.id)
        await service.releaseRecord(id: old.id)
        await firstSelection.value

        #expect(controller.selectedHistoryRecord == newest)
    }

    @Test("Applying a history query and confirmed deletion refreshes list and detail state")
    func historyQueryAndDeletionWorkflow() async throws {
        let first = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000031")!
        )
        let second = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_001),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000032")!
        )
        let service = MutableHistoryControllerService(records: [first, second])
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )
        let query = try AdvisorReportHistoryQuery(
            origin: .manual,
            text: "当前净资产为非负"
        )

        await controller.applyHistoryQuery(query)
        #expect(
            controller.historyPage.reports
                .map(\.id)
                == [second.id, first.id]
        )
        await controller.selectHistoryRecord(id: second.id)
        await controller.deleteHistory(ids: [second.id])

        #expect(controller.historyQuery == query)
        #expect(controller.historyPage.reports.map(\.id) == [first.id])
        #expect(controller.selectedHistoryRecord == nil)
        #expect(await service.deletedIDs == [[second.id]])
    }

    @Test("History deletion is rejected while generation owns report publication")
    func historyDeletionDuringGeneration() async throws {
        let report = try Self.report()
        let service = PublicationAdvisorService(
            restoreResult: .success(.none),
            generationResult: .success(report),
            suspendGeneration: true
        )
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )

        let generation = Task { await controller.generate() }
        await service.waitUntilGenerationStarted()
        await controller.deleteHistory(ids: [AdvisorReportHistorySummary.historyID(UUID())])
        await service.releaseGeneration()
        await generation.value

        #expect(await service.historyDeleteCount == 0)
        #expect(controller.latestReport == report)
    }

    @Test("History deletion invalidates a blocked detail publication")
    func historyDeletionInvalidatesDetail() async throws {
        let saved = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000041")!
        )
        let service = SequencedHistoryControllerService(
            pages: [:],
            records: [saved.id: saved],
            blockedRecordIDs: [saved.id]
        )
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )

        let selection = Task { await controller.selectHistoryRecord(id: saved.id) }
        await service.waitUntilRecordStarted(id: saved.id)
        await controller.deleteHistory(ids: [saved.id])
        await service.releaseRecord(id: saved.id)
        await selection.value

        #expect(controller.selectedHistoryRecord == nil)
    }

    @Test("History deletion excludes generation and detail reads until it finishes")
    func historyDeletionOwnsMutationWindow() async throws {
        let saved = try Self.historyRecord(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            id: UUID(uuidString: "a2000000-0000-0000-0000-000000000051")!
        )
        let service = MutableHistoryControllerService(
            records: [saved],
            blockDeletion: true
        )
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )

        let deletion = Task { await controller.deleteHistory(ids: [saved.id]) }
        await service.waitUntilDeletionStarted()
        await controller.generate()
        await controller.selectHistoryRecord(id: saved.id)
        #expect(await service.recordReadCount == 0)
        await service.releaseDeletion()
        await deletion.value

        #expect(await service.generateCount == 0)
        #expect(controller.selectedHistoryRecord == nil)
    }

    @Test("A failed post-deletion restore clears the possibly deleted current report")
    func failedRestoreAfterHistoryDeletionFailsClosed() async throws {
        let report = try Self.report()
        let service = FailingPostDeletionRestoreControllerService(report: report)
        let controller = AdvisorAnalysisController(
            credentials: ControllerCredentialStore(),
            provider: ControllerProvider(),
            service: service
        )

        await controller.restoreLatest()
        #expect(controller.latestReport == report)
        await controller.deleteHistory(ids: [AdvisorReportHistorySummary.historyID(UUID())])

        #expect(controller.latestReport == nil)
        #expect(controller.staleMetadata == nil)
    }

    private static func report(
        generatedAt: Date? = nil
    ) throws -> AdvisorReport {
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            generatedAt: generatedAt
        )
        let candidate = try DeepSeekAdvisorRequestFactory()
            .locallyValidatedFallback(for: input)
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: OpenAIAdvisorConfiguration.providerID,
            requestModelID: OpenAIAdvisorConfiguration.requestModelID,
            responseModelID: OpenAIAdvisorConfiguration.requestModelID,
            promptVersion: OpenAIAdvisorRequestFactory.promptVersion,
            generatedAt: input.generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
        return try AdvisorReport.finalize(guarded: guarded, audit: audit)
    }

    private func isolatedDefaults(_ suffix: String) -> UserDefaults {
        let suite = "AdvisorAnalysisControllerTests.\(suffix).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private static func historyRecord(
        generatedAt: Date,
        id: UUID
    ) throws -> AdvisorReportHistoryRecord {
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            generatedAt: generatedAt
        )
        return try AdvisorReportHistoryRecord(
            id: id,
            origin: .manual,
            report: report(generatedAt: generatedAt),
            input: input
        )
    }
}

private struct SecretControllerError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private final class ControllerOrderRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []
    var values: [String] { lock.withLock { storage } }
    func append(_ value: String) { lock.withLock { storage.append(value) } }
}

private actor ControllerCompletionCounter {
    private(set) var value = 0
    func record() { value += 1 }
}

private actor SequencedHistoryControllerService: AdvisorAnalysisServicing {
    private var pages: [Int: AdvisorReportHistoryPage]
    private let records: [String: AdvisorReportHistoryRecord]
    private var blockedPageOffsets: Set<Int>
    private var blockedRecordIDs: Set<String>
    private var releasedPageOffsets: Set<Int> = []
    private var releasedRecordIDs: Set<String> = []
    private var pageCalls: [Int: Int] = [:]
    private var startedPageOffsets: Set<Int> = []
    private var startedRecordIDs: Set<String> = []
    private var pageStartWaiters: [Int: [CheckedContinuation<Void, Never>]] = [:]
    private var recordStartWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var pageReleaseWaiters: [Int: [CheckedContinuation<Void, Never>]] = [:]
    private var recordReleaseWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    init(
        pages: [Int: AdvisorReportHistoryPage],
        records: [String: AdvisorReportHistoryRecord],
        blockedPageOffsets: Set<Int> = [],
        blockedRecordIDs: Set<String> = []
    ) {
        self.pages = pages
        self.records = records
        self.blockedPageOffsets = blockedPageOffsets
        self.blockedRecordIDs = blockedRecordIDs
    }

    func generate() async throws -> AdvisorReport { throw AdvisorAnalysisServiceError.cancelled }
    func restoreLatest() async throws -> AdvisorRestoreResult { .none }
    func cancel() async {}
    func shutdown() async {}
    func clearLatest() async throws {}
    func deleteHistory(ids: [String]) async throws {}

    func historyPage(offset: Int, limit: Int) async throws -> AdvisorReportHistoryPage {
        pageCalls[offset, default: 0] += 1
        startedPageOffsets.insert(offset)
        pageStartWaiters.removeValue(forKey: offset)?.forEach { $0.resume() }
        if blockedPageOffsets.contains(offset), !releasedPageOffsets.contains(offset) {
            await withCheckedContinuation { pageReleaseWaiters[offset, default: []].append($0) }
        }
        return pages[offset] ?? AdvisorReportHistoryPage(
            reports: [], nextOffset: nil, totalCount: 0
        )
    }

    func historyRecord(id: String) async throws -> AdvisorReportHistoryRecord? {
        startedRecordIDs.insert(id)
        recordStartWaiters.removeValue(forKey: id)?.forEach { $0.resume() }
        if blockedRecordIDs.contains(id), !releasedRecordIDs.contains(id) {
            await withCheckedContinuation { recordReleaseWaiters[id, default: []].append($0) }
        }
        return records[id]
    }

    func waitUntilPageStarted(offset: Int) async {
        if startedPageOffsets.contains(offset) { return }
        await withCheckedContinuation { pageStartWaiters[offset, default: []].append($0) }
    }

    func waitUntilRecordStarted(id: String) async {
        if startedRecordIDs.contains(id) { return }
        await withCheckedContinuation { recordStartWaiters[id, default: []].append($0) }
    }

    func releasePage(offset: Int) {
        releasedPageOffsets.insert(offset)
        pageReleaseWaiters.removeValue(forKey: offset)?.forEach { $0.resume() }
    }

    func releaseRecord(id: String) {
        releasedRecordIDs.insert(id)
        recordReleaseWaiters.removeValue(forKey: id)?.forEach { $0.resume() }
    }

    func pageCallCount(offset: Int) -> Int { pageCalls[offset, default: 0] }

    func setPage(_ page: AdvisorReportHistoryPage, offset: Int) {
        pages[offset] = page
    }
}

private actor MutableHistoryControllerService: AdvisorAnalysisServicing {
    private var records: [AdvisorReportHistoryRecord]
    private let blockDeletion: Bool
    private var deletionStarted = false
    private var deletionStartWaiters: [CheckedContinuation<Void, Never>] = []
    private var deletionReleased = false
    private var deletionReleaseWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var deletedIDs: [[String]] = []
    private(set) var generateCount = 0
    private(set) var recordReadCount = 0

    init(
        records: [AdvisorReportHistoryRecord],
        blockDeletion: Bool = false
    ) {
        self.records = records
        self.blockDeletion = blockDeletion
    }

    func generate() async throws -> AdvisorReport {
        generateCount += 1
        throw AdvisorAnalysisServiceError.cancelled
    }
    func restoreLatest() async throws -> AdvisorRestoreResult { .none }
    func cancel() async {}
    func shutdown() async {}
    func clearLatest() async throws {}

    func historyPage(
        query: AdvisorReportHistoryQuery,
        offset: Int,
        limit: Int
    ) async throws -> AdvisorReportHistoryPage {
        let matches = records.reversed().filter {
            query.matches($0.summary)
                && (query.text.isEmpty || WorkspaceSearch.matches(
                    query: query.text,
                    fields: $0.localRenderedSearchFields
                ))
        }
        let page = Array(matches.dropFirst(offset).prefix(limit))
        let consumed = offset + page.count
        return AdvisorReportHistoryPage(
            reports: page.map(\.summary),
            nextOffset: consumed < matches.count ? consumed : nil,
            totalCount: matches.count
        )
    }

    func historyRecord(id: String) async throws -> AdvisorReportHistoryRecord? {
        recordReadCount += 1
        return records.first { $0.id == id }
    }

    func deleteHistory(ids: [String]) async throws {
        deletionStarted = true
        deletionStartWaiters.forEach { $0.resume() }
        deletionStartWaiters.removeAll()
        if blockDeletion && !deletionReleased {
            await withCheckedContinuation { deletionReleaseWaiters.append($0) }
        }
        deletedIDs.append(ids)
        records.removeAll { ids.contains($0.id) }
    }

    func waitUntilDeletionStarted() async {
        if deletionStarted { return }
        await withCheckedContinuation { deletionStartWaiters.append($0) }
    }

    func releaseDeletion() {
        deletionReleased = true
        deletionReleaseWaiters.forEach { $0.resume() }
        deletionReleaseWaiters.removeAll()
    }

}

private actor FailingPostDeletionRestoreControllerService: AdvisorAnalysisServicing {
    private let report: AdvisorReport
    private var restoreCount = 0

    init(report: AdvisorReport) { self.report = report }

    func generate() async throws -> AdvisorReport { throw AdvisorAnalysisServiceError.cancelled }
    func restoreLatest() async throws -> AdvisorRestoreResult {
        restoreCount += 1
        if restoreCount == 1 { return .current(report) }
        throw AdvisorAnalysisServiceError.storageFailure
    }
    func cancel() async {}
    func shutdown() async {}
    func clearLatest() async throws {}
    func deleteHistory(ids: [String]) async throws {}
}

private final class ControllerCredentialStore: AdvisorCredentialManaging, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    private var savedStorage: [String] = []
    private var deletionStorage = 0
    private let order: ControllerOrderRecorder?

    var savedValues: [String] { lock.withLock { savedStorage } }
    var deleteCount: Int { lock.withLock { deletionStorage } }

    init(initial: String? = nil, order: ControllerOrderRecorder? = nil) {
        value = initial
        self.order = order
    }

    func apiKey() throws -> String {
        try lock.withLock {
            guard let value else { throw ProviderAPIKeyStoreError.missing }
            return value
        }
    }
    func save(_ apiKey: String) throws {
        lock.withLock {
            value = apiKey
            savedStorage.append(apiKey)
        }
    }
    func delete() throws {
        lock.withLock {
            value = nil
            deletionStorage += 1
        }
        order?.append("delete-key")
    }
}

private struct ControllerProvider: AdvisorCandidateProviding {
    let connectionError: AdvisorProviderError?
    init(connectionError: AdvisorProviderError? = nil) { self.connectionError = connectionError }
    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult {
        throw AdvisorProviderError.serviceUnavailable
    }
    func testConnection() async throws {
        if let connectionError { throw connectionError }
    }
}

private actor CountingControllerProvider: AdvisorCandidateProviding {
    private(set) var connectionCount = 0
    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult {
        throw AdvisorProviderError.serviceUnavailable
    }
    func testConnection() async throws { connectionCount += 1 }
}

private actor CountingControllerAdvisorService: AdvisorAnalysisServicing {
    private(set) var generateCount = 0
    private(set) var restoreCount = 0
    private(set) var shutdownCount = 0
    func generate() async throws -> AdvisorReport {
        generateCount += 1
        throw AdvisorAnalysisServiceError.cancelled
    }
    func restoreLatest() async throws -> AdvisorRestoreResult {
        restoreCount += 1
        return .none
    }
    func cancel() async {}
    func shutdown() async { shutdownCount += 1 }
    func clearLatest() async throws {}
}

private final class SequencedControllerCredentialStore: AdvisorCredentialManaging,
    @unchecked Sendable {
    private let condition = NSCondition()
    private var value: String?
    private var eventStorage: [String] = []
    private var shouldBlockSave: Bool
    private var shouldBlockRead: Bool
    private var saveReleased = false
    private var readReleased = false
    private let failSave: Bool
    private let failDelete: Bool
    private var shouldBlockDelete: Bool
    private var deleteReleased = false

    init(
        initial: String? = nil,
        blockFirstSave: Bool = false,
        blockFirstRead: Bool = false,
        blockFirstDelete: Bool = false,
        failSave: Bool = false,
        failDelete: Bool = false
    ) {
        value = initial
        shouldBlockSave = blockFirstSave
        shouldBlockRead = blockFirstRead
        shouldBlockDelete = blockFirstDelete
        self.failSave = failSave
        self.failDelete = failDelete
    }

    var events: [String] {
        condition.withLock { eventStorage }
    }
    var storedValue: String? {
        condition.withLock { value }
    }

    func apiKey() throws -> String {
        condition.lock()
        let captured = value
        eventStorage.append("read-start")
        condition.broadcast()
        if shouldBlockRead {
            shouldBlockRead = false
            while !readReleased { condition.wait() }
        }
        eventStorage.append("read-finish")
        condition.unlock()
        guard let captured else { throw ProviderAPIKeyStoreError.missing }
        return captured
    }

    func save(_ apiKey: String) throws {
        condition.lock()
        eventStorage.append("save-start")
        condition.broadcast()
        if shouldBlockSave {
            shouldBlockSave = false
            while !saveReleased { condition.wait() }
        }
        if failSave {
            eventStorage.append("save-failed")
            condition.unlock()
            throw ProviderAPIKeyStoreError.accessDenied
        }
        value = apiKey
        eventStorage.append("save-finish")
        condition.unlock()
    }

    func delete() throws {
        condition.lock()
        eventStorage.append("delete-start")
        condition.broadcast()
        if shouldBlockDelete {
            shouldBlockDelete = false
            while !deleteReleased { condition.wait() }
        }
        if failDelete {
            eventStorage.append("delete-failed")
            condition.unlock()
            throw ProviderAPIKeyStoreError.storageUnavailable
        }
        value = nil
        eventStorage.append("delete-finish")
        condition.unlock()
    }

    func waitUntilSaveStarted() async {
        while !events.contains("save-start") { await Task.yield() }
    }
    func waitUntilReadStarted() async {
        while !events.contains("read-start") { await Task.yield() }
    }
    func waitUntilDeleteStarted() async {
        while !events.contains("delete-start") { await Task.yield() }
    }
    func releaseSave() {
        condition.withLock {
            saveReleased = true
            condition.broadcast()
        }
    }
    func releaseRead() {
        condition.withLock {
            readReleased = true
            condition.broadcast()
        }
    }
    func releaseDelete() {
        condition.withLock {
            deleteReleased = true
            condition.broadcast()
        }
    }
}

private actor PublicationAdvisorService: AdvisorAnalysisServicing {
    private let restoreResult: Result<AdvisorRestoreResult, Error>
    private let generationResult: Result<AdvisorReport, Error>
    private let suspendRestore: Bool
    private let suspendGeneration: Bool
    private var restoreStarted = false
    private var restoreStartWaiters: [CheckedContinuation<Void, Never>] = []
    private var restoreReleased = false
    private var restoreReleaseWaiters: [CheckedContinuation<Void, Never>] = []
    private var generationStarted = false
    private var generationStartWaiters: [CheckedContinuation<Void, Never>] = []
    private var generationReleased = false
    private var generationReleaseWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var historyDeleteCount = 0

    init(
        restoreResult: Result<AdvisorRestoreResult, Error>,
        generationResult: Result<AdvisorReport, Error>,
        suspendRestore: Bool = false,
        suspendGeneration: Bool = false
    ) {
        self.restoreResult = restoreResult
        self.generationResult = generationResult
        self.suspendRestore = suspendRestore
        self.suspendGeneration = suspendGeneration
    }
    func generate() async throws -> AdvisorReport {
        generationStarted = true
        generationStartWaiters.forEach { $0.resume() }
        generationStartWaiters.removeAll()
        if suspendGeneration && !generationReleased {
            await withCheckedContinuation { generationReleaseWaiters.append($0) }
        }
        return try generationResult.get()
    }
    func restoreLatest() async throws -> AdvisorRestoreResult {
        restoreStarted = true
        restoreStartWaiters.forEach { $0.resume() }
        restoreStartWaiters.removeAll()
        if suspendRestore && !restoreReleased {
            await withCheckedContinuation { restoreReleaseWaiters.append($0) }
        }
        return try restoreResult.get()
    }
    func cancel() async {}
    func shutdown() async {}
    func clearLatest() async throws {}
    func deleteHistory(ids: [String]) async throws { historyDeleteCount += 1 }
    func waitUntilRestoreStarted() async {
        if restoreStarted { return }
        await withCheckedContinuation { restoreStartWaiters.append($0) }
    }
    func waitUntilGenerationStarted() async {
        if generationStarted { return }
        await withCheckedContinuation { generationStartWaiters.append($0) }
    }
    func releaseRestore() {
        restoreReleased = true
        restoreReleaseWaiters.forEach { $0.resume() }
        restoreReleaseWaiters.removeAll()
    }
    func releaseGeneration() {
        generationReleased = true
        generationReleaseWaiters.forEach { $0.resume() }
        generationReleaseWaiters.removeAll()
    }
}

private actor ControllerAdvisorService: AdvisorAnalysisServicing {
    private var generateResult: Result<AdvisorReport, Error>
    private var restoreResult: AdvisorRestoreResult
    private let blockGeneration: Bool
    private let order: ControllerOrderRecorder?
    private var generationStarted = false
    private var generationStartWaiters: [CheckedContinuation<Void, Never>] = []
    private var cancelCalled = false
    private var cancelWaiters: [CheckedContinuation<Void, Never>] = []
    private var cancellationFinished = false
    private var cancellationWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var shutdownReturned = false

    init(
        generate: Result<AdvisorReport, Error> = .failure(AdvisorAnalysisServiceError.cancelled),
        restore: AdvisorRestoreResult = .none,
        blockGeneration: Bool = false,
        order: ControllerOrderRecorder? = nil
    ) {
        generateResult = generate
        restoreResult = restore
        self.blockGeneration = blockGeneration
        self.order = order
    }

    func generate() async throws -> AdvisorReport {
        generationStarted = true
        order?.append("generate")
        generationStartWaiters.forEach { $0.resume() }
        generationStartWaiters.removeAll()
        if blockGeneration && !cancellationFinished {
            await withCheckedContinuation { cancellationWaiters.append($0) }
            throw AdvisorAnalysisServiceError.cancelled
        }
        return try generateResult.get()
    }
    func restoreLatest() async throws -> AdvisorRestoreResult { restoreResult }
    func setRestore(_ value: AdvisorRestoreResult) { restoreResult = value }
    func cancel() async {
        cancelCalled = true
        order?.append("cancel")
        cancelWaiters.forEach { $0.resume() }
        cancelWaiters.removeAll()
        if blockGeneration && !cancellationFinished {
            await withCheckedContinuation { cancellationWaiters.append($0) }
        }
    }
    func shutdown() async {
        await cancel()
        shutdownReturned = true
    }
    func clearLatest() async throws {}

    func waitUntilGenerationStarted() async {
        if generationStarted { return }
        await withCheckedContinuation { generationStartWaiters.append($0) }
    }
    func waitUntilCancelCalled() async {
        if cancelCalled { return }
        await withCheckedContinuation { cancelWaiters.append($0) }
    }
    func finishCancellation() async {
        cancellationFinished = true
        order?.append("cancel-finished")
        cancellationWaiters.forEach { $0.resume() }
        cancellationWaiters.removeAll()
    }
}

private actor BackupLeaseControllerAdvisorService: AdvisorAnalysisServicing {
    private let report: AdvisorReport
    private var generationStarted = false
    private var generationWaiters: [CheckedContinuation<Void, Never>] = []
    private var generationFinished = false
    private var finishWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var generateCount = 0

    init(report: AdvisorReport) { self.report = report }

    func generate() async throws -> AdvisorReport {
        generateCount += 1
        generationStarted = true
        generationWaiters.forEach { $0.resume() }
        generationWaiters.removeAll()
        if !generationFinished {
            await withCheckedContinuation { finishWaiters.append($0) }
        }
        return report
    }

    func restoreLatest() async throws -> AdvisorRestoreResult { .none }
    func cancel() async {}
    func shutdown() async {}
    func clearLatest() async throws {}

    func waitUntilGenerationStarted() async {
        if generationStarted { return }
        await withCheckedContinuation { generationWaiters.append($0) }
    }

    func finishGeneration() {
        generationFinished = true
        finishWaiters.forEach { $0.resume() }
        finishWaiters.removeAll()
    }
}

private actor ControllerAsyncGate {
    private var entered = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        entered = true
        entryWaiters.forEach { $0.resume() }
        entryWaiters.removeAll()
        if !released {
            await withCheckedContinuation { releaseWaiters.append($0) }
        }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func release() {
        released = true
        releaseWaiters.forEach { $0.resume() }
        releaseWaiters.removeAll()
    }
}
