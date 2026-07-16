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
        #expect(model.eventCards[0].licenseID == fixture.item.licenseID)
        #expect(model.eventCards[0].permittedUse == fixture.item.permittedUse)
        #expect(
            model.eventCards[0].relationships[0].evidenceSummary
                == "Prism 根据官方来源目录在本地归类，并与当前持仓类别规则匹配。"
        )
        #expect(model.briefSections.first?.items.first?.text == fixture.item.title)
        #expect(model.briefSections.first?.kind.title == "来源事实")
        #expect(model.metrics.relatedEventCount == 1)
        #expect(model.metrics.exposureCount == 1)
        #expect(model.hasCompletedCoverageCheck)
    }

    @Test("Coverage state distinguishes a workspace that has not refreshed yet")
    func distinguishesPendingCoverageCheck() {
        let model = IntelligencePresentation.make(
            snapshot: nil,
            brief: nil,
            status: .unavailable,
            lastRefreshAt: nil,
            errorMessage: nil
        )

        #expect(!model.hasCompletedCoverageCheck)
        #expect(model.eventCards.isEmpty)
    }

    @Test("Relationship evidence is truthful, anonymous, and type specific")
    func relationshipEvidencePresentation() throws {
        let newsItemID = String(repeating: "a", count: 64)
        let assetID = "asset:2F4D6318-6E58-43A2-B1C5-7CA019C05E03"
        let privateAlias = "Private Holding Alias"
        let aliasRelationship = try NewsRelationship(
            newsItemID: newsItemID,
            kind: .directHolding,
            entityID: assetID,
            strength: .strong,
            evidence: "confirmed-alias:\(privateAlias)",
            ruleID: "direct.confirmed-alias",
            ruleVersion: 3
        )
        let currencyRelationship = try NewsRelationship(
            newsItemID: newsItemID,
            kind: .currency,
            entityID: "currency:USD",
            strength: .moderate,
            evidence: "official-currency:USD",
            ruleID: "currency.official-source",
            ruleVersion: 2
        )
        let macroRelationship = try NewsRelationship(
            newsItemID: newsItemID,
            kind: .macroTopic,
            entityID: "macro:interestRates",
            strength: .contextual,
            evidence: "official-topic:interestRates",
            ruleID: "macro.enabled-topic",
            ruleVersion: 4
        )

        let alias = IntelligenceRelationshipPresentation.make(aliasRelationship)
        let currency = IntelligenceRelationshipPresentation.make(currencyRelationship)
        let macro = IntelligenceRelationshipPresentation.make(macroRelationship)
        let aliasVisibleText = [
            alias.title,
            alias.strengthLabel,
            alias.anonymousExposure,
            alias.evidenceSummary,
            alias.ruleReference
        ].joined(separator: " ")

        #expect(alias.title == "直接持仓")
        #expect(alias.strengthLabel == "强关系")
        #expect(alias.anonymousExposure == "一项当前持仓（匿名）")
        #expect(alias.evidenceSummary == "来源名称与本地确认别名精确一致。")
        #expect(alias.ruleReference == "本地规则 direct.confirmed-alias · v3")
        #expect(!aliasVisibleText.contains(assetID))
        #expect(!aliasVisibleText.contains(privateAlias))

        #expect(currency.title == "币种暴露")
        #expect(currency.strengthLabel == "中等关系")
        #expect(currency.anonymousExposure == "币种：USD")
        #expect(
            currency.evidenceSummary
                == "Prism 根据官方来源目录在本地归类币种，并与当前持有或报告币种规则匹配。"
        )

        #expect(macro.title == "宏观主题")
        #expect(macro.strengthLabel == "背景关系")
        #expect(macro.anonymousExposure == "宏观主题：利率")
        #expect(
            macro.evidenceSummary
                == "Prism 根据官方来源目录在本地归类主题；该主题已启用，并与当前资产类别或币种规则相关。"
        )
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
