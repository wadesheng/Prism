# Prism Holdings Intelligence and Daily Brief Implementation Plan

> **SUPERSEDED（仅限 Ollama / narrative tasks）。** 已完成的资讯与确定性事实简报实现继续有效；Ollama、本地 narrative 与资讯联合 AI 路径已移除。当前顾问工作以 [云端 MVP 计划](2026-07-12-openai-cloud-advisor-mvp.md) 和 [设计](../specs/2026-07-12-openai-cloud-advisor-mvp-design.md) 为准。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a commercial-release-quality, holdings-relevant official-news workspace and deterministic daily brief with optional loopback-only Ollama explanations.

**Architecture:** Normalize bounded RSS/Atom responses into immutable value models, persist them in an independently encrypted CAS repository, and derive relationships and facts-only briefs with deterministic engines. A MainActor controller coordinates refresh and optional Ollama generation; SwiftUI reads only saved, validated snapshots and clearly separates source facts, opinions, and local-model inferences.

**Tech Stack:** Swift 6.2, SwiftPM, macOS 15+, Foundation XMLParser/URLSession, CryptoKit ChaChaPoly, Security Keychain, Observation, SwiftUI, Swift Testing.

---

## File map

- `Sources/Prism/Domain/Intelligence/NewsSourceDescriptor.swift`: validated source and licensing metadata.
- `Sources/Prism/Domain/Intelligence/NewsItem.swift`: normalized bounded feed item and stable identity.
- `Sources/Prism/Domain/Intelligence/NewsRelationship.swift`: deterministic exposure relationship evidence.
- `Sources/Prism/Domain/Intelligence/NewsSnapshot.swift`: atomic source-refresh result.
- `Sources/Prism/Domain/Intelligence/DailyBrief.swift`: facts-only brief and validated narrative models.
- `Sources/Prism/Services/Intelligence/NewsProvider.swift`: provider contracts and stable errors.
- `Sources/Prism/Services/Intelligence/SecureFeedURLPolicy.swift`: HTTPS/SSRF/redirect policy.
- `Sources/Prism/Services/Intelligence/RSSAtomParser.swift`: bounded XML-to-provider-entry parser.
- `Sources/Prism/Services/Intelligence/RSSAtomNewsProvider.swift`: conditional HTTP feed provider.
- `Sources/Prism/Services/Intelligence/OfficialNewsSources.swift`: reviewed built-in source catalog.
- `Sources/Prism/Services/Intelligence/NewsDeduplicator.swift`: stable three-layer deduplication.
- `Sources/Prism/Services/Intelligence/ExposureIndex.swift`: ledger-to-exposure projection.
- `Sources/Prism/Services/Intelligence/NewsRelationshipEngine.swift`: versioned rules and evidence.
- `Sources/Prism/Services/Intelligence/DailyBriefEngine.swift`: selection, diversity, coverage, digest.
- `Sources/Prism/Services/Intelligence/OllamaBriefProvider.swift`: loopback-only structured generation.
- `Sources/Prism/Services/Intelligence/BriefNarrativeValidator.swift`: schema, citation, metric and policy gates.
- `Sources/Prism/Services/Security/IntelligenceCacheKeyProvider.swift`: independent 32-byte Keychain key.
- `Sources/Prism/Stores/IntelligenceRepository.swift`: repository protocol and bounded persisted state.
- `Sources/Prism/Stores/EncryptedIntelligenceRepository.swift`: authenticated encryption, CAS, retention, reset.
- `Sources/Prism/Features/Intelligence/HoldingsIntelligenceController.swift`: lifecycle and latest-wins orchestration.
- `Sources/Prism/Features/Intelligence/IntelligencePresentation.swift`: state-to-UI presentation mapping.
- `Sources/Prism/Features/Intelligence/HoldingsIntelligenceView.swift`: overview, brief, filters and event list.
- `Sources/Prism/Features/Intelligence/NewsEventDetailView.swift`: evidence, license and original-link detail.
- `Sources/Prism/Features/Settings/IntelligenceSettingsView.swift`: sources, Ollama, retention and destructive reset.
- `Sources/Prism/App/AppBootstrap.swift`, `Sources/Prism/App/PrismApp.swift`, `Sources/Prism/Views/ContentView.swift`, `Sources/Prism/Views/SettingsView.swift`: dependency wiring and navigation.
- `Tests/PrismTests/Intelligence*Tests.swift`: focused model, parser, engine, storage, controller and presentation suites.
- `Tests/PrismTests/PhaseDIntelligenceBenchmarkTests.swift`: full-size Release gate.
- `docs/compliance/intelligence-sources.md`: source URLs, attribution, terms, review dates and release checklist.

### Task 1: Immutable intelligence domain models

**Files:**
- Create: `Sources/Prism/Domain/Intelligence/NewsSourceDescriptor.swift`
- Create: `Sources/Prism/Domain/Intelligence/NewsItem.swift`
- Create: `Sources/Prism/Domain/Intelligence/NewsRelationship.swift`
- Create: `Sources/Prism/Domain/Intelligence/NewsSnapshot.swift`
- Create: `Sources/Prism/Domain/Intelligence/DailyBrief.swift`
- Test: `Tests/PrismTests/IntelligenceDomainModelTests.swift`

