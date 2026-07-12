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
            providerID: "openai.responses", requestModelID: "gpt-5.6-terra",
            responseModelID: "gpt-5.6-terra-2026-06-01", promptVersion: 1,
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
                    providerID: "openai.responses", requestModelID: "gpt-5.6-terra",
                    responseModelID: "gpt-5.6-terra-2026-06-01", promptVersion: 1,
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

    private func candidate(metricID: String, confidence: Double = 0.4) throws -> AdvisorReportCandidate {
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": component("overallBalance", metricID),
            "support": [], "counterevidence": [], "advantages": [], "risks": [],
            "dataGaps": [], "scenarios": [], "plans": [], "triggers": [],
            "reviewConditions": [], "confidence": confidence
        ]
        return try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
    }

    private func component(_ template: String, _ metric: String) -> [String: Any] {
        ["templateID": template, "metricIDs": [metric], "allocationIDs": [], "goalIDs": []]
    }
}
