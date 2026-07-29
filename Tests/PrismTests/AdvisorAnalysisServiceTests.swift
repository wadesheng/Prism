import Foundation
import Testing
@testable import Prism

@Suite("Advisor analysis service")
struct AdvisorAnalysisServiceTests {
    private let generatedAt = Date(timeIntervalSince1970: 1_900_000_000)

    @Test("Manual generation uses one exact news-free input and saves only the final report")
    @MainActor
    func successfulGeneration() async throws {
        let sourceLedger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider()
        let repository = AdvisorServiceRepository()
        let service = AdvisorAnalysisService(
            provider: provider,
            repository: repository,
            currentLedger: { sourceLedger },
            clock: AdvisorServiceClock(generatedAt),
            timeZone: .gmt
        )

        let report = try await service.generate()
        let inputs = await provider.inputs

        #expect(inputs.count == 1)
        #expect(inputs[0].officialNewsItemIDs.isEmpty)
        #expect(report.audit.generatedAt == generatedAt)
        #expect(report.audit.inputDigest == inputs[0].canonicalDigest)
        #expect(report.audit.providerID == "openai.responses")
        #expect(report.audit.requestModelID == "gpt-5.6-sol")
        #expect(report.audit.responseModelID == "gpt-5.6-sol")
        #expect(await repository.saveCount == 1)
        #expect(try await repository.load()?.metadata.inputDigest == inputs[0].canonicalDigest)
    }

    @Test("Manual generation snapshots locally resolved Account labels")
    @MainActor
    func accountLabelSnapshot() async throws {
        let sourceLedger = try accountEvidenceLedger()
        let provider = RecordingAdvisorProvider(candidateMode: .accountEvidence)
        let repository = AdvisorServiceRepository()
        let service = AdvisorAnalysisService(
            provider: provider,
            repository: repository,
            currentLedger: { sourceLedger },
            clock: AdvisorServiceClock(generatedAt),
            timeZone: .gmt
        )

        let report = try await service.generate()

        #expect(report.labelSnapshot.availability == .available)
        #expect(report.labelSnapshot.entries.map(\.accountName) == ["本地账户名称"])
        #expect(report.labelSnapshot.entries.map(\.institutionName) == ["本地机构名称"])
        #expect(report.support.first?.text.contains("本地账户名称") == true)
        #expect(report.support.first?.text.contains("本地机构名称") == true)
        #expect(try await service.restoreLatest() == .current(report))
    }

    @Test("Manual preview and generation reuse eligible news while loader failure stays finance-only")
    @MainActor
    func jointNewsAndFinanceFallback() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let fact = try AdvisorTestSupport.newsFact()
        let evidence = try AdvisorReportNewsEvidenceSnapshot(
            cloudFact: fact,
            sourceName: "Example Authority",
            originalURL: URL(string: "https://example.gov/releases/1")!,
            attributionText: "Source: Example Authority",
            licenseID: "EXAMPLE-OFFICIAL"
        )
        let coverage = AdvisorNewsCoverage(
            status: .included,
            briefItemCount: 1,
            selectedCount: 1,
            permissionExcludedCount: 0,
            byteBudgetExcludedCount: 0,
            failedSourceCount: 0
        )
        let loader = AdvisorServiceNewsLoader(result: .success(AdvisorNewsSelection(
            cloudFacts: [fact],
            localEvidence: [evidence],
            coverage: coverage
        )))
        let provider = RecordingAdvisorProvider(candidateMode: .newsCitation)
        let repository = AdvisorServiceRepository()
        let service = makeService(
            ledger: { ledger },
            provider: provider,
            repository: repository,
            newsEvidenceLoader: loader
        )