- [x] **Step 1: Write validation and Codable-tamper tests**

```swift
@testable import Prism
import Foundation
import Testing

@Suite struct IntelligenceDomainModelTests {
    @Test func sourceRejectsNonHTTPSFeed() throws {
        #expect(throws: NewsSourceValidationError.invalidFeedURL) {
            try NewsSourceDescriptor(
                sourceID: "official.sec", displayName: "SEC",
                feedURL: #require(URL(string: "http://example.com/feed")),
                homepageURL: #require(URL(string: "https://www.sec.gov")),
                termsURL: #require(URL(string: "https://www.sec.gov/privacy.htm")),
                sourceKind: .officialBuiltIn, languages: ["en-US"],
                licenseID: "US-GOV-PUBLIC", permittedUse: .commercialDisplay,
                attributionText: "U.S. Securities and Exchange Commission",
                minimumRefreshSeconds: 3_600, maximumEntriesPerResponse: 100,
                isEnabled: true
            )
        }
    }

    @Test func itemIdentityIsStableAndFuturePublicationIsRejected() throws {
        let retrieved = Date(timeIntervalSince1970: 1_750_000_000)
        #expect(throws: NewsItemValidationError.publishedAfterRetrieval) {
            try NewsItem.make(
                sourceID: "official.sec", sourceItemID: "filing-1",
                canonicalURL: #require(URL(string: "https://www.sec.gov/a")),
                originalURL: #require(URL(string: "https://www.sec.gov/a?utm_source=x")),
                title: "Filing", excerpt: nil,
                publishedAt: retrieved.addingTimeInterval(1), updatedAt: nil,
                retrievedAt: retrieved, language: "en-US", authors: [],
                sourceName: "SEC", licenseID: "US-GOV-PUBLIC",
                permittedUse: .commercialDisplay,
                termsURL: #require(URL(string: "https://www.sec.gov/privacy.htm"))
            )
        }
    }

    @Test func decodedSnapshotRevalidatesCollectionBounds() throws {
        let oversized = Data(#"{"revision":0,"generatedAt":0,"sourceResults":[],"items":[],"deduplicationDecisions":[],"relationships":[],"ledgerRevision":0,"exposureDigest":"x","coverage":{},"failedSourceCount":0}"#.utf8)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(NewsSnapshot.self, from: oversized) }
    }
}
```

- [x] **Step 2: Run the focused suite and verify the missing types fail compilation**

Run: `swift test --filter IntelligenceDomainModelTests`

Expected: FAIL with `cannot find 'NewsSourceDescriptor' in scope`.

- [x] **Step 3: Implement validated immutable models with decoding through public initializers**

```swift
public enum NewsSourceKind: String, Codable, Sendable { case officialBuiltIn, userSupplied, licensedProvider }
public enum RelationshipKind: String, Codable, Sendable { case directHolding, assetCategory, currency, macroTopic }
public enum RelationshipStrength: Int, Codable, Comparable, Sendable {
    case contextual = 0, moderate = 1, strong = 2
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public struct NewsSourceDescriptor: Codable, Hashable, Sendable {
    public let sourceID: String
    public let displayName: String
    public let feedURL: URL
    public let homepageURL: URL
    public let termsURL: URL
    public let sourceKind: NewsSourceKind
    public let languages: [String]
    public let licenseID: String
    public let permittedUse: ExternalDataUse
    public let attributionText: String
    public let minimumRefreshSeconds: Int
    public let maximumEntriesPerResponse: Int
    public let isEnabled: Bool
}

public struct NewsItem: Codable, Hashable, Sendable {
    public let id: String
    public let sourceID: String
    public let sourceItemID: String?
    public let canonicalURL: URL
    public let originalURL: URL
    public let title: String
    public let excerpt: String?
    public let publishedAt: Date
    public let updatedAt: Date?
    public let retrievedAt: Date
    public let language: String?
    public let authors: [String]
    public let sourceName: String
    public let licenseID: String
    public let permittedUse: ExternalDataUse
    public let termsURL: URL
    public let contentFingerprint: String
}
```

Use SHA-256 over sorted, length-prefixed UTF-8 fields for `id`, `contentFingerprint`, snapshot input digests, and brief input digests. Enforce every byte/count/date bound from the approved design in both initializers and `init(from:)`.

- [x] **Step 4: Run model tests and the full suite**

Run: `swift test --filter IntelligenceDomainModelTests && swift test`

Expected: focused suite PASS; existing suites PASS.

- [x] **Step 5: Commit the model boundary**

```bash
git add Sources/Prism/Domain/Intelligence Tests/PrismTests/IntelligenceDomainModelTests.swift
git commit -m "feat: add validated intelligence models"
```

### Task 2: Safe RSS and Atom provider

**Files:**
- Create: `Sources/Prism/Services/Intelligence/NewsProvider.swift`
- Create: `Sources/Prism/Services/Intelligence/SecureFeedURLPolicy.swift`
- Create: `Sources/Prism/Services/Intelligence/RSSAtomParser.swift`
- Create: `Sources/Prism/Services/Intelligence/RSSAtomNewsProvider.swift`
- Test: `Tests/PrismTests/RSSAtomParserTests.swift`
- Test: `Tests/PrismTests/RSSAtomNewsProviderTests.swift`
- Test: `Tests/PrismTests/SecureFeedURLPolicyTests.swift`

