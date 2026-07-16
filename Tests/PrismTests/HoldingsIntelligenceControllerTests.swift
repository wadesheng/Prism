import Foundation
import Testing
@testable import Prism

@Suite("Holdings intelligence lifecycle controller")
@MainActor
struct HoldingsIntelligenceControllerTests {
    @Test("Controller restores cached content and read events before refreshing")
    func restoresCachedReadState() async throws {
        let fixture = try await makeFixture(readEvent: true)
        let service = ControllableIntelligenceService(
            restoredState: fixture.result.state
        )
        let controller = HoldingsIntelligenceController(
            store: fixture.store,
            service: service,
            serviceFactory: { _ in service },
            timeZone: { .gmt }
        )

        try await controller.restore()

        #expect(controller.snapshot == fixture.result.snapshot)
        #expect(controller.latestBrief == fixture.result.brief)
        #expect(controller.lastRefreshAt == fixture.result.state.updatedAt)
        #expect(controller.readNewsEventIDs == [fixture.eventID])
        #expect(controller.status == .available)
        #expect(await service.requestCount == 0)
    }

    @Test("Controller publishes one persistent read mutation idempotently")
    func persistsReadStateIdempotently() async throws {
        let fixture = try await makeFixture()
        let service = ControllableIntelligenceService(
            restoredState: fixture.result.state
        )
        let controller = HoldingsIntelligenceController(
            store: fixture.store,
            service: service,
            serviceFactory: { _ in service },
            timeZone: { .gmt }
        )
        try await controller.restore()

        await controller.markRead(fixture.eventID)
        await controller.markRead(fixture.eventID)

        #expect(controller.readNewsEventIDs == [fixture.eventID])
        #expect(await service.markReadRequestIDs == [fixture.eventID.rawValue])
        #expect(await service.restoredState?.revision == fixture.result.state.revision + 1)
    }

    @Test("Controller rolls back an optimistic read when the event was evicted")
    func rollsBackReadWhenPersistenceReturnsNoState() async throws {
        let fixture = try await makeFixture()
        let service = ControllableIntelligenceService(
            restoredState: fixture.result.state,
            returnsNilReadState: true
        )
        let controller = HoldingsIntelligenceController(
            store: fixture.store,
            service: service,
            serviceFactory: { _ in service },
            timeZone: { .gmt }
        )
        try await controller.restore()

        await controller.markRead(fixture.eventID)

        #expect(controller.readNewsEventIDs.isEmpty)
        #expect(await service.markReadRequestIDs == [fixture.eventID.rawValue])
    }

    @Test("Stopping waits for a visible detail read to finish persisting")
    func stopDrainsReadWrites() async throws {
        let fixture = try await makeFixture()
        let service = ControllableIntelligenceService(
            restoredState: fixture.result.state,
            blocksReadWrites: true
        )
        let controller = HoldingsIntelligenceController(
            store: fixture.store,
            service: service,
            serviceFactory: { _ in service },
            timeZone: { .gmt }
        )
        try await controller.restore()
        let read = Task { await controller.markRead(fixture.eventID) }
        await service.waitForMarkReadRequestCount(1)
        let completion = ControllerCompletionFlag()
        let stop = Task {
            await controller.stopScheduling()
            await completion.finish()
        }
        for _ in 0..<20 { await Task.yield() }

        #expect(!(await completion.isFinished))

        await service.resumeReadWrites()
        await read.value
        await stop.value
        #expect(await completion.isFinished)
        #expect(await service.restoredState?.readEventIDs == [fixture.eventID.rawValue])
    }

    @Test("A stale read completion cannot resurrect an event evicted by refresh")
    func staleReadCompletionDoesNotResurrectEvictedEvent() async throws {
        let fixture = try await makeFixture()
        let service = ControllableIntelligenceService(
            restoredState: fixture.result.state,
            blocksReadWrites: true
        )
        let controller = HoldingsIntelligenceController(
            store: fixture.store,
            service: service,
            serviceFactory: { _ in service },
            timeZone: { .gmt }
        )
        try await controller.restore()
        let read = Task { await controller.markRead(fixture.eventID) }
        await service.waitForMarkReadRequestCount(1)
        let refresh = Task { await controller.refresh() }
        await service.waitForRequestCount(1)
        let evicted = try makeEvictingRefreshResult(from: fixture)

        await service.resume(with: .success(evicted))
        await refresh.value
        await service.resumeReadWrites()
        await read.value

        #expect(controller.snapshot?.items.isEmpty == true)
        #expect(controller.readNewsEventIDs.isEmpty)
    }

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

