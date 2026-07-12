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

    @Test("Validated local narrative is appended as an atomic auditable revision")
    func persistsValidatedNarrativeRevision() async throws {
        let now = Date(timeIntervalSince1970: 1_783_741_200)
        let narrativeTime = now.addingTimeInterval(60)
        let repository = IntelligenceRepositoryStub()
        let provider = SequencedNewsProvider(results: [
            "official.sec.press-releases": [
                .success(response(sourceItemID: "sec-1", title: "SEC", now: now))
            ]
        ])
        let narrativeProvider = FixedBriefNarrativeProvider(output: try OllamaNarrativeOutput(
            schemaVersion: 1,
            sourceReportedFacts: [], sourceOpinions: [], inferences: [],
            advantages: [], risks: [], dataGaps: ["No related event was selected."],
            confidence: Decimal(string: "0.5")!,
            modelID: "qwen3:8b", promptVersion: 1, generatedAt: narrativeTime
        ))
        let service = HoldingsIntelligenceService(
            repository: repository,
            provider: provider,
            narrativeProvider: narrativeProvider,
            configuredSources: [OfficialNewsSources.secPress]
        )
        let exposures = try emptyExposureIndex(now: now)
        let refreshed = try await service.refresh(
            exposures: exposures, timeZone: .gmt, now: now, force: true
        )
        let narrated = try await service.generateNarrative(
            snapshot: refreshed.snapshot,
            brief: refreshed.brief,
            exposures: exposures,
            now: narrativeTime
        )

        #expect(narrated.brief.revision == refreshed.brief.revision + 1)
        #expect(narrated.brief.narrative?.providerID == "ollama.local")
        #expect(narrated.state.briefs.count == 2)
        #expect(await repository.state?.revision == 1)
        #expect(await repository.saveCount == 2)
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

private struct FixedBriefNarrativeProvider: BriefNarrativeProviding {
    let output: OllamaNarrativeOutput
    func generate(input: BriefAnalysisInput) async throws -> OllamaNarrativeOutput { output }
}
