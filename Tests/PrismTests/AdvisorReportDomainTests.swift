import CryptoKit
import Foundation
import Testing
@testable import Prism

@Suite("Advisor report domain")
struct AdvisorReportDomainTests {
    @Test("catalog binds every trusted citation kind and digest")
    func catalogContract() throws {
        let input = try AdvisorTestSupport.input()
        let catalog = try AdvisorEvidenceCatalog(input: input)
        #expect(catalog.allowedMetricIDs == input.metrics.map(\.id))
        #expect(catalog.allowedAllocationIDs == input.allocations.map(\.id))
        #expect(catalog.allowedGoalIDs == input.goals.map(\.id))
        #expect(catalog.proposalTaskIDs == input.proposal?.tasks.map(\.id))
        let independentDigest = try independentCatalogDigest(catalog)
        #expect(catalog.integrityDigest == independentDigest)
        #expect(catalog.integrityDigest == "c142adf5faacad9e4245826d37dedea8353c8db73c7bfa69f8c81405732fe541")

        var root = try jsonObject(catalog)
        root["allowedAllocationIDs"] = ["allocation:stock"]
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(AdvisorEvidenceCatalog.self, from: JSONSerialization.data(withJSONObject: root))
        }
    }

    @Test("candidate is strict prose-free canonical and section compatible")
    func candidateContract() throws {
        let valid = try candidateObject()
        _ = try decodeCandidate(valid)
        for forbidden in ["text", "title", "description", "message", "symbol", "amount", "ratio", "order", "action", "officialNewsItemIDs", "id"] {
            var bad = valid; var conclusion = bad["conclusion"] as! [String: Any]
            conclusion[forbidden] = "forbidden"; bad["conclusion"] = conclusion
            #expect(throws: (any Error).self) { try decodeCandidate(bad) }
        }
        var wrong = valid
        wrong["risks"] = [statement("liquiditySupport", allocations: ["allocation:cash"])]
        #expect(throws: AdvisorReportError.self) { try decodeCandidate(wrong) }
        var duplicate = valid
        let value = statement("portfolioAdvantage", metrics: ["balance.netWorth"])
        duplicate["advantages"] = [value, value]
        #expect(throws: AdvisorReportError.self) { try decodeCandidate(duplicate) }
        var noncanonical = valid
        noncanonical["support"] = [
            statement("dataQualitySupport", metrics: ["quality.issueCount"]),
            statement("cashFlowSupport", metrics: ["cashflow.monthlyNet"])
        ]
        let normalized = try decodeCandidate(noncanonical)
        #expect(
            normalized.support.map(\.templateID)
                == [.cashFlowSupport, .dataQualitySupport]
        )
    }

    @Test("guarded report round trips by exact rerender and rejects replay")
    func roundTrip() throws {
        let input = try AdvisorTestSupport.input()
        let candidate = try decodeCandidate(candidateObject())
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try makeAudit(input)
        let report = try AdvisorReport.finalize(guarded: guarded, audit: audit)
        #expect(!(AdvisorReport.self is any Decodable.Type))
        #expect(report.id == "advisor:\(input.canonicalDigest)")
        #expect(report.rendererVersion == 6)
        #expect(report.conclusion.officialNewsItemIDs.isEmpty)
        #expect(report.support.allSatisfy { $0.officialNewsItemIDs.isEmpty })
        #expect(try AdvisorReport.decode(from: JSONEncoder().encode(report), against: input, audit: audit) == report)

        let oldInput = try AdvisorTestSupport.input(includeProposal: false)
        #expect(throws: AdvisorReportError.self) {
            try AdvisorReport.decode(from: JSONEncoder().encode(report), against: oldInput, audit: makeAudit(oldInput))
        }
    }

    @Test("unknown allocation goal proposal and opaque news fail closed")
    func citationAuthorization() throws {
        let input = try AdvisorTestSupport.input()
        for mutation in [statement("overallBalance", goals: ["goal:forged"])] {
            var root = try candidateObject(); root["conclusion"] = mutation
            let candidate = try decodeCandidate(root)
            #expect(throws: AdvisorReportError.self) {
                try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
            }
        }
        var news = try candidateObject(); var conclusion = news["conclusion"] as! [String: Any]
        conclusion["officialNewsItemIDs"] = [AdvisorTestSupport.newsA]; news["conclusion"] = conclusion
        let newsCandidate = try decodeCandidate(news)
        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(candidate: newsCandidate, against: input)
        }
    }

    @Test("candidate bounds citations and canonical tuple ordering")
    func candidateBounds() throws {
        var root = try candidateObject(); var conclusion = root["conclusion"] as! [String: Any]
        conclusion["metricIDs"] = ["concentration.hhi", "balance.netWorth"]; root["conclusion"] = conclusion
        #expect(
            try decodeCandidate(root).conclusion.metricIDs
                == ["balance.netWorth", "concentration.hhi"]
        )
        root = try candidateObject(); conclusion = root["conclusion"] as! [String: Any]
        conclusion["metricIDs"] = Array(repeating: "balance.netWorth", count: 21); root["conclusion"] = conclusion
        #expect(throws: AdvisorReportError.self) { try decodeCandidate(root) }
    }

    @Test("confidence rejects negative zero nonfinite and ceiling overflow")
    func confidencePolicy() throws {
        let input = try AdvisorTestSupport.input()
        for value in [-0.0, -0.1] {
            var root = try candidateObject(); root["confidence"] = value
            #expect(throws: (any Error).self) { try decodeCandidate(root) }
        }
        var root = try candidateObject(); root["confidence"] = 0.500_001
        let candidate = try decodeCandidate(root)
        #expect(throws: AdvisorReportError.self) { try AdvisorCandidateValidator().validate(candidate: candidate, against: input) }
    }

    @Test("validator rejects a conclusion-only report with no actionable evidence")
    func conclusionOnlyReportIsUnusable() throws {
        let input = try AdvisorTestSupport.input()
        var root = try candidateObject()
        root["support"] = []
        root["confidence"] = 0.0
        let candidate = try decodeCandidate(root)

        #expect(throws: AdvisorReportError.self) {
            try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        }
    }

    @Test("audit accepts only exact OpenAI provider and separate bounded model identities")
    func auditPolicy() throws {
        let input = try AdvisorTestSupport.input()
        let generatedAt = Date(timeIntervalSince1970: 1_700_000_100)
        let audit = try AdvisorAuditMetadata(
            providerID: "openai.responses",
            requestModelID: "gpt-5.6-sol",
            responseModelID: "gpt-5.6-sol-2026-06-01",
            promptVersion: 1,
            generatedAt: generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
        #expect(audit.providerID == "openai.responses")
        #expect(audit.requestModelID == "gpt-5.6-sol")
        #expect(audit.responseModelID == "gpt-5.6-sol-2026-06-01")
        var legacyAudit = try jsonObject(audit)
        legacyAudit.removeValue(forKey: "generationSource")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyAudit)
        let decodedLegacy = try JSONDecoder().decode(
            AdvisorAuditMetadata.self,
            from: legacyData
        )
        #expect(decodedLegacy.generationSource == .providerResponse)

        for provider in ["cloud", "ollama.local", "openai.responses ", "OPENAI.RESPONSES"] {
            #expect(throws: AdvisorReportError.self) {
                try AdvisorAuditMetadata(providerID: provider, requestModelID: "gpt-5.6-sol",
                    responseModelID: "gpt-5.6-sol", promptVersion: 1, generatedAt: generatedAt,
                    validationStatus: .validated,
                    inputDigest: input.canonicalDigest)
            }
        }
        for (requestModelID, responseModelID) in [
            ("", "gpt-5.6-sol"), ("   ", "gpt-5.6-sol"),
            (" gpt-5.6-sol", "gpt-5.6-sol"),
            ("gpt-5.6-sol", "gpt-5.6-sol "),
            ("gpt-5.6-sol", ""), ("gpt-5.6-sol", "   "),
            (String(repeating: "m", count: 257), "gpt-5.6-sol"),
            ("gpt-5.6-sol", String(repeating: "m", count: 257))
        ] {
            #expect(throws: AdvisorReportError.self) {
                try AdvisorAuditMetadata(providerID: "openai.responses", requestModelID: requestModelID,
                    responseModelID: responseModelID, promptVersion: 1, generatedAt: generatedAt,
                    validationStatus: .validated, inputDigest: input.canonicalDigest)
            }
        }
    }

    @Test("persisted root nested and audit unknown keys fail closed")
    func persistedUnknownKeys() throws {
        let (input, audit, report) = try finalizedReport()
        var root = try jsonObject(report); root["surprise"] = true
        try expectPersistenceFailure(root, input: input, audit: audit)
        root = try jsonObject(report); var conclusion = root["conclusion"] as! [String: Any]
        conclusion["surprise"] = true; root["conclusion"] = conclusion
        try expectPersistenceFailure(root, input: input, audit: audit)
        root = try jsonObject(report); var storedAudit = root["audit"] as! [String: Any]
        storedAudit["surprise"] = true; root["audit"] = storedAudit
        try expectPersistenceFailure(root, input: input, audit: audit)
    }

    @Test("persisted derived identity revision catalog and audit fail closed")
    func persistedDerivedFields() throws {
        let (input, audit, report) = try finalizedReport()
        for mutation: (inout [String: Any]) -> Void in [
            { $0["id"] = "advisor:forged" }, { $0["sourceLedgerRevision"] = 8 },
            { root in var c = root["catalog"] as! [String: Any]; c["inputDigest"] = String(repeating: "c", count: 64); root["catalog"] = c },
            { root in var a = root["audit"] as! [String: Any]; a["inputDigest"] = String(repeating: "c", count: 64); root["audit"] = a }
        ] {
            var root = try jsonObject(report); mutation(&root)
            try expectPersistenceFailure(root, input: input, audit: audit)
        }
    }

    @Test("plans bind one trusted proposal and scenario binds configured stress")
    func planAndScenarioBindings() throws {
        let input = try AdvisorTestSupport.input()
        var root = try candidateObject()
        root["plans"] = [["templateID": "categoryPlanExplanation", "proposalTaskID": "proposal:\(String(repeating: "f", count: 64)):cash",
                           "metricIDs": ["balance.netWorth"], "allocationIDs": [], "goalIDs": []]]
        #expect(throws: AdvisorReportError.self) { try AdvisorCandidateValidator().validate(candidate: decodeCandidate(root), against: input) }
        root = try candidateObject()
        root["scenarios"] = [["templateID": "configuredStressInterpretation", "scenarioKind": "configuredStress",
                               "metricIDs": ["balance.netWorth"], "allocationIDs": [], "goalIDs": []]]
        #expect(throws: AdvisorReportError.self) { try AdvisorCandidateValidator().validate(candidate: decodeCandidate(root), against: input) }
    }

    @Test("catalog tamper cannot become an authorization root")
    func catalogTamper() throws {
        let (input, audit, report) = try finalizedReport()
        var root = try jsonObject(report); var catalog = root["catalog"] as! [String: Any]
        catalog["allowedMetricIDs"] = ["metric:forged"]; root["catalog"] = catalog
        try expectPersistenceFailure(root, input: input, audit: audit)
    }

    private func candidateObject() throws -> [String: Any] {
        let input = try AdvisorTestSupport.input()
        let plans = (input.proposal?.tasks ?? []).map { task in
            [
                "templateID": "categoryPlanExplanation",
                "proposalTaskID": task.id,
                "metricIDs": [],
                "allocationIDs": [
                    "allocation:\(task.category.rawValue)",
                ],
                "goalIDs": [],
            ] as [String: Any]
        }
        return ["schemaVersion": 1, "conclusion": statement("overallBalance", metrics: ["balance.netWorth"]),
         "support": [statement("liquiditySupport", allocations: ["allocation:cash"])],
         "counterevidence": [statement(
            "diversificationCounterevidence",
            allocations: ["allocation:cash"]
         )], "advantages": [], "risks": [], "dataGaps": [],
         "scenarios": [], "plans": plans,
         "triggers": [statement(
            "reviewTrigger",
            metrics: ["balance.netWorth"]
         )],
         "reviewConditions": [statement(
            "reviewCondition",
            metrics: ["balance.netWorth"]
         )], "confidence": 0.4]
    }
    private func statement(_ template: String, metrics: [String] = [], allocations: [String] = [], goals: [String] = []) -> [String: Any] {
        ["templateID": template, "metricIDs": metrics, "allocationIDs": allocations, "goalIDs": goals]
    }
    private func decodeCandidate(_ object: [String: Any]) throws -> AdvisorReportCandidate {
        try JSONDecoder().decode(AdvisorReportCandidate.self, from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
    }
    private func makeAudit(_ input: AdvisorAnalysisInput) throws -> AdvisorAuditMetadata {
        try AdvisorAuditMetadata(providerID: "openai.responses", requestModelID: "gpt-5.6-sol",
            responseModelID: "gpt-5.6-sol-2026-06-01", promptVersion: 1,
            generatedAt: Date(timeIntervalSince1970: 1_700_000_100), validationStatus: .validated,
            inputDigest: input.canonicalDigest)
    }
    private func finalizedReport() throws -> (AdvisorAnalysisInput, AdvisorAuditMetadata, AdvisorReport) {
        let input = try AdvisorTestSupport.input(); let audit = try makeAudit(input)
        let guarded = try AdvisorCandidateValidator().validate(candidate: decodeCandidate(candidateObject()), against: input)
        return (input, audit, try AdvisorReport.finalize(guarded: guarded, audit: audit))
    }
    private func expectPersistenceFailure(_ root: [String: Any], input: AdvisorAnalysisInput, audit: AdvisorAuditMetadata) throws {
        #expect(throws: (any Error).self) {
            try AdvisorReport.decode(from: JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]), against: input, audit: audit)
        }
    }
    private func jsonObject<T: Encodable>(_ value: T) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }
    private func independentCatalogDigest(_ catalog: AdvisorEvidenceCatalog) throws -> String {
        struct Payload: Encodable {
            let sourceLedgerRevision: Int; let formulaVersion: String; let allowedMetricIDs: [String]
            let allowedAllocationIDs: [String]; let allowedGoalIDs: [String]
            let officialNewsItemIDs: [String]; let proposalTaskIDs: [String]
            let inputDigest: String; let maximumAllowedConfidence: Double
        }
        let p = Payload(sourceLedgerRevision: catalog.sourceLedgerRevision, formulaVersion: catalog.formulaVersion,
            allowedMetricIDs: catalog.allowedMetricIDs, allowedAllocationIDs: catalog.allowedAllocationIDs,
            allowedGoalIDs: catalog.allowedGoalIDs, officialNewsItemIDs: catalog.officialNewsItemIDs,
            proposalTaskIDs: catalog.proposalTaskIDs, inputDigest: catalog.inputDigest,
            maximumAllowedConfidence: catalog.maximumAllowedConfidence)
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return SHA256.hash(data: try e.encode(p)).map { String(format: "%02x", $0) }.joined()
    }
}