    private func makeFixture(readEvent: Bool = false) async throws -> ControllerFixture {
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
        let item = try NewsItem(
            sourceID: OfficialNewsSources.secPress.sourceID,
            sourceItemID: "controller-event",
            canonicalURL: URL(string: "https://www.sec.gov/newsroom/press-releases/controller-event")!,
            originalURL: URL(string: "https://www.sec.gov/newsroom/press-releases/controller-event")!,
            title: "Controller event",
            excerpt: "Official controller fixture.",
            publishedAt: now.addingTimeInterval(-60),
            updatedAt: nil,
            retrievedAt: now,
            language: "en-US",
            authors: [],
            sourceName: OfficialNewsSources.secPress.displayName,
            licenseID: OfficialNewsSources.secPress.licenseID,
            permittedUse: OfficialNewsSources.secPress.permittedUse,
            termsURL: OfficialNewsSources.secPress.termsURL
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
            sourceResults: [NewsSourceRefreshResult(
                sourceID: OfficialNewsSources.secPress.sourceID,
                status: .success,
                retrievedAt: now,
                itemCount: 1,
                errorCode: nil,
                retryAfter: nil
            )],
            items: [item], deduplicationDecisions: [], relationships: [relationship],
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
            briefs: [brief], conditionalStates: [:],
            readEventIDs: readEvent ? [item.id] : []
        )
        return ControllerFixture(
            store: store,
            result: HoldingsIntelligenceRefreshResult(state: state, snapshot: snapshot, brief: brief),
            eventID: NewsEventTargetID(rawValue: item.id)
        )
    }

    private func makeEvictingRefreshResult(
        from fixture: ControllerFixture
    ) throws -> HoldingsIntelligenceRefreshResult {
        let previous = fixture.result.state
        let previousSnapshot = fixture.result.snapshot
        let updatedAt = previous.updatedAt.addingTimeInterval(60)
        let snapshot = try NewsSnapshot(
            revision: previousSnapshot.revision + 1,
            generatedAt: updatedAt,
            sourceResults: [NewsSourceRefreshResult(
                sourceID: OfficialNewsSources.secPress.sourceID,
                status: .success,
                retrievedAt: updatedAt,
                itemCount: 0,
                errorCode: nil,
                retryAfter: nil
            )],
            items: [],
            deduplicationDecisions: [],
            relationships: [],
            ledgerRevision: previousSnapshot.ledgerRevision,
            exposureDigest: previousSnapshot.exposureDigest
        )
        let brief = try DailyBriefEngine().makeBrief(
            date: fixture.result.brief.date,
            timeZoneID: fixture.result.brief.timeZoneID,
            snapshot: snapshot,
            generatedAt: updatedAt
        )
        let state = try IntelligenceState(
            revision: previous.revision + 2,
            updatedAt: updatedAt,
            sources: previous.sources,
            snapshot: snapshot,
            briefs: [brief],
            conditionalStates: previous.conditionalStates
        )
        return HoldingsIntelligenceRefreshResult(
            state: state,
            snapshot: snapshot,
            brief: brief
        )
    }
}

private struct ControllerFixture {
    let store: AppStore
    let result: HoldingsIntelligenceRefreshResult
    let eventID: NewsEventTargetID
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

private actor ControllableIntelligenceService: HoldingsIntelligenceManaging {
    private var continuations: [CheckedContinuation<HoldingsIntelligenceRefreshResult, Error>] = []
    private(set) var requestCount = 0
    private(set) var restoredState: IntelligenceState?
    private(set) var markReadRequestIDs: [String] = []
    private var blocksReadWrites: Bool
    private let returnsNilReadState: Bool
    private var readWriteContinuations: [CheckedContinuation<Void, Never>] = []

    init(
        restoredState: IntelligenceState? = nil,
        blocksReadWrites: Bool = false,
        returnsNilReadState: Bool = false
    ) {
        self.restoredState = restoredState
        self.blocksReadWrites = blocksReadWrites
        self.returnsNilReadState = returnsNilReadState
    }

    func loadState() async throws -> IntelligenceState? { restoredState }

    func markRead(newsItemID: String) async throws -> IntelligenceState? {
        guard let current = restoredState else { return nil }
        guard !current.readEventIDs.contains(newsItemID) else { return current }
        markReadRequestIDs.append(newsItemID)
        if returnsNilReadState { return nil }
        let state = try IntelligenceState(
            revision: current.revision + 1,
            updatedAt: current.updatedAt,
            sources: current.sources,
            snapshot: current.snapshot,
            briefs: current.briefs,
            conditionalStates: current.conditionalStates,
            readEventIDs: current.readEventIDs.union([newsItemID])
        )
        restoredState = state
        if blocksReadWrites {
            await withCheckedContinuation { readWriteContinuations.append($0) }
        }
        return state
    }

    func waitForMarkReadRequestCount(_ expected: Int) async {
        while markReadRequestIDs.count < expected { await Task.yield() }
    }

    func resumeReadWrites() {
        blocksReadWrites = false
        let continuations = readWriteContinuations
        readWriteContinuations.removeAll()
        continuations.forEach { $0.resume() }
    }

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
        if case .success(let value) = result {
            restoredState = value.state
        }
        continuations.removeFirst().resume(with: result)
    }
}

private actor ControllerCompletionFlag {
    private(set) var isFinished = false
    func finish() { isFinished = true }
}