- [x] **Step 1: Add fixtures and failing parser/security contract tests**

```swift
@Test func parsesAtomEntryIntoPureText() throws {
    let xml = Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom"><title>Official</title>
      <entry><id>n1</id><title><![CDATA[Policy <b>update</b>]]></title>
      <link rel="alternate" href="https://example.gov/n1"/>
      <updated>2026-07-10T08:00:00Z</updated><summary>Facts &amp; context</summary></entry>
    </feed>
    """.utf8)
    let entries = try RSSAtomParser().parse(xml, maximumEntries: 10)
    #expect(entries.count == 1)
    #expect(entries[0].title == "Policy update")
    #expect(entries[0].excerpt == "Facts & context")
}

@Test func rejectsDTDAndPrivateTargets() throws {
    #expect(throws: FeedParsingError.forbiddenDTD) {
        try RSSAtomParser().parse(Data("<!DOCTYPE x><rss/>".utf8), maximumEntries: 10)
    }
    #expect(throws: SecureFeedURLPolicyError.forbiddenHost) {
        try SecureFeedURLPolicy.validateSyntacticURL(#require(URL(string: "https://127.0.0.1/feed")))
    }
}
```

- [x] **Step 2: Verify the parser/security tests fail**

Run: `swift test --filter RSSAtomParserTests && swift test --filter SecureFeedURLPolicyTests`

Expected: FAIL because parser and URL policy are absent.

- [x] **Step 3: Implement bounded parser, request/response contracts, and conditional provider**

```swift
public struct NewsProviderRequest: Sendable {
    public let source: NewsSourceDescriptor
    public let conditionalState: NewsConditionalState?
    public let cutoff: Date
    public let maximumEntries: Int
}

public protocol NewsProvider: Sendable {
    func fetch(_ request: NewsProviderRequest) async throws -> NewsProviderResponse
}

public enum NewsProviderError: Error, Equatable, Sendable {
    case timeout, unauthorized, licenseNotPermitted, malformedResponse
    case unsupportedFormat, responseTooLarge, redirectNotPermitted
    case cancelled, transportUnavailable, serviceUnavailable
    case rateLimited(retryAfter: Date?)
}
```

Configure `XMLParser.shouldResolveExternalEntities = false`; pre-scan and reject `<!DOCTYPE`/`<!ENTITY`; count depth, elements, attributes and accumulated UTF-8 bytes in delegate callbacks; remove tags, controls and bidi overrides before model construction. Require HTTPS, no user-info, default port, no IP literal/local suffix, and inject a resolver abstraction that rejects any loopback/private/link-local/reserved result before each request. Send `If-None-Match` and `If-Modified-Since`; map 304/401/403/429/5xx and transport errors to stable cases.

- [x] **Step 4: Add provider tests for 304, Retry-After, cross-origin redirect, limits, cancellation and malformed XML**

Run: `swift test --filter RSSAtom && swift test --filter SecureFeedURLPolicyTests`

Expected: PASS with at least one assertion for every stable provider error and every parser limit.

- [x] **Step 5: Commit the safe feed boundary**

```bash
git add Sources/Prism/Services/Intelligence Tests/PrismTests/RSSAtomParserTests.swift Tests/PrismTests/RSSAtomNewsProviderTests.swift Tests/PrismTests/SecureFeedURLPolicyTests.swift
git commit -m "feat: add safe rss and atom provider"
```

### Task 3: Independently encrypted intelligence repository

**Files:**
- Create: `Sources/Prism/Services/Security/IntelligenceCacheKeyProvider.swift`
- Create: `Sources/Prism/Stores/IntelligenceRepository.swift`
- Create: `Sources/Prism/Stores/EncryptedIntelligenceRepository.swift`
- Test: `Tests/PrismTests/IntelligenceCacheKeyProviderTests.swift`
- Test: `Tests/PrismTests/EncryptedIntelligenceRepositoryTests.swift`

- [x] **Step 1: Write failing encryption, CAS, retention and corruption tests**

```swift
@Test func ciphertextHidesTitlesAndUsesIndependentKey() async throws {
    let url = temporaryDirectory.appendingPathComponent("intelligence-cache.enc")
    let repository = try EncryptedIntelligenceRepository.openForTesting(
        fileURL: url, keyProvider: FixedIntelligenceKeyProvider(byte: 7)
    )
    try await repository.save(.fixture(revision: 0, title: "Private filing"), expectedRevision: nil)
    let bytes = try Data(contentsOf: url)
    #expect(!String(decoding: bytes, as: UTF8.self).contains("Private filing"))
    #expect(throws: EncryptedIntelligenceRepositoryError.decryptionFailed) {
        _ = try await EncryptedIntelligenceRepository.openForTesting(
            fileURL: url, keyProvider: FixedIntelligenceKeyProvider(byte: 8)
        ).load()
    }
}
```

- [x] **Step 2: Verify repository tests fail**

Run: `swift test --filter EncryptedIntelligenceRepositoryTests`

Expected: FAIL because repository types are absent.

- [x] **Step 3: Implement bounded state, Keychain service, ChaChaPoly envelope and atomic writer**

