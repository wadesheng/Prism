import Foundation
import Testing
@testable import Prism

@Suite("Holdings intelligence presentation")
struct IntelligencePresentationTests {
    @Test("Legacy narratives are never projected into the current facts-only presentation")
    func ignoresLegacyNarrative() throws {
        let fixture = try makeFixture(includeNarrative: true)
        let model = IntelligencePresentation.make(
            snapshot: fixture.snapshot,
            brief: fixture.brief,
            status: .partial,
            lastRefreshAt: fixture.now,
            errorMessage: nil
        )

        #expect(model.briefSections.map(\.kind) == [.sourceFacts])
        #expect(model.briefSections[0].items.map(\.text) == [fixture.item.title])
    }

    @Test("Partial availability names failed sources without hiding related events")
    func partialStateRetainsFacts() throws {
        let fixture = try makeFixture(includeNarrative: false)
        let model = IntelligencePresentation.make(
            snapshot: fixture.snapshot,
            brief: fixture.brief,
            status: .partial,
            lastRefreshAt: fixture.now,
            errorMessage: "部分来源失败"
        )

        #expect(model.availability.title == "部分来源不可用")
        #expect(model.failedSources.map(\.sourceID) == ["official.ecb.press"])
        #expect(model.eventCards.map(\.id) == [fixture.item.id])
        #expect(model.eventCards[0].reason.contains("现金"))
        #expect(model.briefSections.first?.items.first?.text == fixture.item.title)
        #expect(model.metrics.relatedEventCount == 1)
        #expect(model.metrics.exposureCount == 1)
    }

    private func makeFixture(includeNarrative: Bool) throws -> PresentationFixture {
        let now = Date(timeIntervalSince1970: 1_783_741_200)
        let item = try NewsItem(
            sourceID: OfficialNewsSources.secPress.sourceID,
            sourceItemID: "sec-1",
            canonicalURL: URL(string: "https://www.sec.gov/newsroom/press-releases/example")!,
            originalURL: URL(string: "https://www.sec.gov/newsroom/press-releases/example")!,
            title: "Official market structure update",
            excerpt: "The agency published an update.",
            publishedAt: now.addingTimeInterval(-300),
            updatedAt: nil,
            retrievedAt: now,
            language: "en-US",
            authors: [],
            sourceName: "SEC 新闻稿",
            licenseID: OfficialNewsSources.secPress.licenseID,
            permittedUse: .commercialDisplay,
            termsURL: OfficialNewsSources.secPress.termsURL
        )
        let relationship = try NewsRelationship(
            newsItemID: item.id,
            kind: .assetCategory,
            entityID: "category:cash",
            strength: .moderate,
            evidence: "official-category:cash",
            ruleID: "category.official-classification",
            ruleVersion: 1
        )
        let snapshot = try NewsSnapshot(
            revision: 3,
            generatedAt: now,
            sourceResults: [
                NewsSourceRefreshResult(
                    sourceID: OfficialNewsSources.secPress.sourceID,
                    status: .success, retrievedAt: now, itemCount: 1,
                    errorCode: nil, retryAfter: nil
                ),
                NewsSourceRefreshResult(
                    sourceID: OfficialNewsSources.ecbPress.sourceID,
                    status: .failed, retrievedAt: now, itemCount: 0,
                    errorCode: "timeout", retryAfter: nil
                )
            ],
            items: [item],
            deduplicationDecisions: [],
            relationships: [relationship],
            ledgerRevision: 2,
            exposureDigest: String(repeating: "e", count: 64)
        )
        let fact = try DailyBriefFact(
            newsItemID: item.id,
            relationshipIDs: [relationship.id],
            title: item.title,
            excerpt: item.excerpt,
            sourceID: item.sourceID,
            sourceName: item.sourceName,
            originalURL: item.originalURL,
            publishedAt: item.publishedAt
        )
        let narrative: ValidatedBriefNarrative?
        if includeNarrative {
            narrative = try ValidatedBriefNarrative(
                sourceReportedFacts: [],
                sourceOpinions: [NarrativeStatement(
                    text: "The source describes the update as risk-reducing.",
                    newsItemIDs: [item.id]
                )],
                inferences: [NarrativeInference(
                    text: "The update may affect cash-market plumbing.",
                    supportingNewsItemIDs: [item.id],
                    counterevidenceNewsItemIDs: [],
                    exposureIDs: ["category:cash"]
                )],
                advantages: [], risks: [], dataGaps: ["Single source"],
                confidence: Decimal(string: "0.5")!,
                maximumAllowedConfidence: Decimal(string: "0.6")!,
                modelID: "legacy-model", providerID: "legacy.provider",
                promptVersion: 1, generatedAt: now,
                allowedNewsItemIDs: [item.id],
                allowedExposureIDs: ["category:cash"]
            )
        } else {
            narrative = nil
        }
        let factsOnlyBrief = try DailyBrief(
            date: FinancialDate(year: 2026, month: 7, day: 11),
            timeZoneID: "Asia/Shanghai", revision: includeNarrative ? 1 : 0,
            ledgerRevision: snapshot.ledgerRevision,
            newsSnapshotRevision: snapshot.revision,
            inputDigest: String(repeating: "d", count: 64),
            selectedItemIDs: [item.id],
            relationshipIDs: [relationship.id],
            facts: [fact],
            sourceCoverage: BriefSourceCoverage(
                successfulSourceCount: 1, totalSourceCount: 2,
                failedSourceIDs: [OfficialNewsSources.ecbPress.sourceID],
                dataGaps: ["部分来源本次刷新失败"]
            ),
            generatedAt: now,
            briefRuleVersion: 1
        )
        let brief: DailyBrief
        if let narrative {
            var object = try #require(
                JSONSerialization.jsonObject(
                    with: JSONEncoder().encode(factsOnlyBrief)
                ) as? [String: Any]
            )
            object["narrative"] = try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(narrative)
            )
            object["aiPromptVersion"] = narrative.promptVersion
            brief = try JSONDecoder().decode(
                DailyBrief.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        } else {
            brief = factsOnlyBrief
        }
        return PresentationFixture(now: now, item: item, snapshot: snapshot, brief: brief)
    }
}

private struct PresentationFixture {
    let now: Date
    let item: NewsItem
    let snapshot: NewsSnapshot
    let brief: DailyBrief
}