        #expect(try await service.preview() == AdvisorAnalysisPreview(
            newsItemCount: 1,
            newsCoverage: coverage
        ))
        let report = try await service.generate()
        let inputs = await provider.inputs
        #expect(inputs.count == 1)
        #expect(inputs[0].officialNewsFacts == [fact])
        #expect(report.newsEvidence == [evidence])
        #expect(report.newsCoverage == coverage)
        #expect(await repository.saveCount == 1)
        #expect(try await service.restoreLatest() == .current(report))
        #expect(await loader.loadCount == 2)

        let uncitedRepository = AdvisorServiceRepository()
        let uncitedService = makeService(
            ledger: { ledger },
            provider: RecordingAdvisorProvider(),
            repository: uncitedRepository,
            newsEvidenceLoader: loader
        )
        let uncitedReport = try await uncitedService.generate()
        #expect(uncitedReport.catalog.officialNewsItemIDs == [fact.newsItemID])
        #expect(uncitedReport.newsEvidence == [evidence])
        #expect(try await uncitedService.restoreLatest() == .current(uncitedReport))

        let failing = AdvisorServiceNewsLoader(result: .failure(.unavailable))
        let financeProvider = RecordingAdvisorProvider()
        let financeRepository = AdvisorServiceRepository()
        let financeService = makeService(
            ledger: { ledger },
            provider: financeProvider,
            repository: financeRepository,
            newsEvidenceLoader: failing
        )
        let financeReport = try await financeService.generate()
        #expect(await financeProvider.inputs.first?.officialNewsFacts.isEmpty == true)
        #expect(financeReport.newsEvidence.isEmpty)
        #expect(financeReport.newsCoverage.status == .unavailable)
        #expect(financeReport.catalog.maximumAllowedConfidence <= 0.5)
        #expect(try await financeService.restoreLatest() == .current(financeReport))
        #expect(await financeRepository.saveCount == 1)
    }

    @Test("Concurrent requests share one retained task and one provider call")
    @MainActor
    func singleFlight() async throws {
        let sourceLedger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider(suspended: true)
        let repository = AdvisorServiceRepository()
        let service = makeService(ledger: { sourceLedger }, provider: provider, repository: repository)
        let first = Task { try await service.generate() }
        await provider.waitUntilCalled()

        let second = Task { try await service.generate() }
        await Task.yield()
        #expect(await provider.callCount == 1)
        await provider.resume()
        #expect(try await first.value == second.value)
    }

    @Test("Cancelling one waiter does not cancel the shared generation task")
    @MainActor
    func waiterCancellationDoesNotCancelSharedTask() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider(suspended: true)
        let repository = AdvisorServiceRepository()
        let service = makeService(ledger: { ledger }, provider: provider, repository: repository)
        let first = Task { try await service.generate() }
        await provider.waitUntilCalled()
        let second = Task { try await service.generate() }
        second.cancel()
        await #expect(throws: AdvisorAnalysisServiceError.cancelled) {
            try await second.value
        }
        #expect(await repository.saveCount == 0)

        await provider.resume()
        let firstReport = try await first.value
        #expect(firstReport.audit.providerID == "openai.responses")
        #expect(await provider.callCount == 1)
        #expect(await repository.saveCount == 1)
    }

    @Test("Completion observer clears active generation after the sole waiter cancels")
    @MainActor
    func soleCancelledWaiterDoesNotPinCompletedGeneration() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider(suspended: true)
        let repository = AdvisorServiceRepository()
        let service = makeService(ledger: { ledger }, provider: provider, repository: repository)
        let first = Task { try await service.generate() }
        await provider.waitUntilCallCount(1)
        first.cancel()
        await #expect(throws: AdvisorAnalysisServiceError.cancelled) { try await first.value }
        await provider.resume()
        while await repository.saveCount < 1 { await Task.yield() }
        while await service.hasActiveGenerationForTesting() { await Task.yield() }

        let second = Task { try await service.generate() }
        await provider.waitUntilCallCount(2)
        await provider.resume()
        _ = try await second.value
        #expect(await provider.callCount == 2)
        #expect(await repository.saveCount == 2)
    }

    @Test("Completion observer clears active generation after all waiters cancel")
    @MainActor
    func allCancelledWaitersDoNotPinCompletedGeneration() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider(suspended: true)
        let repository = AdvisorServiceRepository()
        let service = makeService(ledger: { ledger }, provider: provider, repository: repository)
        let first = Task { try await service.generate() }
        await provider.waitUntilCallCount(1)
        let second = Task { try await service.generate() }
        first.cancel(); second.cancel()
        await #expect(throws: AdvisorAnalysisServiceError.cancelled) { try await first.value }
        await #expect(throws: AdvisorAnalysisServiceError.cancelled) { try await second.value }
        await provider.resume()
        while await repository.saveCount < 1 { await Task.yield() }
        while await service.hasActiveGenerationForTesting() { await Task.yield() }

        let next = Task { try await service.generate() }
        await provider.waitUntilCallCount(2)
        await provider.resume()
        _ = try await next.value
        #expect(await provider.callCount == 2)
    }

    @Test("Cancellation waits for an uncooperative provider and prevents a late save")
    @MainActor
    func cancelAwaitPreventsLateWrite() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider(suspended: true, ignoresCancellation: true)
        let repository = AdvisorServiceRepository()
        let service = makeService(ledger: { ledger }, provider: provider, repository: repository)
        let generation = Task { try await service.generate() }
        await provider.waitUntilCalled()
        let cancellation = Task { await service.cancel() }
        await Task.yield()
        #expect(!cancellation.isCancelled)

        await provider.resume()
        await cancellation.value
        await #expect(throws: AdvisorAnalysisServiceError.cancelled) { try await generation.value }
        #expect(await repository.saveCount == 0)
    }

    @Test("Ledger revision changes after provider response reject stale output without replacing existing report")
    @MainActor
    func revisionRace() async throws {
        let initial = try PreviewData.sampleSnapshot()
        let box = AdvisorLedgerBox(initial)
        let provider = RecordingAdvisorProvider(suspended: true)
        let (_, previous) = try latestAdvisorFixture()
        let repository = AdvisorServiceRepository(initial: try StoredLatestAdvisorReport(report: previous))
        let service = makeService(ledger: { box.value }, provider: provider, repository: repository)
        let generation = Task { try await service.generate() }
        await provider.waitUntilCalled()
        box.value = try copyLedger(initial, revision: initial.revision + 1)
        await provider.resume()

        await #expect(throws: AdvisorAnalysisServiceError.staleInput) { try await generation.value }
        #expect(await repository.saveCount == 0)
        #expect(try await repository.load()?.metadata.reportDigest == StoredLatestAdvisorReport(report: previous).metadata.reportDigest)
    }

    @Test("Ledger changes during persistence clear the just-saved report and return stale")
    @MainActor
    func persistenceRace() async throws {
        let initial = try PreviewData.sampleSnapshot()
        let box = AdvisorLedgerBox(initial)
        let (_, previousReport) = try latestAdvisorFixture()
        let previous = try StoredLatestAdvisorReport(report: previousReport)
        let repository = AdvisorServiceRepository(
            initial: previous,
            suspendSaveAfterWrite: true
        )
        let service = makeService(
            ledger: { box.value },
            provider: RecordingAdvisorProvider(),
            repository: repository
        )
        let generation = Task { try await service.generate() }
        await repository.waitUntilSaveStarted()
        box.value = try copyLedger(initial, revision: initial.revision + 1)
        await repository.resumeSave()

        await #expect(throws: AdvisorAnalysisServiceError.staleInput) {
            try await generation.value
        }
        #expect(try await repository.load()?.metadata.reportDigest == previous.metadata.reportDigest)
    }

    @Test("Cancellation during an uncooperative save clears the late write before cancel returns")
    @MainActor
    func cancellationDuringSave() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let repository = AdvisorServiceRepository(suspendSaveAfterWrite: true)
        let service = makeService(
            ledger: { ledger },
            provider: RecordingAdvisorProvider(),
            repository: repository
        )
        let generation = Task { try await service.generate() }
        await repository.waitUntilSaveStarted()
        let cancellation = Task { await service.cancel() }
        await repository.waitUntilSaveCancelled()
        await repository.resumeSave()

        await cancellation.value
        await #expect(throws: AdvisorAnalysisServiceError.cancelled) {
            try await generation.value
        }
        #expect(try await repository.load() == nil)
    }

    @Test("A concurrent CAS winner is never overwritten by stale rollback")
    @MainActor
    func concurrentWinnerSurvivesRollback() async throws {
        let initial = try PreviewData.sampleSnapshot()
        let box = AdvisorLedgerBox(initial)
        let (_, previousReport) = try latestAdvisorFixture()
        let previous = try StoredLatestAdvisorReport(report: previousReport)
        let (_, concurrentReport) = try latestAdvisorFixture(
            generatedAt: Date(timeIntervalSince1970: 1_700_000_100)
        )
        let concurrent = try StoredLatestAdvisorReport(report: concurrentReport)
        let repository = AdvisorServiceRepository(
            initial: previous,
            suspendSaveAfterWrite: true
        )
        let service = makeService(
            ledger: { box.value },
            provider: RecordingAdvisorProvider(),
            repository: repository
        )
        let generation = Task { try await service.generate() }
        await repository.waitUntilSaveStarted()
        box.value = try copyLedger(initial, revision: initial.revision + 1)
        await repository.installConcurrentWinner(concurrent)
        await repository.resumeSave()

        await #expect(throws: AdvisorAnalysisServiceError.staleInput) {
            try await generation.value
        }
        #expect(try await repository.load()?.metadata.reportDigest == concurrent.metadata.reportDigest)
    }

    @Test("Cancellation while returning from the MainActor ledger hop is observed before provider or save")
    @MainActor
    func cancellationAfterLedgerHop() async throws {
        let reader = AdvisorSuspendingLedgerReader(try PreviewData.sampleSnapshot())
        let provider = RecordingAdvisorProvider()
        let repository = AdvisorServiceRepository()
        let service = AdvisorAnalysisService(
            provider: provider,
            repository: repository,
            currentLedger: { await reader.read() },
            clock: AdvisorServiceClock(generatedAt),
            timeZone: .gmt
        )
        let generation = Task { try await service.generate() }
        await reader.waitUntilEntered()
        let cancellation = Task { await service.cancel() }
        await reader.waitUntilCancelled()
        reader.release()

        await cancellation.value
        await #expect(throws: AdvisorAnalysisServiceError.cancelled) {
            try await generation.value
        }
        #expect(await provider.callCount == 0)
        #expect(await repository.saveCount == 0)
    }

    @Test("Rollback failures retain the stale or cancellation reason without reporting success")
    @MainActor
    func rollbackFailureClassification() async throws {
        for (storageError, expected) in [
            (
                EncryptedLatestAdvisorReportRepositoryError.lockTimeout,
                AdvisorAnalysisServiceError.rollbackFailed(
                    reason: .staleInput,
                    storageError: .lockTimeout
                )
            ),
            (
                .uncertainState,
                .rollbackUncertain(reason: .staleInput)
            )
        ] {
            let initial = try PreviewData.sampleSnapshot()
            let box = AdvisorLedgerBox(initial)
            let repository = AdvisorServiceRepository(suspendSaveAfterWrite: true)
            let service = makeService(
                ledger: { box.value },
                provider: RecordingAdvisorProvider(),
                repository: repository
            )
            let generation = Task { try await service.generate() }
            await repository.waitUntilSaveStarted()
            box.value = try copyLedger(initial, revision: initial.revision + 1)
            await repository.installRollbackFailure(storageError)
            await repository.resumeSave()

            await #expect(throws: expected) { try await generation.value }
        }
    }

    @Test("Invalid candidate and save conflict never erase the previous report")
    @MainActor
    func failureRetention() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let (_, previous) = try latestAdvisorFixture()
        let old = try StoredLatestAdvisorReport(report: previous)

        let invalidRepository = AdvisorServiceRepository(initial: old)
        let invalid = RecordingAdvisorProvider(candidateMode: .unknownReference)
        let invalidService = makeService(ledger: { ledger }, provider: invalid, repository: invalidRepository)
        await #expect(throws: AdvisorAnalysisServiceError.invalidCandidate) {
            try await invalidService.generate()
        }
        #expect(try await invalidRepository.load()?.metadata.reportDigest == old.metadata.reportDigest)

        let conflictingRepository = AdvisorServiceRepository(initial: old, saveError: .conflict)
        let conflictService = makeService(ledger: { ledger }, provider: RecordingAdvisorProvider(), repository: conflictingRepository)
        await #expect(throws: AdvisorAnalysisServiceError.storageConflict) {
            try await conflictService.generate()
        }
        #expect(try await conflictingRepository.load()?.metadata.reportDigest == old.metadata.reportDigest)
    }

    @Test("Conclusion-only cloud output is rejected as an unusable report")
    @MainActor
    func conclusionOnlyCandidateIsRejected() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let repository = AdvisorServiceRepository()
        let service = makeService(
            ledger: { ledger },
            provider: RecordingAdvisorProvider(candidateMode: .conclusionOnly),
            repository: repository
        )

        await #expect(throws: AdvisorAnalysisServiceError.invalidCandidate) {
            try await service.generate()
        }
        #expect(await repository.saveCount == 0)
    }

    @Test("Provider model and prompt identity must match the fixed reviewed contract")
    @MainActor
    func providerIdentity() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        for provider in [
            RecordingAdvisorProvider(requestModelID: "other", responseModelID: "other"),
            RecordingAdvisorProvider(promptVersion: 1)
        ] {
            let repository = AdvisorServiceRepository()
            let service = makeService(
                ledger: { ledger }, provider: provider, repository: repository
            )
            await #expect(throws: AdvisorAnalysisServiceError.invalidProviderIdentity) {
                try await service.generate()
            }
            #expect(await repository.saveCount == 0)
        }
    }

    @Test("Repository save or clear during provider work invalidates the read anchor")
    @MainActor
    func repositoryRaceBeforeSave() async throws {
        for preserveWinner in [true, false] {
            let ledger = try PreviewData.sampleSnapshot()
            let (_, previousReport) = try latestAdvisorFixture()
            let previous = try StoredLatestAdvisorReport(report: previousReport)
            let (_, winnerReport) = try latestAdvisorFixture(
                generatedAt: Date(timeIntervalSince1970: 1_700_000_100)
            )
            let winner = try StoredLatestAdvisorReport(report: winnerReport)
            let provider = RecordingAdvisorProvider(suspended: true)
            let repository = AdvisorServiceRepository(initial: previous)
            let service = makeService(
                ledger: { ledger }, provider: provider, repository: repository
            )
            let generation = Task { try await service.generate() }
            await provider.waitUntilCalled()
            if preserveWinner {
                await repository.installConcurrentWinner(winner)
            } else {
                try await repository.clear()
            }
            await provider.resume()

            await #expect(throws: AdvisorAnalysisServiceError.storageConflict) {
                try await generation.value
            }
            let stored = try await repository.load()
            #expect(stored?.metadata.reportDigest == (preserveWinner ? winner.metadata.reportDigest : nil))
        }
    }

    @Test("Restore regenerates the exact original input and classifies missing and stale records")
    @MainActor
    func restore() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider()
        let repository = AdvisorServiceRepository()
        let service = makeService(ledger: { ledger }, provider: provider, repository: repository)
        #expect(try await service.restoreLatest() == .none)

        let report = try await service.generate()
        #expect(try await service.restoreLatest() == .current(report))

        let changed = try copyLedger(ledger, revision: ledger.revision + 1)
        let staleService = makeService(ledger: { changed }, provider: provider, repository: repository)
        let result = try await staleService.restoreLatest()
        #expect(result == .stale((try #require(await repository.load())).metadata))
        #expect(await provider.callCount == 1)
    }

    @Test("Restore exposes stable corrupt locked and replay errors")
    @MainActor
    func restoreErrors() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        for (error, expected) in [
            (AdvisorServiceRepository.Failure.corrupt, AdvisorAnalysisServiceError.corruptStorage),
            (.locked, .storageLocked),
            (.replay, .replayDetected)
        ] {
            let repository = AdvisorServiceRepository(loadError: error)
            let service = makeService(ledger: { ledger }, provider: RecordingAdvisorProvider(), repository: repository)
            await #expect(throws: expected) { try await service.restoreLatest() }
        }
    }

    @Test("Clear latest is explicit and does not start or cancel provider work")
    @MainActor
    func clearLatest() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider()
        let (_, report) = try latestAdvisorFixture()
        let repository = AdvisorServiceRepository(initial: try StoredLatestAdvisorReport(report: report))
        let service = makeService(ledger: { ledger }, provider: provider, repository: repository)

        try await service.clearLatest()

        #expect(try await repository.load() == nil)
        #expect(await provider.callCount == 0)
    }

    @Test("Shutdown is terminal and later calls cannot reach provider or repository")
    @MainActor
    func shutdownIsTerminal() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider()
        let repository = AdvisorServiceRepository()
        let service = makeService(
            ledger: { ledger },
            provider: provider,
            repository: repository
        )

        await service.shutdown()
        await #expect(throws: AdvisorAnalysisServiceError.cancelled) {
            try await service.generate()
        }
        await #expect(throws: AdvisorAnalysisServiceError.cancelled) {
            try await service.restoreLatest()
        }
        await #expect(throws: AdvisorAnalysisServiceError.cancelled) {
            try await service.clearLatest()
        }
        #expect(await provider.callCount == 0)
        #expect(await repository.loadCount == 0)
        #expect(await repository.saveCount == 0)
    }

    @Test("History generation appends local records and exposes list and detail")
    @MainActor
    func historyGeneration() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider()
        let history = AdvisorServiceHistoryRepository()
        let ids = AdvisorHistoryIDSequence([
            UUID(uuidString: "d1000000-0000-0000-0000-000000000001")!,
            UUID(uuidString: "d1000000-0000-0000-0000-000000000002")!,
        ])
        let service = AdvisorAnalysisService(
            provider: provider,
            historyRepository: history,
            currentLedger: { ledger },
            clock: AdvisorServiceClock(generatedAt),
            timeZone: .gmt,
            historyIDGenerator: { ids.next() }
        )

        _ = try await service.generate()
        _ = try await service.generate(origin: .automatic)
        let page = try await service.historyPage(offset: 0, limit: 50)

        #expect(page.totalCount == 2)
        #expect(page.reports.map(\.id) == [
            "advisor-history:d1000000-0000-0000-0000-000000000002",
            "advisor-history:d1000000-0000-0000-0000-000000000001",
        ])
        #expect(page.reports[0].semanticInputDigest == page.reports[1].semanticInputDigest)
        #expect(page.reports[0].semanticInputChanged == false)
        #expect(page.reports[1].semanticInputChanged == nil)
        #expect(page.reports.map(\.origin) == [.automatic, .manual])
        #expect(try await service.historyRecord(id: page.reports[0].id)?.id == page.reports[0].id)
        #expect(await provider.callCount == 2)
    }

    @Test("Full history rejects before the provider request")
    @MainActor
    func historyCapacityPreflight() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider()
        let history = AdvisorServiceHistoryRepository(isFull: true)
        let service = AdvisorAnalysisService(
            provider: provider,
            historyRepository: history,
            currentLedger: { ledger },
            clock: AdvisorServiceClock(generatedAt),
            timeZone: .gmt
        )

        await #expect(throws: AdvisorAnalysisServiceError.historyCapacityReached(maximumReports: 5_000)) {
            try await service.generate()
        }
        #expect(await provider.callCount == 0)
        #expect(await history.appendCount == 0)
    }

    @Test("History search and deletion touch only saved reports")
    @MainActor
    func historySearchAndDeletion() async throws {
        let ledger = try PreviewData.sampleSnapshot()
        let provider = RecordingAdvisorProvider()
        let history = AdvisorServiceHistoryRepository()
        let ids = AdvisorHistoryIDSequence([
            UUID(uuidString: "d1000000-0000-0000-0000-000000000011")!,
            UUID(uuidString: "d1000000-0000-0000-0000-000000000012")!,
        ])
        let service = AdvisorAnalysisService(
            provider: provider,
            historyRepository: history,
            currentLedger: { ledger },
            clock: AdvisorServiceClock(generatedAt),
            timeZone: .gmt,
            historyIDGenerator: { ids.next() }
        )
        _ = try await service.generate()
        _ = try await service.generate()
        let query = try AdvisorReportHistoryQuery(
            text: "当前净资产为非负"
        )

        let before = try await service.historyPage(query: query, offset: 0, limit: 50)
        #expect(before.totalCount == 2)
        let deleted = try #require(
            before.reports.first
        )
        let retained = try #require(
            before.reports.dropFirst().first
        )
        let collector = AdvisorHistoryExportCollector()
        try await service.enumerateHistoryExportRecords { collector.append($0) }
        try await service.deleteHistory(
            ids: [deleted.id]
        )
        let after = try await service.historyPage(query: query, offset: 0, limit: 50)

        #expect(collector.records.map(\.id) == before.reports.map(\.id))
        #expect(after.totalCount == 1)
        #expect(
            try #require(after.reports.first)
                .id == retained.id
        )
        #expect(await provider.callCount == 2)
    }

    @MainActor
    private func makeService(
        ledger: @escaping @MainActor @Sendable () -> LedgerSnapshot?,
        provider: RecordingAdvisorProvider,
        repository: AdvisorServiceRepository,
        newsEvidenceLoader: any AdvisorNewsEvidenceLoading = FinanceOnlyAdvisorNewsEvidenceLoader()
    ) -> AdvisorAnalysisService {
        AdvisorAnalysisService(
            provider: provider,
            repository: repository,
            currentLedger: ledger,
            newsEvidenceLoader: newsEvidenceLoader,
            clock: AdvisorServiceClock(generatedAt),
            timeZone: .gmt
        )
    }

    private func copyLedger(_ source: LedgerSnapshot, revision: Int) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: source.portfolio,
            exchangeRateBook: source.exchangeRateBook,
            reportingCurrency: source.reportingCurrency,
            analysisInputState: source.analysisInputState,
            importHistory: source.importHistory,
            reportHistory: source.reportHistory,
            actionPlanHistory: source.actionPlanHistory,
            revision: revision,
            updatedAt: source.updatedAt
        )
    }

    private func accountEvidenceLedger() throws -> LedgerSnapshot {
        let asOf = Date(timeIntervalSince1970: 1_768_348_800)
        let institution = try Institution(name: "本地机构名称")
        let account = try Account(
            name: "本地账户名称",
            institutionID: institution.id,
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let asset = try Asset(
            name: "绝不发送的资产名称",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: account.id
        )
        let valuation = try Valuation(
            assetID: asset.id,
            value: Money(100, currency: .cny),
            asOf: asOf,
            source: "manual",
            method: .manual
        )
        return try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: [valuation]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: asOf),
            reportingCurrency: .cny,
            institutions: [institution],
            accounts: [account],
            revision: 13,
            updatedAt: asOf
        )
    }
}

