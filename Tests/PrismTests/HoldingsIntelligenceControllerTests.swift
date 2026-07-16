import Foundation
import Testing
@testable import Prism

@Suite("Holdings intelligence lifecycle controller")
@MainActor
struct HoldingsIntelligenceControllerTests {
    @Test("Concurrent refresh requests coalesce into one service operation")
    func coalescesRefresh() async throws {
        let fixture = try await makeFixture()
        let service = ControllableIntelligenceService()
        let controller = HoldingsIntelligenceController(
            store: fixture.store,
            service: service,
            serviceFactory: { _ in service },
            timeZone: { TimeZone(identifier: "Asia/Shanghai")! }
        )

        async let first: Void = controller.refresh()
        async let second: Void = controller.refresh()
        await service.waitForRequestCount(1)
        await service.resume(with: .success(fixture.result))
        _ = await (first, second)

        #expect(await service.requestCount == 1)
        #expect(controller.snapshot?.revision == fixture.result.snapshot.revision)
        #expect(!controller.isRefreshing)
        #expect(controller.status == .available)
    }

    @Test("Source replacement invalidates an old result even when cancellation is delayed")
    func replacementIsLatestWins() async throws {
        let fixture = try await makeFixture()
        let oldService = ControllableIntelligenceService()
        let newService = ControllableIntelligenceService()
        let controller = HoldingsIntelligenceController(
            store: fixture.store,
            service: oldService,
            serviceFactory: { sources in
                sources.map(\.sourceID) == [OfficialNewsSources.ecbPress.sourceID]
                    ? newService : oldService
            },
            timeZone: { .gmt }
        )

        async let refresh: Void = controller.refresh()
        await oldService.waitForRequestCount(1)
        async let replacement: Void = controller.replaceSources([OfficialNewsSources.ecbPress])
        await Task.yield()
        await oldService.resume(with: .success(fixture.result))
        _ = await (refresh, replacement)

        #expect(controller.snapshot == nil)
        #expect(controller.latestBrief == nil)
        #expect(controller.status == .unavailable)
        #expect(await oldService.requestCount == 1)
        #expect(await newService.requestCount == 0)
    }

    @Test("Stopping scheduling cancels an active refresh and prevents publication")
    func inactiveCancelsRefresh() async throws {
        let fixture = try await makeFixture()
        let service = ControllableIntelligenceService()
        let controller = HoldingsIntelligenceController(
            store: fixture.store,
            service: service,
            serviceFactory: { _ in service },
            timeZone: { .gmt }
        )
        controller.startScheduling()
        await service.waitForRequestCount(1)
        async let stop: Void = controller.stopScheduling()
        await Task.yield()
        await service.resume(with: .success(fixture.result))
        await stop

        #expect(controller.snapshot == nil)
        #expect(!controller.isRefreshing)
    }

    @Test("Successful and failed brief refreshes use the same final diagnostic event")
    func consistentFinalDiagnosticEvent() async throws {
        let fixture = try await makeFixture()
        var events: [(LocalDiagnosticEventCode, LocalDiagnosticResult)] = []
        let successService = ControllableIntelligenceService()
        let success = HoldingsIntelligenceController(
            store: fixture.store,
            service: successService,
            serviceFactory: { _ in successService },
            timeZone: { .gmt },
            diagnosticsRecorder: { event, result, _ in events.append((event, result)) }
        )
        async let successfulRefresh: Void = success.refresh()
        await successService.waitForRequestCount(1)
        await successService.resume(with: .success(fixture.result))
        await successfulRefresh

        let failureService = ControllableIntelligenceService()
        let failed = HoldingsIntelligenceController(
            store: fixture.store,
            service: failureService,
            serviceFactory: { _ in failureService },
            timeZone: { .gmt },
            diagnosticsRecorder: { event, result, _ in events.append((event, result)) }
        )
        async let failedRefresh: Void = failed.refresh()
        await failureService.waitForRequestCount(1)
        await failureService.resume(with: .failure(ControllerIntelligenceFailure.expected))
        await failedRefresh

        #expect(events.map(\.0) == [.dailyBriefGenerated, .dailyBriefGenerated])
        #expect(events.map(\.1) == [.succeeded, .failed])
    }

