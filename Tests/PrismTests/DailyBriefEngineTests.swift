import Foundation
import Testing
@testable import Prism

@Suite("Facts-only daily brief engine")
struct DailyBriefEngineTests {
    private let now = Date(timeIntervalSince1970: 1_783_737_600)

    @Test("Selects only related items with stable source diversity")
    func boundedRelevantDiverseSelection() throws {
        let fixture = try snapshot(itemCountPerSource: 11)
        let engine = DailyBriefEngine()
        let brief = try engine.makeBrief(
            date: FinancialDate(year: 2026, month: 7, day: 11),
            timeZoneID: "Asia/Shanghai",
            snapshot: fixture,
            generatedAt: now
        )

        #expect(brief.selectedItemIDs.count == 20)
        #expect(brief.facts.count == 20)
        #expect(brief.facts.allSatisfy { !$0.relationshipIDs.isEmpty })
        #expect(brief.facts.filter { $0.sourceID == "source.a" }.count == 10)
        #expect(brief.facts.filter { $0.sourceID == "source.b" }.count == 10)
        #expect(brief.narrative == nil)
        #expect(brief.aiPromptVersion == nil)
    }

    @Test("Snapshot input order cannot change the brief")
    func inputOrderIndependence() throws {
        let fixture = try snapshot(itemCountPerSource: 3)
        let reversed = try NewsSnapshot(
            revision: fixture.revision,
            generatedAt: fixture.generatedAt,
            sourceResults: fixture.sourceResults.reversed(),
            items: fixture.items.reversed(),
            deduplicationDecisions: fixture.deduplicationDecisions.reversed(),
            relationships: fixture.relationships.reversed(),
            ledgerRevision: fixture.ledgerRevision,
            exposureDigest: fixture.exposureDigest
        )
        let engine = DailyBriefEngine()
        let first = try engine.makeBrief(
            date: FinancialDate(year: 2026, month: 7, day: 11),
            timeZoneID: "Asia/Shanghai", snapshot: fixture, generatedAt: now
        )
        let second = try engine.makeBrief(
            date: FinancialDate(year: 2026, month: 7, day: 11),
            timeZoneID: "Asia/Shanghai", snapshot: reversed, generatedAt: now
        )
        #expect(first == second)
    }

    @Test("Per-holding cap prevents one asset from dominating the brief")
    func directHoldingCap() throws {
        let fixture = try snapshot(itemCountPerSource: 6, directHolding: true)
        let brief = try DailyBriefEngine().makeBrief(
            date: FinancialDate(year: 2026, month: 7, day: 11),
            timeZoneID: "Asia/Shanghai", snapshot: fixture, generatedAt: now
        )
        #expect(brief.selectedItemIDs.count == 5)
    }

    private func snapshot(
        itemCountPerSource: Int,
        directHolding: Bool = false
    ) throws -> NewsSnapshot {
        var items: [NewsItem] = []
        var relationships: [NewsRelationship] = []
        for source in ["source.a", "source.b"] {
            for index in 0..<itemCountPerSource {
                let item = try NewsItem(
                    sourceID: source,
                    sourceItemID: "\(source)-\(index)",
                    canonicalURL: URL(string: "https://example.gov/\(source)/\(index)")!,
                    originalURL: URL(string: "https://example.gov/\(source)/\(index)")!,
                    title: "Event \(source) \(index)",
                    excerpt: "Official evidence",
                    publishedAt: now.addingTimeInterval(-TimeInterval(index * 60)),
                    updatedAt: nil,
                    retrievedAt: now,
                    language: "en-US",
                    authors: ["Official"],
                    sourceName: source,
                    licenseID: "official-public",
                    permittedUse: .commercialDisplay,
                    termsURL: URL(string: "https://example.gov/terms")!
                )
                items.append(item)
                relationships.append(try NewsRelationship(
                    newsItemID: item.id,
                    kind: directHolding ? .directHolding : .currency,
                    entityID: directHolding
                        ? "asset:00000000-0000-0000-0000-000000000001"
                        : "currency:USD",
                    strength: directHolding ? .strong : .moderate,
                    evidence: directHolding ? "confirmed-alias:asset" : "official-currency:USD",
                    ruleID: directHolding ? "direct.confirmed-alias" : "currency.official-source",
                    ruleVersion: 1
                ))
            }
        }
        return try NewsSnapshot(
            revision: 0,
            generatedAt: now,
            sourceResults: [
                try NewsSourceRefreshResult(
                    sourceID: "source.a", status: .success, retrievedAt: now,
                    itemCount: itemCountPerSource, errorCode: nil, retryAfter: nil
                ),
                try NewsSourceRefreshResult(
                    sourceID: "source.b", status: .success, retrievedAt: now,
                    itemCount: itemCountPerSource, errorCode: nil, retryAfter: nil
                )
            ],
            items: items,
            deduplicationDecisions: [],
            relationships: relationships,
            ledgerRevision: 4,
            exposureDigest: String(repeating: "a", count: 64)
        )
    }
}
