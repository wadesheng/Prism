import Darwin
import Foundation
import Testing
@testable import Prism

@Suite("Phase D holdings intelligence benchmark", .serialized)
struct PhaseDIntelligenceBenchmarkTests {
    @Test("10,000 items, 50,000 relationships and one year of briefs remain bounded")
    func maximumSupportedIntelligenceLoad() async throws {
#if DEBUG
        return
#else
        let fixture = try IntelligenceBenchmarkFixture(
            itemCount: 10_000,
            relationshipCount: 50_000,
            briefRevisionCount: 365
        )
        let result = try await IntelligenceBenchmarkRunner.run(fixture)

        if PerformanceAssertionGate.isEnabled {
            #expect(result.relationshipMaximumMilliseconds < 2_000)
            #expect(result.briefMaximumMilliseconds < 500)
            #expect(result.encryptedRoundTripMaximumMilliseconds < 2_000)
            #expect(result.coldLoadMilliseconds < 2_500)
            #expect(result.rssMaximumMilliseconds < 500)
            #expect(result.maximumResidentBytes < 512 * 1_024 * 1_024)
        }
#endif
    }
}

private struct IntelligenceBenchmarkFixture {
    let itemCount: Int
    let relationshipCount: Int
    let briefRevisionCount: Int
    let now: Date
    let sources: [NewsSourceDescriptor]
    let sourceResults: [NewsSourceRefreshResult]
    let providerEntries: [NewsProviderEntry]
    let items: [NewsItem]
    let classifications: [NewsClassificationEvidence]
    let exposures: ExposureIndex
    let rssData: Data