private final class AdvisorHistoryIDSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UUID]
    init(_ values: [UUID]) { self.values = values }
    func next() -> UUID { lock.withLock { values.removeFirst() } }
}

private actor AdvisorServiceHistoryRepository: AdvisorReportHistoryRepository {
    private var records: [AdvisorReportHistoryRecord] = []
    private let isFull: Bool
    private(set) var appendCount = 0

    init(isFull: Bool = false) { self.isFull = isFull }

    func append(_ record: AdvisorReportHistoryRecord) async throws {
        try await ensureCapacity()
        guard !records.contains(where: { $0.id == record.id }) else {
            throw AdvisorReportHistoryRepositoryError.duplicateRecord
        }
        records.append(record)
        appendCount += 1
    }

    func page(offset: Int, limit: Int) async throws -> AdvisorReportHistoryPage {
        let newest = Array(records.reversed())
        let page = Array(newest.dropFirst(offset).prefix(limit))
        let consumed = offset + page.count
        return AdvisorReportHistoryPage(
            reports: page.map(\.summary),
            nextOffset: consumed < newest.count ? consumed : nil,
            totalCount: newest.count
        )
    }

    func page(
        query: AdvisorReportHistoryQuery,
        offset: Int,
        limit: Int
    ) async throws -> AdvisorReportHistoryPage {
        let newest = records.reversed().filter {
            query.matches($0.summary)
                && (query.text.isEmpty || WorkspaceSearch.matches(
                    query: query.text,
                    fields: $0.localRenderedSearchFields
                ))
        }
        let page = Array(newest.dropFirst(offset).prefix(limit))
        let consumed = offset + page.count
        return AdvisorReportHistoryPage(
            reports: page.map(\.summary),
            nextOffset: consumed < newest.count ? consumed : nil,
            totalCount: newest.count
        )
    }

    func load(id: String) async throws -> AdvisorReportHistoryRecord? {
        records.first { $0.id == id }
    }

    func latest() async throws -> AdvisorReportHistoryRecord? { records.last }
    func count() async throws -> Int { records.count }
    func ensureCapacity() async throws {
        if isFull { throw AdvisorReportHistoryRepositoryError.capacityReached(maximumReports: 5_000) }
    }
    func remove(id: String) async throws {
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            throw AdvisorReportHistoryRepositoryError.notFound
        }
        records.remove(at: index)
    }

    func remove(ids: [String]) async throws {
        guard !ids.isEmpty, Set(ids).count == ids.count,
              ids.allSatisfy({ id in records.contains { $0.id == id } }) else {
            throw AdvisorReportHistoryRepositoryError.notFound
        }
        records.removeAll { ids.contains($0.id) }
    }
}