```swift
public protocol IntelligenceRepository: Sendable {
    func load() async throws -> IntelligenceState?
    func save(_ state: IntelligenceState, expectedRevision: Int?) async throws
    func resetAfterCorruption() async throws
}

public struct IntelligenceState: Codable, Sendable {
    public let revision: Int
    public let sources: [NewsSourceDescriptor]
    public let snapshot: NewsSnapshot?
    public let briefs: [DailyBrief]
    public let conditionalStates: [String: NewsConditionalState]
}
```

Use magic `PrismIntelligence`, schema version 1 as authenticated associated data, a distinct `com.prism.intelligence-cache-key` Keychain service, 32 MiB ciphertext cap, `0700` directory, `0600` file, fsync + atomic rename, and revision transitions identical to the proven market-cache repository. Retention must preserve items referenced by retained briefs and refuse silent reset until a corruption error has been surfaced.

- [x] **Step 4: Run storage suites and inspect file permissions**

Run: `swift test --filter IntelligenceRepository && swift test --filter IntelligenceCacheKeyProviderTests`

Expected: PASS for tamper, wrong key, CAS race, write failure, size bounds, retention, surfaced-reset and `0600` permissions.

- [x] **Step 5: Commit encrypted persistence**

```bash
git add Sources/Prism/Services/Security/IntelligenceCacheKeyProvider.swift Sources/Prism/Stores/IntelligenceRepository.swift Sources/Prism/Stores/EncryptedIntelligenceRepository.swift Tests/PrismTests/IntelligenceCacheKeyProviderTests.swift Tests/PrismTests/EncryptedIntelligenceRepositoryTests.swift
git commit -m "feat: encrypt holdings intelligence state"
```

### Task 4: Deterministic deduplication and exposure index

**Files:**
- Create: `Sources/Prism/Services/Intelligence/NewsDeduplicator.swift`
- Create: `Sources/Prism/Services/Intelligence/ExposureIndex.swift`
- Test: `Tests/PrismTests/NewsDeduplicatorTests.swift`
- Test: `Tests/PrismTests/ExposureIndexTests.swift`

- [x] **Step 1: Write input-order, URL, source-ID and alias ambiguity tests**

```swift
@Test(arguments: [0, 1, 2, 3, 4])
func deduplicationIsStableAcrossShuffles(seed: Int) throws {
    let items = NewsItem.crossSourceDuplicateFixtures.shuffled(seed: seed)
    let result = try NewsDeduplicator().deduplicate(items)
    #expect(result.items.map(\.id) == NewsItem.expectedDeduplicatedIDs)
    #expect(result.decisions == NewsItem.expectedDeduplicationDecisions)
}

@Test func shortTickerNeverCreatesConfirmedAlias() throws {
    let index = try ExposureIndex(snapshot: .fixture(assetName: "Apple Savings", ticker: "A"))
    #expect(index.confirmedAliases["a"] == nil)
}
```

- [x] **Step 2: Run and verify missing engines fail**

Run: `swift test --filter NewsDeduplicatorTests && swift test --filter ExposureIndexTests`

Expected: FAIL because engines are absent.

- [x] **Step 3: Implement stable canonicalization and read-only ledger projection**

```swift
public struct DeduplicationResult: Sendable {
    public let items: [NewsItem]
    public let decisions: [DeduplicationDecision]
}

public struct ExposureRecord: Codable, Hashable, Sendable {
    public let assetID: UUID
    public let displayName: String
    public let normalizedConfirmedAliases: Set<String>
    public let categoryKey: String
    public let currencyCode: String
    public let instrumentIdentifier: InstrumentIdentifier?
    public let providerIdentifiers: [String: String]
}
```

Remove only `utm_*`, `gclid`, `fbclid`, default ports and fragments; keep identity-bearing query parameters. Apply source item ID, canonical URL, then NFC/case-folded title + 36-hour + homepage rules. Sort every set before hashing or output. Build the exposure index only from active assets and explicitly confirmed aliases/provider IDs.

- [x] **Step 4: Run deterministic tests repeatedly**

Run: `for i in {1..10}; do swift test --filter 'NewsDeduplicatorTests|ExposureIndexTests' || exit 1; done`

Expected: ten PASS runs with identical result digests.

- [x] **Step 5: Commit deterministic foundations**

```bash
git add Sources/Prism/Services/Intelligence/NewsDeduplicator.swift Sources/Prism/Services/Intelligence/ExposureIndex.swift Tests/PrismTests/NewsDeduplicatorTests.swift Tests/PrismTests/ExposureIndexTests.swift
git commit -m "feat: derive deterministic news exposure inputs"
```

### Task 5: Relationship engine and facts-only daily brief

**Files:**
- Create: `Sources/Prism/Services/Intelligence/NewsRelationshipEngine.swift`
- Create: `Sources/Prism/Services/Intelligence/DailyBriefEngine.swift`
- Test: `Tests/PrismTests/NewsRelationshipEngineTests.swift`
- Test: `Tests/PrismTests/DailyBriefEngineTests.swift`

- [x] **Step 1: Write golden relationship and diversity tests**