    init(itemCount: Int, relationshipCount: Int, briefRevisionCount: Int) throws {
        guard itemCount == 10_000,
              relationshipCount == 50_000,
              briefRevisionCount == 365 else {
            throw BenchmarkError.invalidFixture
        }
        self.itemCount = itemCount
        self.relationshipCount = relationshipCount
        self.briefRevisionCount = briefRevisionCount
        let referenceNow = Date(timeIntervalSince1970: 1_783_728_000)
        let resolvedSources = try (0..<20).map { index in
            try NewsSourceDescriptor(
                sourceID: String(format: "official.benchmark.%02d", index),
                displayName: "Benchmark Source \(index)",
                feedURL: URL(string: "https://example.gov/feed/\(index).xml")!,
                homepageURL: URL(string: "https://example.gov/source/\(index)")!,
                termsURL: URL(string: "https://example.gov/terms/\(index)")!,
                sourceKind: .officialBuiltIn,
                languages: ["en-US"],
                licenseID: "PHASE-D-COMMERCIAL-BENCHMARK",
                permittedUse: .commercialDisplay,
                attributionText: "Phase D benchmark source \(index)",
                minimumRefreshSeconds: 21_600,
                maximumEntriesPerResponse: 500,
                isEnabled: true
            )
        }
        let resolvedSourceResults = try resolvedSources.map { source in
            try NewsSourceRefreshResult(
                sourceID: source.sourceID,
                status: .success,
                retrievedAt: referenceNow,
                itemCount: 500,
                errorCode: nil,
                retryAfter: nil
            )
        }
        let resolvedProviderEntries = (0..<itemCount).map { index in
            NewsProviderEntry(
                sourceItemID: "item-\(index)",
                title: String(format: "Official intelligence item %05d", index),
                url: URL(string: "https://example.gov/news/\(index)")!,
                excerpt: "Bounded official evidence for deterministic Phase D benchmark item \(index).",
                publishedAt: referenceNow.addingTimeInterval(-Double(index + 1)),
                updatedAt: nil,
                authors: []
            )
        }
        let resolvedItems = try Self.normalizeProviderEntries(
            resolvedProviderEntries,
            sources: resolvedSources,
            retrievedAt: referenceNow
        )
        let resolvedClassifications = try resolvedItems.map { item in
            try NewsClassificationEvidence(
                newsItemID: item.id,
                entityNames: [],
                providerIdentifiers: [:],
                categoryKeys: [
                    AssetCategory.cash.rawValue,
                    AssetCategory.bond.rawValue,
                    AssetCategory.stock.rawValue
                ],
                currencyCodes: [Currency.cny.isoCode],
                macroTopics: [.interestRates]
            )
        }
        let assets = try [
            Self.benchmarkAsset(index: 1, category: .cash),
            Self.benchmarkAsset(index: 2, category: .bond),
            Self.benchmarkAsset(index: 3, category: .stock)
        ]
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(assets: assets),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: referenceNow),
            reportingCurrency: .cny,
            revision: 9,
            updatedAt: referenceNow
        )
        let resolvedExposures = try ExposureIndex(
            snapshot: ledger,
            confirmedMetadata: [],
            enabledMacroTopics: [.interestRates]
        )
        now = referenceNow
        sources = resolvedSources
        sourceResults = resolvedSourceResults
        providerEntries = resolvedProviderEntries
        items = resolvedItems
        classifications = resolvedClassifications
        exposures = resolvedExposures
        rssData = Self.makeRSS(entryCount: 500)
    }

    fileprivate static func normalizeProviderEntries(
        _ entries: [NewsProviderEntry],
        sources: [NewsSourceDescriptor],
        retrievedAt: Date
    ) throws -> [NewsItem] {
        try entries.enumerated().map { index, entry in
            let source = sources[index % sources.count]
            return try NewsItem(
                sourceID: source.sourceID,
                sourceItemID: entry.sourceItemID,
                canonicalURL: entry.url,
                originalURL: entry.url,
                title: entry.title,
                excerpt: entry.excerpt,
                publishedAt: entry.publishedAt,
                updatedAt: entry.updatedAt,
                retrievedAt: retrievedAt,
                language: "en-US",
                authors: entry.authors,
                sourceName: source.displayName,
                licenseID: source.licenseID,
                permittedUse: .commercialDisplay,
                termsURL: source.termsURL
            )
        }
    }

    private static func benchmarkAsset(
        index: Int,
        category: AssetCategory
    ) throws -> Asset {
        try Asset(
            id: UUID(uuidString: String(format: "74000000-0000-0000-0000-%012x", index))!,
            name: "Benchmark \(category.rawValue)",
            category: category,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
    }

    private static func makeRSS(entryCount: Int) -> Data {
        let date = "Fri, 10 Jul 2026 08:00:00 GMT"
        let entries = (0..<entryCount).map { index in
            """
            <item><guid>phase-d-\(index)</guid><title>Phase D item \(index)</title>
            <link>https://example.gov/rss/\(index)</link><pubDate>\(date)</pubDate>
            <description>Bounded official benchmark evidence \(index).</description></item>
            """
        }.joined()
        return Data("<rss><channel>\(entries)</channel></rss>".utf8)
    }
}

private struct IntelligenceBenchmarkResult {
    let relationshipMedianMilliseconds: Double
    let relationshipMaximumMilliseconds: Double
    let briefMedianMilliseconds: Double
    let briefMaximumMilliseconds: Double
    let encryptedRoundTripMedianMilliseconds: Double
    let encryptedRoundTripMaximumMilliseconds: Double
    let coldLoadMilliseconds: Double
    let rssMedianMilliseconds: Double
    let rssMaximumMilliseconds: Double
    let encryptedBytes: Int
    let maximumResidentBytes: Int
}