private struct AdvisorServiceClock: AppClock {
    let date: Date
    init(_ date: Date) { self.date = date }
    func now() -> Date { date }
}

@MainActor
private final class AdvisorLedgerBox {
    var value: LedgerSnapshot
    init(_ value: LedgerSnapshot) { self.value = value }
}

@MainActor
private final class AdvisorSuspendingLedgerReader {
    private let ledger: LedgerSnapshot
    private var entered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var cancelled = false
    private var cancelledContinuation: CheckedContinuation<Void, Never>?

    init(_ ledger: LedgerSnapshot) { self.ledger = ledger }

    func read() async -> LedgerSnapshot? {
        entered = true
        enteredContinuation?.resume()
        enteredContinuation = nil
        await withTaskCancellationHandler {
            await withCheckedContinuation { releaseContinuation = $0 }
        } onCancel: {
            Task { @MainActor [weak self] in self?.recordCancellation() }
        }
        return ledger
    }

    func waitUntilEntered() async {
        guard !entered else { return }
        await withCheckedContinuation { enteredContinuation = $0 }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }


    func waitUntilCancelled() async {
        guard !cancelled else { return }
        await withCheckedContinuation { cancelledContinuation = $0 }
    }

    private func recordCancellation() {
        cancelled = true
        cancelledContinuation?.resume()
        cancelledContinuation = nil
    }
}