```swift
@Test func matchesOnlyVersionedEvidence() throws {
    let relationships = try NewsRelationshipEngine().relationships(
        for: NewsItem.secFiling(cik: "0000320193"),
        exposures: .appleFixture
    )
    #expect(relationships == [.directHolding(assetID: ExposureIndex.appleID, evidence: "cik:0000320193", ruleID: "direct.provider-id", ruleVersion: 1)])
}

@Test func briefIsRelevantBoundedAndDiverse() throws {
    let brief = try DailyBriefEngine().makeBrief(
        date: try FinancialDate(year: 2026, month: 7, day: 11),
        timeZoneID: "Asia/Shanghai", ledgerRevision: 4,
        snapshot: .twentyFiveRelevantItemsFixture
    )
    #expect(brief.selectedItemIDs.count == 20)
    #expect(brief.facts.allSatisfy { !$0.relationshipIDs.isEmpty })
    #expect(brief.facts.filter { $0.sourceID == "official.sec" }.count <= 10)
}
```

- [x] **Step 2: Verify engine tests fail**

Run: `swift test --filter 'NewsRelationshipEngineTests|DailyBriefEngineTests'`

Expected: FAIL because engines are absent.

- [x] **Step 3: Implement four relationship rules and stable brief selection**

```swift
public struct NewsRelationshipEngine: Sendable {
    public static let ruleVersion = 1
    public func relationships(for item: NewsItem, exposures: ExposureIndex) throws -> [NewsRelationship]
}

public struct DailyBriefEngine: Sendable {
    public static let ruleVersion = 1
    public static let maximumItems = 20
    public func makeBrief(
        date: FinancialDate, timeZoneID: String, ledgerRevision: Int,
        snapshot: NewsSnapshot
    ) throws -> DailyBrief
}
```

Rank by strength, direct-holding flag, publication descending, source ID and item ID. Enforce source share <= 50% and direct-holding cap <= 5 while filling, then expose skipped relevant items separately. Compute coverage and gaps without AI; never derive a price direction or action.

- [x] **Step 4: Run engine and full suites**

Run: `swift test --filter 'NewsRelationshipEngineTests|DailyBriefEngineTests' && swift test`

Expected: focused and full suites PASS.

- [x] **Step 5: Commit facts-only intelligence**

```bash
git add Sources/Prism/Services/Intelligence/NewsRelationshipEngine.swift Sources/Prism/Services/Intelligence/DailyBriefEngine.swift Tests/PrismTests/NewsRelationshipEngineTests.swift Tests/PrismTests/DailyBriefEngineTests.swift
git commit -m "feat: generate holdings relevant daily briefs"
```

### Task 6: Official source catalog and compliance evidence

**Files:**
- Create: `Sources/Prism/Services/Intelligence/OfficialNewsSources.swift`
- Create: `docs/compliance/intelligence-sources.md`
- Test: `Tests/PrismTests/OfficialNewsSourcesTests.swift`

- [x] **Step 1: Write catalog validation tests**

```swift
@Test func everyBuiltInSourceHasReviewableCommercialMetadata() throws {
    for source in OfficialNewsSources.all {
        #expect(source.sourceKind == .officialBuiltIn)
        #expect(source.permittedUse == .commercialDisplay)
        #expect(!source.attributionText.isEmpty)
        #expect(source.feedURL.scheme == "https")
        #expect(source.minimumRefreshSeconds >= 900)
    }
}
```

- [x] **Step 2: Verify catalog test fails**

Run: `swift test --filter OfficialNewsSourcesTests`

Expected: FAIL because the catalog is absent.

- [x] **Step 3: Add reviewed SEC, Federal Reserve, ECB and HKMA descriptors**

```swift
public enum OfficialNewsSources {
    public static let all: [NewsSourceDescriptor] = [
        make(
            id: "official.sec.press-releases", name: "SEC Press Releases",
            feed: "https://www.sec.gov/news/pressreleases.rss",
            home: "https://www.sec.gov/newsroom/press-releases",
            terms: "https://www.sec.gov/about/privacy-information",
            language: "en-US", attribution: "U.S. Securities and Exchange Commission"
        ),
        make(
            id: "official.federal-reserve.press-all", name: "Federal Reserve Press Releases",
            feed: "https://www.federalreserve.gov/feeds/press_all.xml",
            home: "https://www.federalreserve.gov/newsevents/pressreleases.htm",
            terms: "https://www.federalreserve.gov/aboutthefed/website-linking-policies.htm",
            language: "en-US", attribution: "Board of Governors of the Federal Reserve System"
        ),
        make(
            id: "official.ecb.press", name: "ECB Press Releases",
            feed: "https://www.ecb.europa.eu/rss/press.html",
            home: "https://www.ecb.europa.eu/press/html/index.en.html",
            terms: "https://www.ecb.europa.eu/services/disclaimer/html/index.en.html",
            language: "en", attribution: "European Central Bank"
        ),
        make(
            id: "official.hkma.press-releases", name: "HKMA Press Releases",
            feed: "https://www.hkma.gov.hk/eng/other-information/rss/rss_press-release.xml",
            home: "https://www.hkma.gov.hk/eng/news-and-media/press-releases/",
            terms: "https://www.hkma.gov.hk/eng/other-information/terms-and-conditions-of-use/",
            language: "en-HK", attribution: "Hong Kong Monetary Authority"
        )
    ]

    private static func make(
        id: String, name: String, feed: String, home: String, terms: String,
        language: String, attribution: String
    ) -> NewsSourceDescriptor {
        try! NewsSourceDescriptor(
            sourceID: id, displayName: name, feedURL: URL(string: feed)!,
            homepageURL: URL(string: home)!, termsURL: URL(string: terms)!,
            sourceKind: .officialBuiltIn, languages: [language],
            licenseID: "OFFICIAL-SOURCE-TERMS-REVIEWED-2026-07-11",
            permittedUse: .commercialDisplay, attributionText: attribution,
            minimumRefreshSeconds: 21_600, maximumEntriesPerResponse: 500,
            isEnabled: true
        )
    }
}
```