    @Test("A failed refresh keeps the last successful brief and event snapshot")
    func failedRefreshRetainsSuccessfulContent() async throws {
        let fixture = try await makeFixture()
        let service = ControllableIntelligenceService()
        let controller = HoldingsIntelligenceController(
            store: fixture.store,
            service: service,
            serviceFactory: { _ in service },
            timeZone: { .gmt }
        )

        async let successfulRefresh: Void = controller.refresh()
        await service.waitForRequestCount(1)
        await service.resume(with: .success(fixture.result))
        await successfulRefresh

        let successfulSnapshot = controller.snapshot
        let successfulBrief = controller.latestBrief
        let successfulRefreshAt = controller.lastRefreshAt

        async let failedRefresh: Void = controller.refresh()
        await service.waitForRequestCount(2)
        await service.resume(with: .failure(ControllerIntelligenceFailure.expected))
        await failedRefresh

        #expect(controller.snapshot == successfulSnapshot)
        #expect(controller.latestBrief == successfulBrief)
        #expect(controller.lastRefreshAt == successfulRefreshAt)
        #expect(controller.status == .partial)
        #expect(controller.lastErrorMessage != nil)
    }

    private func makeFixture() async throws -> ControllerFixture {
        let now = Date(timeIntervalSince1970: 1_783_741_200)
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: now
        )
        let store = AppStore(repository: ControllerLedgerRepository(snapshot: ledger))
        await store.load()
        let exposures = try ExposureIndex(
            snapshot: ledger,
            confirmedMetadata: [],
            enabledMacroTopics: Set(MacroTopic.allCases)
        )
        let snapshot = try NewsSnapshot(
            revision: 0,
            generatedAt: now,
            sourceResults: [NewsSourceRefreshResult(
                sourceID: OfficialNewsSources.secPress.sourceID,
                status: .success,
                retrievedAt: now,
                itemCount: 0,
                errorCode: nil,
                retryAfter: nil
            )],
            items: [], deduplicationDecisions: [], relationships: [],
            ledgerRevision: ledger.revision,
            exposureDigest: exposures.digest
        )
        let brief = try DailyBriefEngine().makeBrief(
            date: FinancialDate(year: 2026, month: 7, day: 11),
            timeZoneID: "Asia/Shanghai",
            snapshot: snapshot,
            generatedAt: now
        )
        let state = try IntelligenceState(
            revision: 0, updatedAt: now, sources: [OfficialNewsSources.secPress], snapshot: snapshot,
            briefs: [brief], conditionalStates: [:]
        )
        return ControllerFixture(
            store: store,
            result: HoldingsIntelligenceRefreshResult(state: state, snapshot: snapshot, brief: brief)
        )
    }
}

private struct ControllerFixture {
    let store: AppStore
    let result: HoldingsIntelligenceRefreshResult
}

private enum ControllerIntelligenceFailure: Error { case expected }

private actor ControllerLedgerRepository: LedgerRepository {
    private var snapshot: LedgerSnapshot
    init(snapshot: LedgerSnapshot) { self.snapshot = snapshot }
    func load() async throws -> LedgerSnapshot { snapshot }
    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        self.snapshot = snapshot
    }
}

private actor ControllableIntelligenceService: HoldingsIntelligenceRefreshing {
    private var continuations: [CheckedContinuation<HoldingsIntelligenceRefreshResult, Error>] = []
    private(set) var requestCount = 0

    func refresh(
        exposures: ExposureIndex,
        timeZone: TimeZone,
        now: Date,
        force: Bool
    ) async throws -> HoldingsIntelligenceRefreshResult {
        requestCount += 1
        return try await withCheckedThrowingContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func waitForRequestCount(_ expected: Int) async {
        while requestCount < expected { await Task.yield() }
    }

    func resume(with result: Result<HoldingsIntelligenceRefreshResult, Error>) {
        guard !continuations.isEmpty else { return }
        continuations.removeFirst().resume(with: result)
    }
}