private actor RecordingAdvisorProvider: AdvisorCandidateProviding {
    enum CandidateMode {
        case valid, conclusionOnly, unknownReference, accountEvidence, newsCitation
    }
    private(set) var inputs: [AdvisorAnalysisInput] = []
    private var continuation: CheckedContinuation<Void, Never>?
    private let suspended: Bool
    private let ignoresCancellation: Bool
    private let candidateMode: CandidateMode
    private let requestModelID: String
    private let responseModelID: String
    private let promptVersion: Int

    init(
        suspended: Bool = false,
        ignoresCancellation: Bool = false,
        candidateMode: CandidateMode = .valid,
        requestModelID: String = OpenAIAdvisorConfiguration.requestModelID,
        responseModelID: String = OpenAIAdvisorConfiguration.requestModelID,
        promptVersion: Int = OpenAIAdvisorRequestFactory.promptVersion
    ) {
        self.suspended = suspended
        self.ignoresCancellation = ignoresCancellation
        self.candidateMode = candidateMode
        self.requestModelID = requestModelID
        self.responseModelID = responseModelID
        self.promptVersion = promptVersion
    }

    var callCount: Int { inputs.count }

    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult {
        inputs.append(input)
        if suspended {
            if ignoresCancellation {
                await withCheckedContinuation { continuation = $0 }
            } else {
                await withTaskCancellationHandler {
                    await withCheckedContinuation { continuation = $0 }
                } onCancel: {
                    Task { await self.resume() }
                }
            }
        }
        if candidateMode == .valid
            || candidateMode == .newsCitation
            || candidateMode == .accountEvidence {
            return AdvisorCandidateResult(
                candidate: try DeepSeekAdvisorRequestFactory()
                    .locallyValidatedFallback(
                        for: input
                    ),
                requestModelID: requestModelID,
                responseModelID: responseModelID,
                promptVersion: promptVersion
            )
        }
        let metricID: String
        switch candidateMode {
        case .valid, .conclusionOnly:
            metricID = "balance.netWorth"
        case .unknownReference:
            metricID = "private.asset.name"
        case .accountEvidence:
            metricID = input.metrics.first {
                $0.id.hasPrefix("account.maximum.evidence:")
            }?.id ?? "missing.account.evidence"
        case .newsCitation:
            metricID = "balance.netWorth"
        }
        let support: [[String: Any]]
        switch candidateMode {
        case .accountEvidence:
            support = [["templateID": "accountFact", "metricIDs": [metricID], "allocationIDs": [], "goalIDs": []]]
        case .newsCitation:
            support = [[
                "templateID": "newsSourceFact",
                "metricIDs": [],
                "allocationIDs": [],
                "goalIDs": [],
                "officialNewsItemIDs": input.officialNewsItemIDs,
            ]]
        default:
            support = []
        }
        let advantages: [[String: Any]] = candidateMode == .valid ? [[
            "templateID": "portfolioAdvantage",
            "metricIDs": ["balance.netWorth"],
            "allocationIDs": [],
            "goalIDs": [],
        ]] : []
        let requiresCompleteCandidate = candidateMode == .accountEvidence
        let counterevidence: [[String: Any]] = []
        let plans: [[String: Any]] = requiresCompleteCandidate
            ? (input.proposal?.tasks ?? []).map { task in
                [
                    "templateID": "categoryPlanExplanation",
                    "proposalTaskID": task.id,
                    "metricIDs": [],
                    "allocationIDs": [
                        "allocation:\(task.category.rawValue)",
                    ],
                    "goalIDs": [],
                ] as [String: Any]
            } : []
        let risks: [[String: Any]] = candidateMode == .newsCitation
            ? [[
                "templateID": "newsScenarioInference",
                "metricIDs": ["balance.netWorth"],
                "allocationIDs": [],
                "goalIDs": [],
                "officialNewsItemIDs": input.officialNewsItemIDs,
            ]] : []
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": ["templateID": "overallBalance", "metricIDs": [candidateMode == .accountEvidence ? "balance.netWorth" : metricID], "allocationIDs": [], "goalIDs": [], "officialNewsItemIDs": []],
            "support": support,
            "counterevidence": counterevidence,
            "advantages": advantages,
            "risks": risks,
            "dataGaps": [],
            "scenarios": [],
            "plans": plans,
            "triggers": requiresCompleteCandidate ? [[
                "templateID": "reviewTrigger",
                "metricIDs": ["balance.netWorth"],
                "allocationIDs": [],
                "goalIDs": [],
            ]] : [],
            "reviewConditions": requiresCompleteCandidate ? [[
                "templateID": "reviewCondition",
                "metricIDs": ["balance.netWorth"],
                "allocationIDs": [],
                "goalIDs": [],
            ]] : [],
            "confidence": 0.1
        ]
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        return AdvisorCandidateResult(
            candidate: candidate,
            requestModelID: requestModelID,
            responseModelID: responseModelID,
            promptVersion: promptVersion
        )
    }

    func testConnection() async throws {}

    func waitUntilCalled() async {
        while inputs.isEmpty { await Task.yield() }
    }

    func waitUntilCallCount(_ count: Int) async {
        while inputs.count < count { await Task.yield() }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

private actor AdvisorServiceNewsLoader: AdvisorNewsEvidenceLoading {
    enum Failure: Error { case unavailable }
    let result: Result<AdvisorNewsSelection, Failure>
    private(set) var loadCount = 0

    init(result: Result<AdvisorNewsSelection, Failure>) {
        self.result = result
    }

    func selection(
        for ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone
    ) async throws -> AdvisorNewsSelection {
        _ = ledger
        _ = generatedAt
        _ = timeZone
        loadCount += 1
        return try result.get()
    }
}

private actor AdvisorServiceRepository: LatestAdvisorReportRepository {
    enum Failure: Error { case conflict, corrupt, locked, replay }
    private var stored: StoredLatestAdvisorReport?
    private let saveError: Failure?
    private let loadError: Failure?
    private let suspendSaveAfterWrite: Bool
    private var saveContinuation: CheckedContinuation<Void, Never>?
    private var saveStarted = false
    private var saveCancelled = false
    private var hasSuspendedSave = false
    private var rollbackFailure: EncryptedLatestAdvisorReportRepositoryError?
    private var receiptGeneration = 0
    private var currentCiphertextDigest: Data?
    private(set) var saveCount = 0
    private(set) var loadCount = 0

    init(
        initial: StoredLatestAdvisorReport? = nil,
        saveError: Failure? = nil,
        loadError: Failure? = nil,
        suspendSaveAfterWrite: Bool = false
    ) {
        stored = initial
        self.saveError = saveError
        self.loadError = loadError
        self.suspendSaveAfterWrite = suspendSaveAfterWrite
    }

    func load() async throws -> StoredLatestAdvisorReport? {
        loadCount += 1
        if let loadError { throw mapped(loadError) }
        return stored
    }

    func snapshot() async throws -> AdvisorReportRepositorySnapshot {
        if let loadError { throw mapped(loadError) }
        return AdvisorReportRepositorySnapshot(report: stored, anchor: makeAnchor())
    }

    func save(_ report: AdvisorReport) async throws -> AdvisorReportWriteReceipt {
        if let saveError { throw mapped(saveError) }
        return try await save(StoredLatestAdvisorReport(report: report))
    }

    func save(_ replacement: StoredLatestAdvisorReport) async throws -> AdvisorReportWriteReceipt {
        let read = try await snapshot()
        return try await save(replacement, expected: read.anchor)
    }

    func save(
        _ replacement: StoredLatestAdvisorReport,
        expected anchor: AdvisorReportReadAnchor
    ) async throws -> AdvisorReportWriteReceipt {
        if let rollbackFailure {
            self.rollbackFailure = nil
            throw rollbackFailure
        }
        if let saveError { throw mapped(saveError) }
        guard anchor == makeAnchor() else {
            throw EncryptedLatestAdvisorReportRepositoryError.conflict
        }
        let beforeGeneration = receiptGeneration
        let beforeDigest = currentCiphertextDigest
        let previousDigest = stored?.metadata.reportDigest
        stored = replacement
        saveCount += 1
        receiptGeneration += 1
        currentCiphertextDigest = Data(replacement.metadata.reportDigest.utf8)
        let receipt = AdvisorReportWriteReceipt(
            storageIdentity: "fake",
            beforeGeneration: beforeGeneration,
            beforeCiphertextDigest: beforeDigest,
            previousEnvelopeDigest: previousDigest,
            afterGeneration: receiptGeneration,
            afterCiphertextDigest: currentCiphertextDigest!,
            authenticationCode: Data("fake-write".utf8)
        )
        if suspendSaveAfterWrite, !hasSuspendedSave {
            hasSuspendedSave = true
            saveStarted = true
            await withTaskCancellationHandler {
                await withCheckedContinuation { saveContinuation = $0 }
            } onCancel: {
                Task { await self.recordSaveCancellation() }
            }
        }
        return receipt
    }

    func rollback(
        expected receipt: AdvisorReportWriteReceipt,
        restoring previous: StoredLatestAdvisorReport?
    ) async throws {
        try Task.checkCancellation()
        if let rollbackFailure {
            self.rollbackFailure = nil
            throw rollbackFailure
        }
        guard receipt.storageIdentity == "fake",
              receipt.afterGeneration == receiptGeneration,
              receipt.afterCiphertextDigest == currentCiphertextDigest,
              receipt.previousEnvelopeDigest == previous?.metadata.reportDigest else {
            throw EncryptedLatestAdvisorReportRepositoryError.conflict
        }
        stored = previous
        receiptGeneration += 1
        currentCiphertextDigest = Data((previous?.metadata.reportDigest ?? "cleared").utf8)
    }

    func clear() async throws {
        try Task.checkCancellation()
        if let rollbackFailure {
            self.rollbackFailure = nil
            throw rollbackFailure
        }
        stored = nil
        receiptGeneration += 1
        currentCiphertextDigest = Data("cleared".utf8)
    }

    func waitUntilSaveStarted() async {
        while !saveStarted { await Task.yield() }
    }

    func waitUntilSaveCancelled() async {
        while !saveCancelled { await Task.yield() }
    }

    private func recordSaveCancellation() {
        saveCancelled = true
    }

    func resumeSave() {
        saveContinuation?.resume()
        saveContinuation = nil
    }

    func installConcurrentWinner(_ winner: StoredLatestAdvisorReport) {
        stored = winner
        receiptGeneration += 1
        currentCiphertextDigest = Data(winner.metadata.reportDigest.utf8)
    }

    func installRollbackFailure(_ error: EncryptedLatestAdvisorReportRepositoryError) {
        rollbackFailure = error
    }

    private func mapped(_ failure: Failure) -> Error {
        switch failure {
        case .conflict: EncryptedLatestAdvisorReportRepositoryError.conflict
        case .corrupt: EncryptedLatestAdvisorReportRepositoryError.corruptState
        case .locked: EncryptedLatestAdvisorReportRepositoryError.lockTimeout
        case .replay: EncryptedLatestAdvisorReportRepositoryError.replayDetected
        }
    }

    private func makeAnchor() -> AdvisorReportReadAnchor {
        AdvisorReportReadAnchor(
            storageIdentity: "fake",
            generation: receiptGeneration,
            ciphertextDigest: currentCiphertextDigest,
            previousEnvelopeDigest: stored?.metadata.reportDigest,
            authenticationCode: Data("fake-read".utf8)
        )
    }
}