Before enabling each descriptor, make one conditional GET using the source-specific Prism User-Agent, confirm the response is RSS/Atom and re-read its official terms. In `docs/compliance/intelligence-sources.md`, record each URL, owner, permitted stored fields, attribution, request policy, terms URL, review date `2026-07-11`, and a release-day recheck checkbox. If a feed URL has moved, update it only to a machine-readable URL linked by the same official host. If current official terms do not support commercial display, set `permittedUse` to a non-display use and keep the source disabled.

- [x] **Step 4: Test catalog and perform live contract checks behind an opt-in environment variable**

Run: `swift test --filter OfficialNewsSourcesTests`

Expected: PASS without network; `PRISM_LIVE_PROVIDER_TESTS=1 swift test --filter OfficialNewsSourcesLiveTests` is separately documented for release review.

- [x] **Step 5: Commit source catalog and compliance record**

```bash
git add Sources/Prism/Services/Intelligence/OfficialNewsSources.swift Tests/PrismTests/OfficialNewsSourcesTests.swift docs/compliance/intelligence-sources.md
git commit -m "feat: add reviewed official intelligence sources"
```

### Task 7: Loopback-only Ollama and narrative gates

**Files:**
- Modify: `Sources/Prism/Domain/Intelligence/DailyBrief.swift`
- Create: `Sources/Prism/Services/Intelligence/OllamaBriefProvider.swift`
- Create: `Sources/Prism/Services/Intelligence/BriefNarrativeValidator.swift`
- Test: `Tests/PrismTests/OllamaBriefProviderTests.swift`
- Test: `Tests/PrismTests/BriefNarrativeValidatorTests.swift`

- [x] **Step 1: Write endpoint, schema, citation and prohibited-advice tests**

```swift
@Test func rejectsLANAndAllowsLoopback() throws {
    #expect(throws: OllamaConfigurationError.nonLoopbackEndpoint) {
        _ = try OllamaConfiguration(endpoint: #require(URL(string: "http://192.168.1.8:11434")), model: "qwen3:8b")
    }
    _ = try OllamaConfiguration(endpoint: #require(URL(string: "http://127.0.0.1:11434")), model: "qwen3:8b")
}

@Test func rejectsInventedCitationAndSecurityRecommendation() throws {
    let output = OllamaNarrativeOutput.fixture(
        factCitation: "missing-item", inference: "Buy 100 shares tomorrow"
    )
    #expect(throws: BriefNarrativeValidationError.unknownCitation("missing-item")) {
        try BriefNarrativeValidator().validate(output, against: .fixture)
    }
}
```

- [x] **Step 2: Verify Ollama suites fail**

Run: `swift test --filter 'OllamaBriefProviderTests|BriefNarrativeValidatorTests'`

Expected: FAIL because provider and validator are absent.

- [x] **Step 3: Implement bounded structured generation and three independent gates**

```swift
public protocol BriefNarrativeProviding: Sendable {
    func generate(input: BriefAnalysisInput) async throws -> OllamaNarrativeOutput
}

public struct BriefNarrativeValidator: Sendable {
    public func validate(
        _ output: OllamaNarrativeOutput,
        against input: BriefAnalysisInput
    ) throws -> ValidatedBriefNarrative
}
```

Allow exactly `localhost`, `127.0.0.1`, and `[::1]` over HTTP. Encode at most 20 entries and 64 KiB sorted JSON; use versioned JSON schema and a 90-second timeout; reject non-JSON and oversized responses. Gate 1 validates schema and bounds, gate 2 resolves every citation/exposure/metric to input, gate 3 rejects buy/sell/position-size/target-price/guaranteed-return instructions in Chinese and English. Store only categorized diagnostics for rejected output and never call a cloud provider.

- [x] **Step 4: Run injection, cancellation and no-cloud-fallback tests**

Run: `swift test --filter 'OllamaBriefProviderTests|BriefNarrativeValidatorTests'`

Expected: PASS for prompt injection text, hallucinated IDs, unauthorized metrics, missing fields, timeout, cancellation, response cap and prohibited advice.

- [x] **Step 5: Commit validated local explanations**

```bash
git add Sources/Prism/Services/Intelligence/OllamaBriefProvider.swift Sources/Prism/Services/Intelligence/BriefNarrativeValidator.swift Tests/PrismTests/OllamaBriefProviderTests.swift Tests/PrismTests/BriefNarrativeValidatorTests.swift
git commit -m "feat: validate local ollama brief narratives"
```