private enum IntelligenceBenchmarkRunner {
    static func run(
        _ fixture: IntelligenceBenchmarkFixture
    ) async throws -> IntelligenceBenchmarkResult {
        var relationshipTimes: [Double] = []
        var lastItems: [NewsItem] = []
        var lastDecisions: [DeduplicationDecision] = []
        var lastRelationships: [NewsRelationship] = []
        for _ in 0..<5 {
            let started = ContinuousClock.now
            let normalizedItems = try IntelligenceBenchmarkFixture.normalizeProviderEntries(
                fixture.providerEntries,
                sources: fixture.sources,
                retrievedAt: fixture.now
            )
            let deduplicated = try NewsDeduplicator().deduplicate(normalizedItems)
            let relationships = try NewsRelationshipEngine().relationships(
                for: deduplicated.items,
                classifications: fixture.classifications,
                exposures: fixture.exposures
            )
            _ = try NewsSnapshot(
                revision: 0,
                generatedAt: fixture.now,
                sourceResults: fixture.sourceResults,
                items: deduplicated.items,
                deduplicationDecisions: deduplicated.decisions,
                relationships: relationships,
                ledgerRevision: fixture.exposures.ledgerRevision,
                exposureDigest: fixture.exposures.digest
            )
            relationshipTimes.append(milliseconds(since: started))
            lastItems = deduplicated.items
            lastDecisions = deduplicated.decisions
            lastRelationships = relationships
        }
        guard lastItems.count == fixture.itemCount,
              lastRelationships.count == fixture.relationshipCount else {
            throw BenchmarkError.invalidFixture
        }
        let snapshot = try NewsSnapshot(
            revision: 0,
            generatedAt: fixture.now,
            sourceResults: fixture.sourceResults,
            items: lastItems,
            deduplicationDecisions: lastDecisions,
            relationships: lastRelationships,
            ledgerRevision: fixture.exposures.ledgerRevision,
            exposureDigest: fixture.exposures.digest
        )

        var briefTimes: [Double] = []
        var templateBrief: DailyBrief?
        for _ in 0..<5 {
            let started = ContinuousClock.now
            templateBrief = try DailyBriefEngine().makeBrief(
                date: FinancialDate(year: 2026, month: 7, day: 10),
                timeZoneID: "UTC",
                snapshot: snapshot,
                generatedAt: fixture.now
            )
            briefTimes.append(milliseconds(since: started))
        }
        let template = try #require(templateBrief)
        let briefs = try makeBriefRevisions(
            template: template,
            count: fixture.briefRevisionCount,
            generatedAt: fixture.now
        )

        var rssTimes: [Double] = []
        var parsedCount = 0
        for _ in 0..<5 {
            let started = ContinuousClock.now
            let parsed = try RSSAtomParser().parse(fixture.rssData, maximumEntries: 500)
            rssTimes.append(milliseconds(since: started))
            parsedCount = parsed.count
        }
        guard parsedCount == 500 else { throw BenchmarkError.invalidFixture }

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-phase-d-benchmark-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("intelligence-cache.enc")
        let repository = try await EncryptedIntelligenceRepository.open(
            fileURL: file,
            keyProvider: FixedIntelligenceCacheKeyProvider(
                key: Data(repeating: 0x74, count: 32)
            )
        )
        var encryptedTimes: [Double] = []
        var saveTimes: [Double] = []
        var loadTimes: [Double] = []
        var decodedItemCount = 0
        for run in 0..<5 {
            let state = try IntelligenceState(
                revision: run,
                updatedAt: fixture.now.addingTimeInterval(Double(run)),
                sources: fixture.sources,
                snapshot: snapshot,
                briefs: briefs,
                conditionalStates: [:]
            )
            let started = ContinuousClock.now
            let saveStarted = ContinuousClock.now
            try await repository.save(state, expectedRevision: run == 0 ? nil : run - 1)
            saveTimes.append(milliseconds(since: saveStarted))
            let loadStarted = ContinuousClock.now
            decodedItemCount = try #require(await repository.load()).snapshot?.items.count ?? 0
            loadTimes.append(milliseconds(since: loadStarted))
            encryptedTimes.append(milliseconds(since: started))
        }
        guard decodedItemCount == fixture.itemCount else { throw BenchmarkError.invalidFixture }
        let coldRepository = try await EncryptedIntelligenceRepository.open(
            fileURL: file,
            keyProvider: FixedIntelligenceCacheKeyProvider(
                key: Data(repeating: 0x74, count: 32)
            )
        )
        let coldLoadStarted = ContinuousClock.now
        let coldLoadedCount = try #require(await coldRepository.load()).snapshot?.items.count ?? 0
        let coldLoadMilliseconds = milliseconds(since: coldLoadStarted)
        guard coldLoadedCount == fixture.itemCount else { throw BenchmarkError.invalidFixture }
        let encryptedBytes = try #require(
            (FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue
        )
        let residentBytes = maximumResidentBytes()
        let relationship = summary(relationshipTimes)
        let brief = summary(briefTimes)
        let encrypted = summary(encryptedTimes)
        let save = summary(saveTimes)
        let load = summary(loadTimes)
        let rss = summary(rssTimes)
        print(
            "PHASE_D_INTELLIGENCE_BENCHMARK items=\(fixture.itemCount) "
                + "relationships=\(fixture.relationshipCount) briefs=\(fixture.briefRevisionCount) "
                + "rss_entries=500 runs=5 relationship_median_ms=\(format(relationship.median)) "
                + "relationship_max_ms=\(format(relationship.maximum)) "
                + "brief_median_ms=\(format(brief.median)) brief_max_ms=\(format(brief.maximum)) "
                + "encrypted_median_ms=\(format(encrypted.median)) "
                + "encrypted_max_ms=\(format(encrypted.maximum)) "
                + "save_median_ms=\(format(save.median)) save_max_ms=\(format(save.maximum)) "
                + "load_median_ms=\(format(load.median)) load_max_ms=\(format(load.maximum)) "
                + "cold_load_ms=\(format(coldLoadMilliseconds)) "
                + "rss_median_ms=\(format(rss.median)) rss_max_ms=\(format(rss.maximum)) "
                + "encrypted_bytes=\(encryptedBytes) max_resident_bytes=\(residentBytes)"
        )
        return IntelligenceBenchmarkResult(
            relationshipMedianMilliseconds: relationship.median,
            relationshipMaximumMilliseconds: relationship.maximum,
            briefMedianMilliseconds: brief.median,
            briefMaximumMilliseconds: brief.maximum,
            encryptedRoundTripMedianMilliseconds: encrypted.median,
            encryptedRoundTripMaximumMilliseconds: encrypted.maximum,
            coldLoadMilliseconds: coldLoadMilliseconds,
            rssMedianMilliseconds: rss.median,
            rssMaximumMilliseconds: rss.maximum,
            encryptedBytes: encryptedBytes,
            maximumResidentBytes: residentBytes
        )
    }

