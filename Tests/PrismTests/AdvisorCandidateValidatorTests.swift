import Foundation
import Testing
@testable import Prism

@Suite("Advisor candidate validator")
struct AdvisorCandidateValidatorTests {
    @Test("only guarded candidate finalizes and binds exact input")
    func guardedFinalization() throws {
        let input = try AdvisorTestSupport.input()
        let candidate = try candidate(metricID: "balance.netWorth")
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: "openai.responses", requestModelID: "gpt-5.6-sol",
            responseModelID: "gpt-5.6-sol-2026-06-01", promptVersion: 1,
            generatedAt: Date(timeIntervalSince1970: 1_700_000_100),
            validationStatus: .validated, inputDigest: input.canonicalDigest
        )
        let report = try AdvisorReport.finalize(guarded: guarded, audit: audit)
        #expect(report.id == "advisor:\(input.canonicalDigest)")
        #expect(report.rendererVersion == AdvisorTemplateRenderer.currentVersion)
        #expect(report.conclusion.officialNewsItemIDs.isEmpty)

        let other = try AdvisorTestSupport.input(includeProposal: false)
        #expect(throws: AdvisorReportError.self) {
            try AdvisorReport.finalize(
                guarded: guarded,
                audit: AdvisorAuditMetadata(
                    providerID: "openai.responses", requestModelID: "gpt-5.6-sol",
                    responseModelID: "gpt-5.6-sol-2026-06-01", promptVersion: 1,
                    generatedAt: Date(timeIntervalSince1970: 1_700_000_100),
                    validationStatus: .validated, inputDigest: other.canonicalDigest
                )
            )
        }
    }

    @Test("validator rejects unknown old-input and confidence references")
    func validationFailures() throws {
        let input = try AdvisorTestSupport.input()
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(
                candidate: candidate(metricID: "metric:forged"), against: input
            )
        }
        let extra: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": ["templateID": "overallBalance", "metricIDs": ["balance.netWorth"], "allocationIDs": [], "goalIDs": []],
            "support": [["templateID": "liquiditySupport", "metricIDs": ["balance.netWorth"], "allocationIDs": ["allocation:cash"], "goalIDs": []]],
            "counterevidence": [], "advantages": [], "risks": [], "dataGaps": [], "scenarios": [], "plans": [],
            "triggers": [], "reviewConditions": [], "confidence": 0.4
        ]
        let extraCandidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self, from: JSONSerialization.data(withJSONObject: extra)
        )
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(candidate: extraCandidate, against: input)
        }
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(
                candidate: candidate(metricID: "balance.netWorth", confidence: 0.8), against: input
            )
        }
    }

    @Test("news templates bind only input News IDs and snapshot only cited local evidence")
    func newsCitationAndSnapshotBinding() throws {
        let newsA = try AdvisorTestSupport.newsFact(id: AdvisorTestSupport.newsA)
        let newsB = try AdvisorTestSupport.newsFact(
            id: AdvisorTestSupport.newsB,
            title: "Uncited official update"
        )
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            officialNewsFacts: [newsA, newsB]
        )
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": component("overallBalance", "balance.netWorth", newsIDs: []),
            "support": [component("newsSourceFact", nil, newsIDs: [newsA.newsItemID])],
            "counterevidence": [], "advantages": [], "risks": [], "dataGaps": [],
            "scenarios": [], "plans": [], "triggers": [], "reviewConditions": [],
            "confidence": 0.4,
        ]
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: "openai.responses",
            requestModelID: OpenAIAdvisorConfiguration.requestModelID,
            responseModelID: OpenAIAdvisorConfiguration.requestModelID,
            promptVersion: OpenAIAdvisorRequestFactory.promptVersion,
            generatedAt: input.generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
        let evidenceA = try evidence(newsA)
        let evidenceB = try evidence(newsB)
        let coverage = AdvisorNewsCoverage(
            status: .included,
            briefItemCount: 2,
            selectedCount: 2,
            permissionExcludedCount: 0,
            byteBudgetExcludedCount: 0,
            failedSourceCount: 0
        )
        let report = try AdvisorReport.finalize(
            guarded: guarded,
            audit: audit,
            labelSnapshot: .notRecorded,
            availableNewsEvidence: [evidenceB, evidenceA],
            newsCoverage: coverage
        )

        #expect(report.support[0].officialNewsItemIDs == [newsA.newsItemID])
        #expect(report.support[0].text.contains(newsA.title))
        #expect(!report.support[0].text.contains("资产关系"))
        #expect(report.newsEvidence == [evidenceA])
        #expect(report.newsCoverage == coverage)
        let restored = try AdvisorReport.decode(
            from: JSONEncoder().encode(report),
            against: input,
            audit: audit
        )
        #expect(restored == report)

        var unknown = object
        unknown["support"] = [component(
            "newsSourceFact",
            nil,
            newsIDs: [String(repeating: "c", count: 64)]
        )]
        let unknownCandidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: unknown, options: [.sortedKeys])
        )
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(candidate: unknownCandidate, against: input)
        }

        var mixedRelationship = object
        mixedRelationship["support"] = [component(
            "newsAssetRelationship",
            "balance.netWorth",
            newsIDs: [newsA.newsItemID]
        )]
        let mixedRelationshipCandidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: mixedRelationship, options: [.sortedKeys])
        )
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(
                candidate: mixedRelationshipCandidate,
                against: input
            )
        }

        #expect(throws: AdvisorReportError.self) {
            try AdvisorReport.finalize(
                guarded: guarded,
                audit: audit,
                labelSnapshot: .notRecorded,
                availableNewsEvidence: [],
                newsCoverage: coverage
            )
        }
    }

    @Test("maximum bounded news still renders every semantic layer within one statement")
    func maximumNewsRenderingIsBounded() throws {
        let relationships = try (0..<50).map { index in
            try AdvisorNewsRelationshipFact(
                kind: .assetCategory,
                strength: .moderate,
                anonymousExposureID: "category:fund:\(index)"
            )
        }
        let fact = try AdvisorOfficialNewsFact(
            newsItemID: AdvisorTestSupport.newsA,
            title: String(repeating: "T", count: 512),
            excerpt: String(repeating: "E", count: 1_024),
            sourceID: "official.example.releases",
            publishedAt: Date(timeIntervalSince1970: 1_783_737_600),
            relationships: relationships
        )
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            officialNewsFacts: [fact]
        )
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": component("overallBalance", "balance.netWorth"),
            "support": [
                component("newsAssetRelationship", nil, newsIDs: [fact.newsItemID]),
                component("newsSourceFact", nil, newsIDs: [fact.newsItemID]),
            ],
            "counterevidence": [],
            "advantages": [],
            "risks": [component(
                "newsScenarioInference",
                "balance.netWorth",
                newsIDs: [fact.newsItemID]
            )],
            "dataGaps": [], "scenarios": [], "plans": [], "triggers": [],
            "reviewConditions": [], "confidence": 0.4,
        ]
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let texts = guarded.rendered.support.map(\.text) + guarded.rendered.risks.map(\.text)
        #expect(texts.count == 3)
        #expect(texts.allSatisfy { $0.utf8.count <= 4_096 })
        #expect(texts[0].contains("资产类别 50 项"))
        #expect(!texts[1].contains("资产关系"))
        #expect(texts[2].contains("可能性"))
    }

    private func candidate(metricID: String, confidence: Double = 0.4) throws -> AdvisorReportCandidate {
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": component("overallBalance", metricID),
            "support": [], "counterevidence": [],
            "advantages": [component("portfolioAdvantage", metricID)], "risks": [],
            "dataGaps": [], "scenarios": [], "plans": [], "triggers": [],
            "reviewConditions": [], "confidence": confidence
        ]
        return try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
    }

    private func component(
        _ template: String,
        _ metric: String?,
        newsIDs: [String] = []
    ) -> [String: Any] {
        [
            "templateID": template,
            "metricIDs": metric.map { [$0] } ?? [],
            "allocationIDs": [],
            "goalIDs": [],
            "officialNewsItemIDs": newsIDs,
        ]
    }

    private func evidence(
        _ fact: AdvisorOfficialNewsFact
    ) throws -> AdvisorReportNewsEvidenceSnapshot {
        try AdvisorReportNewsEvidenceSnapshot(
            cloudFact: fact,
            sourceName: "Example Authority",
            originalURL: URL(string: "https://example.gov/releases/\(fact.newsItemID)")!,
            attributionText: "Source: Example Authority",
            licenseID: "EXAMPLE-OFFICIAL"
        )
    }
}