### Task 8: Refresh service and lifecycle controller

**Files:**
- Create: `Sources/Prism/Services/Intelligence/HoldingsIntelligenceService.swift`
- Create: `Sources/Prism/Features/Intelligence/HoldingsIntelligenceController.swift`
- Modify: `Sources/Prism/App/AppBootstrap.swift`
- Modify: `Sources/Prism/App/PrismApp.swift`
- Test: `Tests/PrismTests/HoldingsIntelligenceServiceTests.swift`
- Test: `Tests/PrismTests/HoldingsIntelligenceControllerTests.swift`
- Modify: `Tests/PrismTests/AppBootstrapTests.swift`

- [x] **Step 1: Write partial-success, coalescing, CAS and latest-wins tests**

```swift
@MainActor @Test func coalescesRefreshAndDiscardsOldConfiguration() async throws {
    let provider = ControllableNewsProvider()
    let controller = HoldingsIntelligenceController.fixture(provider: provider)
    async let first: Void = controller.refresh()
    async let second: Void = controller.refresh()
    await provider.waitForRequestCount(1)
    let replacement = controller.replaceSources([.federalReserveFixture])
    provider.resume(with: .secFixture)
    _ = await (first, second, replacement)
    #expect(provider.requestCount == 1)
    #expect(controller.snapshot?.items.contains(where: { $0.sourceID == "official.sec" }) == false)
}
```

- [x] **Step 2: Verify service/controller suites fail**

Run: `swift test --filter 'HoldingsIntelligenceServiceTests|HoldingsIntelligenceControllerTests'`

Expected: FAIL because orchestration types are absent.

- [x] **Step 3: Implement bounded concurrency, atomic publication and lifecycle scheduling**

```swift
@MainActor @Observable final class HoldingsIntelligenceController {
    private(set) var snapshot: NewsSnapshot?
    private(set) var latestBrief: DailyBrief?
    private(set) var isRefreshing = false
    private(set) var status: IntelligenceAvailability = .unavailable
    func refresh() async
    func generateNarrative() async
    func replaceSources(_ sources: [NewsSourceDescriptor]) async
    func startScheduling()
    func stopScheduling() async
}
```

Use a task group limited to four global and two per host, honor per-source minimum intervals and Retry-After, retain successful source data on partial failure, and save via CAS before MainActor publication. Coalesce identical refreshes, generation-token every source change, cancel and await provider/Ollama work on inactive, and mark relationships obsolete immediately when ledger revision changes.

- [x] **Step 4: Wire bootstrap without granting providers repository access**

Run: `swift test --filter 'HoldingsIntelligence|AppBootstrapTests' && swift test`

Expected: focused and full suites PASS; bootstrap failure surfaces a user-facing intelligence error while ledger and market data remain usable.

- [x] **Step 5: Commit runtime orchestration**

```bash
git add Sources/Prism/Services/Intelligence/HoldingsIntelligenceService.swift Sources/Prism/Features/Intelligence/HoldingsIntelligenceController.swift Sources/Prism/App/AppBootstrap.swift Sources/Prism/App/PrismApp.swift Tests/PrismTests/HoldingsIntelligenceServiceTests.swift Tests/PrismTests/HoldingsIntelligenceControllerTests.swift Tests/PrismTests/AppBootstrapTests.swift
git commit -m "feat: orchestrate holdings intelligence refresh"
```

### Task 9: Polished holdings intelligence and settings UI

**Files:**
- Create: `Sources/Prism/Features/Intelligence/IntelligencePresentation.swift`
- Create: `Sources/Prism/Features/Intelligence/HoldingsIntelligenceView.swift`
- Create: `Sources/Prism/Features/Intelligence/NewsEventDetailView.swift`
- Create: `Sources/Prism/Features/Settings/IntelligenceSettingsView.swift`
- Modify: `Sources/Prism/Views/ContentView.swift`
- Modify: `Sources/Prism/Views/SettingsView.swift`
- Test: `Tests/PrismTests/IntelligencePresentationTests.swift`
- Test: `Tests/PrismTests/IntelligenceSettingsTests.swift`

- [x] **Step 1: Write presentation tests for every degraded state and semantic section**

```swift
@Test func separatesFactsOpinionsAndInferences() throws {
    let model = IntelligencePresentation.make(state: .validatedNarrativeFixture)
    #expect(model.briefSections.map(\.kind) == [.sourceFacts, .sourceOpinions, .localInferences])
    #expect(model.briefSections[2].accessibilityLabel.contains("本地模型推断"))
}

@Test func partialStateNamesFailedSourcesWithoutHidingFacts() throws {
    let model = IntelligencePresentation.make(state: .partialFixture)
    #expect(model.availability.title == "部分来源不可用")
    #expect(!model.eventCards.isEmpty)
    #expect(model.failedSources.map(\.sourceID) == ["official.hkma"])
}
```

- [x] **Step 2: Verify presentation tests fail**

Run: `swift test --filter 'IntelligencePresentationTests|IntelligenceSettingsTests'`

Expected: FAIL because presentation types are absent.

- [x] **Step 3: Implement the native three-layer workspace**

