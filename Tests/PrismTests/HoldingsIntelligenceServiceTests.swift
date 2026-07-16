import Foundation
import Testing
@testable import Prism

@Suite("Holdings intelligence refresh service")
struct HoldingsIntelligenceServiceTests {
    @Test("Partial failure retains prior successful source data and publishes with CAS")
    func partialSuccessRetainsEvidence() async throws {
        let now = Date(timeIntervalSince1970: 1_783_741_200)
        let repository = IntelligenceRepositoryStub()
        let provider = SequencedNewsProvider(results: [
            "official.sec.press-releases": [
                .success(response(sourceItemID: "sec-1", title: "SEC first", now: now)),
                .failure(.serviceUnavailable)
            ],
            "official.ecb.press": [
                .failure(.timeout),
                .success(response(sourceItemID: "ecb-1", title: "ECB second", now: now.addingTimeInterval(60)))
            ]
        ])
        let service = HoldingsIntelligenceService(
            repository: repository,
            provider: provider,
            configuredSources: [OfficialNewsSources.secPress, OfficialNewsSources.ecbPress]
        )
        let exposures = try emptyExposureIndex(now: now)

        let first = try await service.refresh(
            exposures: exposures, timeZone: TimeZone(identifier: "Asia/Shanghai")!,
            now: now, force: true
        )
        #expect(first.snapshot.items.map(\.title) == ["SEC first"])
        #expect(first.snapshot.failedSourceCount == 1)

        let second = try await service.refresh(
            exposures: exposures, timeZone: TimeZone(identifier: "Asia/Shanghai")!,
            now: now.addingTimeInterval(60), force: true
        )
        #expect(Set(second.snapshot.items.map(\.title)) == ["SEC first", "ECB second"])
        #expect(second.snapshot.failedSourceCount == 1)
        #expect(await repository.saveCount == 2)
        #expect(await repository.state?.revision == 1)
    }

    @Test("Disabled and not-yet-due sources do not reach the provider")
    func respectsSourcePolicy() async throws {
        let now = Date(timeIntervalSince1970: 1_783_741_200)
        let repository = IntelligenceRepositoryStub()
        let provider = SequencedNewsProvider(results: [
            "official.sec.press-releases": [
                .success(response(sourceItemID: "sec-1", title: "SEC", now: now))
            ]
        ])
        let service = HoldingsIntelligenceService(
            repository: repository,
            provider: provider,
            configuredSources: [OfficialNewsSources.secPress, OfficialNewsSources.hkmaPress]
        )
        let exposures = try emptyExposureIndex(now: now)
        _ = try await service.refresh(
            exposures: exposures, timeZone: .gmt, now: now, force: false
        )
        _ = try await service.refresh(
            exposures: exposures, timeZone: .gmt, now: now.addingTimeInterval(60), force: false
        )
        #expect(await provider.requestCount == 1)
        #expect(await provider.requestedSourceIDs == ["official.sec.press-releases"])
    }