    private static func makeBriefRevisions(
        template: DailyBrief,
        count: Int,
        generatedAt: Date
    ) throws -> [DailyBrief] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return try (0..<count).map { offset in
            let date = calendar.date(byAdding: .day, value: -offset, to: generatedAt)!
            let components = calendar.dateComponents([.year, .month, .day], from: date)
            return try DailyBrief(
                date: FinancialDate(
                    year: components.year!, month: components.month!, day: components.day!
                ),
                timeZoneID: "UTC",
                revision: 0,
                ledgerRevision: template.ledgerRevision,
                newsSnapshotRevision: template.newsSnapshotRevision,
                inputDigest: String(format: "%064x", offset + 1),
                selectedItemIDs: template.selectedItemIDs,
                relationshipIDs: template.relationshipIDs,
                facts: template.facts,
                sourceCoverage: template.sourceCoverage,
                narrative: nil,
                generatedAt: generatedAt,
                briefRuleVersion: template.briefRuleVersion,
                aiPromptVersion: nil
            )
        }
    }

    private static func milliseconds(since started: ContinuousClock.Instant) -> Double {
        let elapsed = started.duration(to: .now)
        return Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
    }

    private static func summary(_ values: [Double]) -> (median: Double, maximum: Double) {
        let ordered = values.sorted()
        return (ordered[ordered.count / 2], ordered.last ?? 0)
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.3f", value)
    }

    private static func maximumResidentBytes() -> Int {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return Int.max }
        return Int(usage.ru_maxrss)
    }
}

private enum BenchmarkError: Error { case invalidFixture }