```swift
struct HoldingsIntelligenceView: View {
    let controller: HoldingsIntelligenceController
    @State private var selectedEventID: String?
    @State private var filter: IntelligenceFilter = .unread

    var body: some View {
        NavigationSplitView {
            IntelligenceEventList(controller: controller, selection: $selectedEventID, filter: $filter)
        } detail: {
            IntelligenceBriefAndDetail(controller: controller, selectedEventID: selectedEventID)
        }
    }
}
```

Build “今日与你有关” metrics and refresh actions, visually independent facts/opinions/inferences, bounded date-grouped related-event cards that state “为什么与你有关”, and a native detail view with relationship evidence, attribution and `Link` to the original. Use semantic materials/colors, keyboard selection, stable focus order and text+icon statuses. VoiceOver is out of scope. Keep primary actions visible at 980x640 and 1180x760.

- [x] **Step 4: Implement sources/Ollama/cache settings with safe destructive confirmation**

Add official/user groups, connection test before saving a custom HTTPS feed, status and terms links, loopback Ollama endpoint/model test, explicit no-cloud-fallback copy, retention controls and a confirmation dialog that clears only intelligence state. Wire `.intelligence` in `ContentView` to the new workspace while retaining market reliability status as a compact supporting section.

- [ ] **Step 5: Run tests, build and visually inspect both window sizes and appearances**

Run: `swift test && swift build -c release && ./script/build_and_run.sh --verify`

Expected: all tests PASS, Release build succeeds, process verification succeeds. Then inspect unlocked main and Settings windows at 980x640 and 1180x760 in light, dark and increased-contrast appearances; verify keyboard traversal and record screenshots/checks in the Phase D gate. VoiceOver is not an acceptance item.

- [x] **Step 6: Commit the commercial UI slice**

```bash
git add Sources/Prism/Features/Intelligence Sources/Prism/Features/Settings/IntelligenceSettingsView.swift Sources/Prism/Views/ContentView.swift Sources/Prism/Views/SettingsView.swift Tests/PrismTests/IntelligencePresentationTests.swift Tests/PrismTests/IntelligenceSettingsTests.swift
git commit -m "feat: add holdings intelligence workspace"
```

### Task 10: Phase D commercial release gate

**Files:**
- Create: `Tests/PrismTests/PhaseDIntelligenceBenchmarkTests.swift`
- Create: `docs/release/phase-d-intelligence-gate.md`
- Modify: `README.md`

- [x] **Step 1: Write the failing full-size Release benchmark**

```swift
@Suite(.serialized) struct PhaseDIntelligenceBenchmarkTests {
    @Test func tenThousandItemsFiftyThousandRelationshipsAndYearOfBriefsStayBounded() async throws {
        let fixture = try IntelligenceBenchmarkFixture(items: 10_000, relationships: 50_000, briefDays: 365)
        let result = try await IntelligenceBenchmarkRunner.run(fixture)
        #expect(result.refreshDuration < .seconds(2))
        #expect(result.briefDuration < .milliseconds(500))
        #expect(result.encryptedRoundTripDuration < .seconds(2))
        #expect(result.maximumResidentBytes < 512 * 1_024 * 1_024)
    }
}
```

- [x] **Step 2: Run the benchmark in Release and verify the initial gate failure**

Run: `./script/run_performance_gates.sh`

Expected: FAIL until fixture, runner and measured limits are implemented.

- [x] **Step 3: Implement deterministic fixture/runner and document measured evidence**

Measure provider normalization, deduplication, relationship construction, brief generation, 32 MiB encrypted CAS save/load and maximum RSS. Use a fixed seed and dates, five cached Release runs, record median/max, hardware `Apple M4 / 48 GB`, macOS and Swift versions in `docs/release/phase-d-intelligence-gate.md`.

- [x] **Step 4: Run the complete commercial gate**

Run the commands separately: `swift test`, `./script/run_performance_gates.sh`, `swift build -c release`, and `git diff --check`.

Expected: all tests PASS, benchmark within documented limits, Release build succeeds, and diff check produces no output.

- [ ] **Step 5: Complete non-automated release evidence**

In `docs/release/phase-d-intelligence-gate.md`, check off official-source terms review, absence of hard-coded secrets/scraping/cloud fallback, unlocked-window visual QA, keyboard QA, corruption recovery, offline/partial/stale behavior, and independent review with no Critical or Important findings. VoiceOver is out of scope. Leave any item unchecked unless directly observed.

- [x] **Step 6: Update product documentation and commit the gate**

```bash
git add Tests/PrismTests/PhaseDIntelligenceBenchmarkTests.swift docs/release/phase-d-intelligence-gate.md README.md
git commit -m "test: add phase d intelligence release gate"
```

## Cross-plan invariants

- No bank or broker connection, automatic trading, specific-security recommendation, tax filing, or household collaboration.
- No web-page scraping, paid-wall bypass, generic news feed, LAN AI discovery, OpenAI fallback, or plaintext intelligence persistence.
- Providers never receive `AppStore`, ledger repository, market-cache key, intelligence-cache key, or ledger write access.
- UI never publishes a transient provider response or unvalidated model output; repository CAS success is the publication boundary.
- An unchecked visual, licensing, accessibility or benchmark gate remains incomplete and must not be described as commercially releasable.