    @Test("Configured sources replace cached legacy sources and preserve disabled toggles")
    func reconcilesCachedSourcesToConfiguredSources() async throws {
        let now = Date(timeIntervalSince1970: 1_783_741_200)
        let legacySource = try NewsSourceDescriptor(
            sourceID: "user.rss.legacy",
            displayName: "Legacy custom feed",
            feedURL: #require(URL(string: "https://example.com/legacy.xml")),
            homepageURL: #require(URL(string: "https://example.com")),
            termsURL: #require(URL(string: "https://example.com/terms")),
            sourceKind: .userSupplied,
            languages: ["en"],
            licenseID: "LEGACY",
            permittedUse: .personalOnly,
            attributionText: "Legacy",
            minimumRefreshSeconds: 21_600,
            maximumEntriesPerResponse: 50,
            isEnabled: true
        )
        let disabledSEC = try source(OfficialNewsSources.secPress, enabled: false)
        let cachedState = try IntelligenceState(
            revision: 0,
            updatedAt: now.addingTimeInterval(-60),
            sources: [legacySource, OfficialNewsSources.secPress],
            snapshot: nil,
            briefs: [],
            conditionalStates: [:]
        )
        let repository = IntelligenceRepositoryStub(state: cachedState)
        let provider = SequencedNewsProvider(results: [
            legacySource.sourceID: [
                .success(response(sourceItemID: "legacy-1", title: "Legacy", now: now))
            ],
            OfficialNewsSources.secPress.sourceID: [
                .success(response(sourceItemID: "sec-1", title: "SEC", now: now))
            ],
            OfficialNewsSources.ecbPress.sourceID: [
                .success(response(sourceItemID: "ecb-1", title: "ECB", now: now))
            ]
        ])
        let configuredSources = [disabledSEC, OfficialNewsSources.ecbPress]
        let service = HoldingsIntelligenceService(
            repository: repository,
            provider: provider,
            configuredSources: configuredSources
        )

        let result = try await service.refresh(
            exposures: emptyExposureIndex(now: now),
            timeZone: .gmt,
            now: now,
            force: true
        )

        #expect(await provider.requestedSourceIDs == [OfficialNewsSources.ecbPress.sourceID])
        #expect(result.state.sources == configuredSources.sorted { $0.sourceID < $1.sourceID })
        #expect(result.snapshot.sourceResults.first {
            $0.sourceID == OfficialNewsSources.secPress.sourceID
        }?.status == .disabled)
    }

    @Test("Marking a retained event read is persistent, revisioned, and idempotent")
    func markReadIsPersistentAndIdempotent() async throws {
        let now = Date(timeIntervalSince1970: 1_783_741_200)
        let repository = IntelligenceRepositoryStub()
        let provider = SequencedNewsProvider(results: [
            OfficialNewsSources.secPress.sourceID: [
                .success(response(
                    sourceItemID: "read-once",
                    title: "Read once",
                    now: now
                ))
            ]
        ])
        let service = HoldingsIntelligenceService(
            repository: repository,
            provider: provider,
            configuredSources: [OfficialNewsSources.secPress]
        )
        let refreshed = try await service.refresh(
            exposures: emptyExposureIndex(now: now),
            timeZone: .gmt,
            now: now,
            force: true
        )
        let eventID = try #require(refreshed.snapshot.items.first?.id)

        let marked = try #require(
            try await service.markRead(newsItemID: eventID)
        )
        let markedAgain = try #require(
            try await service.markRead(newsItemID: eventID)
        )

        #expect(marked.readEventIDs == [eventID])
        #expect(marked.revision == refreshed.state.revision + 1)
        #expect(marked.updatedAt == refreshed.state.updatedAt)
        #expect(marked.snapshot?.revision == refreshed.snapshot.revision)
        #expect(marked.briefs == refreshed.state.briefs)
        #expect(markedAgain == marked)
        #expect(await repository.saveCount == 2)
    }

    @Test("Concurrent read markers merge through CAS without losing either event")
    func concurrentReadMarkersMerge() async throws {
        let now = Date(timeIntervalSince1970: 1_783_741_200)
        let repository = ReadRaceIntelligenceRepository()
        let response = NewsProviderResponse(
            status: .modified,
            entries: ["read-a", "read-b"].map { sourceItemID in
                NewsProviderEntry(
                    sourceItemID: sourceItemID,
                    title: sourceItemID,
                    url: URL(string: "https://example.com/\(sourceItemID)")!,
                    excerpt: "Official update.",
                    publishedAt: now.addingTimeInterval(-60),
                    updatedAt: nil,
                    authors: []
                )
            },
            conditionalState: nil,
            retrievedAt: now
        )
        let provider = SequencedNewsProvider(results: [
            OfficialNewsSources.secPress.sourceID: [.success(response)]
        ])
        let service = HoldingsIntelligenceService(
            repository: repository,
            provider: provider,
            configuredSources: [OfficialNewsSources.secPress]
        )
        let refreshed = try await service.refresh(
            exposures: emptyExposureIndex(now: now),
            timeZone: .gmt,
            now: now,
            force: true
        )
        let eventIDs = refreshed.snapshot.items.map(\.id)
        #expect(eventIDs.count == 2)
        await repository.synchronizeNextLoads(count: 2)

        async let first = service.markRead(newsItemID: eventIDs[0])
        async let second = service.markRead(newsItemID: eventIDs[1])
        _ = try await (first, second)

        let stored = try #require(await repository.state)
        #expect(stored.readEventIDs == Set(eventIDs))
        #expect(stored.revision == refreshed.state.revision + 2)
    }

    @Test("Refresh keeps read IDs for retained events and drops evicted events")
    func refreshPrunesReadStateToRetainedEvents() async throws {
        let now = Date(timeIntervalSince1970: 1_783_741_200)
        let repository = IntelligenceRepositoryStub()
        let firstResponse = response(
            sourceItemIDs: ["retained-read", "evicted-read"],
            now: now
        )
        let secondResponse = response(
            sourceItemIDs: ["retained-read"],
            now: now.addingTimeInterval(60)
        )
        let provider = SequencedNewsProvider(results: [
            OfficialNewsSources.secPress.sourceID: [
                .success(firstResponse),
                .success(secondResponse)
            ]
        ])
        let service = HoldingsIntelligenceService(
            repository: repository,
            provider: provider,
            configuredSources: [OfficialNewsSources.secPress]
        )
        let exposures = try emptyExposureIndex(now: now)
        let first = try await service.refresh(
            exposures: exposures,
            timeZone: .gmt,
            now: now,
            force: true
        )
        let firstIDs = Set(first.snapshot.items.map(\.id))
        #expect(firstIDs.count == 2)
        for id in firstIDs {
            _ = try await service.markRead(newsItemID: id)
        }

        let second = try await service.refresh(
            exposures: exposures,
            timeZone: .gmt,
            now: now.addingTimeInterval(60),
            force: true
        )
        let retainedID = try #require(second.snapshot.items.first?.id)

        #expect(second.state.readEventIDs == [retainedID])
        #expect(second.state.readEventIDs.isSubset(of: firstIDs))
    }

    @Test("Refresh rebases over a concurrent read-only CAS winner")
    func refreshRebasesOverConcurrentRead() async throws {
        let now = Date(timeIntervalSince1970: 1_783_741_200)
        let repository = ReadRaceIntelligenceRepository()
        let provider = SequencedNewsProvider(results: [
            OfficialNewsSources.secPress.sourceID: [
                .success(response(sourceItemIDs: ["refresh-race"], now: now)),
                .success(response(
                    sourceItemIDs: ["refresh-race"],
                    now: now.addingTimeInterval(60)
                ))
            ]
        ])
        let service = HoldingsIntelligenceService(
            repository: repository,
            provider: provider,
            configuredSources: [OfficialNewsSources.secPress]
        )
        let exposures = try emptyExposureIndex(now: now)
        let first = try await service.refresh(
            exposures: exposures,
            timeZone: .gmt,
            now: now,
            force: true
        )
        let eventID = try #require(first.snapshot.items.first?.id)
        await repository.injectReadBeforeNextSave(eventID)

        let second = try await service.refresh(
            exposures: exposures,
            timeZone: .gmt,
            now: now.addingTimeInterval(60),
            force: true
        )

        #expect(second.state.readEventIDs == [eventID])
        #expect(second.state.revision == first.state.revision + 2)
        #expect(second.snapshot.revision == first.snapshot.revision + 1)
    }

    private func response(sourceItemID: String, title: String, now: Date) -> NewsProviderResponse {
        NewsProviderResponse(
            status: .modified,
            entries: [NewsProviderEntry(
                sourceItemID: sourceItemID,
                title: title,
                url: URL(string: "https://example.com/\(sourceItemID)")!,
                excerpt: "Official update.",
                publishedAt: now.addingTimeInterval(-60),
                updatedAt: nil,
                authors: []
            )],
            conditionalState: try? NewsConditionalState(eTag: "\"\(sourceItemID)\"", lastModified: nil),
            retrievedAt: now
        )
    }

    private func response(
        sourceItemIDs: [String],
        now: Date
    ) -> NewsProviderResponse {
        NewsProviderResponse(
            status: .modified,
            entries: sourceItemIDs.map { sourceItemID in
                NewsProviderEntry(
                    sourceItemID: sourceItemID,
                    title: sourceItemID,
                    url: URL(string: "https://example.com/\(sourceItemID)")!,
                    excerpt: "Official update.",
                    publishedAt: now.addingTimeInterval(-60),
                    updatedAt: nil,
                    authors: []
                )
            },
            conditionalState: nil,
            retrievedAt: now
        )
    }

    private func emptyExposureIndex(now: Date) throws -> ExposureIndex {
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: now
        )
        return try ExposureIndex(
            snapshot: snapshot,
            confirmedMetadata: [],
            enabledMacroTopics: Set(MacroTopic.allCases)
        )
    }

    private func source(
        _ source: NewsSourceDescriptor,
        enabled: Bool
    ) throws -> NewsSourceDescriptor {
        try NewsSourceDescriptor(
            sourceID: source.sourceID,
            displayName: source.displayName,
            feedURL: source.feedURL,
            homepageURL: source.homepageURL,
            termsURL: source.termsURL,
            sourceKind: source.sourceKind,
            languages: source.languages,
            licenseID: source.licenseID,
            permittedUse: source.permittedUse,
            attributionText: source.attributionText,
            minimumRefreshSeconds: source.minimumRefreshSeconds,
            maximumEntriesPerResponse: source.maximumEntriesPerResponse,
            isEnabled: enabled
        )
    }
}

private actor IntelligenceRepositoryStub: IntelligenceRepository {
    private(set) var state: IntelligenceState?
    private(set) var saveCount = 0

    init(state: IntelligenceState? = nil) {
        self.state = state
    }

    func load() async throws -> IntelligenceState? { state }

    func save(_ state: IntelligenceState, expectedRevision: Int?) async throws {
        guard self.state?.revision == expectedRevision else {
            throw IntelligenceRepositoryError.staleRevision(
                current: self.state?.revision, attempted: expectedRevision
            )
        }
        self.state = state
        saveCount += 1
    }

    func resetAfterCorruption() async throws { state = nil }
}

private actor ReadRaceIntelligenceRepository: IntelligenceRepository {
    private(set) var state: IntelligenceState?
    private var pendingSynchronizedLoads = 0
    private var loadWaiters: [CheckedContinuation<Void, Never>] = []
    private var injectedReadEventID: String?

    func synchronizeNextLoads(count: Int) {
        pendingSynchronizedLoads = count
    }

    func injectReadBeforeNextSave(_ eventID: String) {
        injectedReadEventID = eventID
    }

    func load() async throws -> IntelligenceState? {
        if pendingSynchronizedLoads > 0 {
            pendingSynchronizedLoads -= 1
            if pendingSynchronizedLoads == 0 {
                let waiters = loadWaiters
                loadWaiters.removeAll()
                waiters.forEach { $0.resume() }
            } else {
                await withCheckedContinuation { loadWaiters.append($0) }
            }
        }
        return state
    }

    func save(_ state: IntelligenceState, expectedRevision: Int?) async throws {
        if let eventID = injectedReadEventID, let current = self.state {
            injectedReadEventID = nil
            self.state = try IntelligenceState(
                revision: current.revision + 1,
                updatedAt: current.updatedAt,
                sources: current.sources,
                snapshot: current.snapshot,
                briefs: current.briefs,
                conditionalStates: current.conditionalStates,
                readEventIDs: current.readEventIDs.union([eventID])
            )
        }
        guard self.state?.revision == expectedRevision else {
            throw IntelligenceRepositoryError.staleRevision(
                current: self.state?.revision,
                attempted: expectedRevision
            )
        }
        self.state = state
    }

    func resetAfterCorruption() async throws { state = nil }
}

private actor SequencedNewsProvider: NewsProvider {
    private var results: [String: [Result<NewsProviderResponse, NewsProviderError>]]
    private(set) var requestCount = 0
    private(set) var requestedSourceIDs: [String] = []

    init(results: [String: [Result<NewsProviderResponse, NewsProviderError>]]) {
        self.results = results
    }

    func fetch(_ request: NewsProviderRequest) async throws -> NewsProviderResponse {
        requestCount += 1
        requestedSourceIDs.append(request.source.sourceID)
        guard var queue = results[request.source.sourceID], !queue.isEmpty else {
            throw NewsProviderError.serviceUnavailable
        }
        let result = queue.removeFirst()
        results[request.source.sourceID] = queue
        return try result.get()
    }
}
