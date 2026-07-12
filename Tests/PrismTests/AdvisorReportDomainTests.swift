import CryptoKit
import Foundation
import Testing
@testable import Prism

@Suite("Advisor report domain")
struct AdvisorReportDomainTests {
    private let metricA = "metric:a"
    private let metricB = "metric:b"
    private let newsA = String(repeating: "a", count: 64)
    private let newsB = String(repeating: "b", count: 64)
    private let fingerprint = String(repeating: "f", count: 64)

    @Test("complete validated report canonicalizes and round trips")
    func completeRoundTrip() throws {
        let input = try makeInput()
        let report = try makeReport(input: input)

        #expect(report.schemaVersion == 1)
        #expect(report.support.map(\.id) == ["support:a", "support:z"])
        #expect(report.conclusion.metricIDs == [metricA])
        #expect(report.conclusion.officialNewsItemIDs == [newsA])
        #expect(report.catalog.allowedMetricIDs == [metricA, metricB])
        #expect(report.catalog.officialNewsItemIDs == [newsA, newsB])
        #expect(report.catalog.proposalTaskIDs == ["proposal:\(fingerprint):cash"])
        #expect(report.catalog.inputDigest == input.canonicalDigest)
        #expect(report.catalog.sourceLedgerRevision == input.sourceLedgerRevision)
        #expect(report.catalog.formulaVersion == input.formulaVersion)
        #expect(report.audit.validationStatus == .validated)
        try report.validate(against: input)

        let encoded = try JSONEncoder().encode(report)
        let decoded = try AdvisorReport.decode(
            from: encoded, against: input, audit: report.audit
        )
        #expect(decoded == report)
    }

    @Test("wire decoding yields only an untrusted candidate until trusted validation")
    func candidateTrustBoundary() throws {
        #expect(!(AdvisorReport.self is any Decodable.Type))
        let input = try makeInput()
        let candidateData = try candidateJSON(
            conclusionMetricIDs: ["metric:forged"]
        )
        let candidate = try JSONDecoder().decode(AdvisorReportCandidate.self, from: candidateData)
        #expect(throws: AdvisorReportError.self) {
            try candidate.validate(
                against: input,
                audit: audit(digest: input.canonicalDigest)
            )
        }
    }

    @Test("candidate decoding is strict, bounded, canonical, and rejects claimed audit")
    func candidateStructuralBoundary() throws {
        let validData = try candidateJSON(conclusionMetricIDs: [metricA])
        let validObject = try #require(
            JSONSerialization.jsonObject(with: validData) as? [String: Any]
        )
        _ = try JSONDecoder().decode(AdvisorReportCandidate.self, from: validData)

        var claimedAudit = validObject
        claimedAudit["audit"] = ["validationStatus": "validated"]
        #expect(throws: (any Error).self) { try decodeCandidate(claimedAudit) }

        var noncanonical = validObject
        var reversed = noncanonical["support"] as! [[String: Any]]
        reversed.reverse()
        noncanonical["support"] = reversed
        #expect(throws: AdvisorReportError.self) { try decodeCandidate(noncanonical) }

        var oversized = validObject
        let one = try #require((oversized["advantages"] as? [[String: Any]])?.first)
        oversized["advantages"] = Array(repeating: one, count: 20) + [["poison": true]]
        do {
            _ = try decodeCandidate(oversized)
            Issue.record("expected candidate bound failure")
        } catch let error as AdvisorReportError {
            #expect(error == .invalidCollection("advantages"))
        }
    }

    @Test("trusted input rejects a self-consistent forged catalog and synchronized references")
    func trustedInputIsAuthorizationRoot() throws {
        let input = try makeInput()
        let report = try makeReport(input: input)
        var root = try jsonObject(report)
        var catalog = root["catalog"] as! [String: Any]
        catalog["allowedMetricIDs"] = [metricA, metricB, "metric:forged"]
        catalog["integrityDigest"] = try independentCatalogDigest(catalog)
        root["catalog"] = catalog
        var conclusion = root["conclusion"] as! [String: Any]
        conclusion["metricIDs"] = ["metric:forged"]
        root["conclusion"] = conclusion

        #expect(throws: AdvisorReportError.self) {
            try decode(root, against: input)
        }
    }

    @Test("catalog binds revision and formula to trusted input")
    func trustedRevisionAndFormula() throws {
        let input = try makeInput()
        let report = try makeReport(input: input)
        var revisionRoot = try jsonObject(report)
        var revisionCatalog = revisionRoot["catalog"] as! [String: Any]
        revisionCatalog["sourceLedgerRevision"] = 8
        revisionCatalog["integrityDigest"] = try independentCatalogDigest(revisionCatalog)
        revisionRoot["catalog"] = revisionCatalog
        revisionRoot["sourceLedgerRevision"] = 8
        #expect(throws: AdvisorReportError.self) { try decode(revisionRoot, against: input) }

        var formulaRoot = try jsonObject(report)
        var formulaCatalog = formulaRoot["catalog"] as! [String: Any]
        formulaCatalog["formulaVersion"] = "analysis-v2"
        formulaCatalog["integrityDigest"] = try independentCatalogDigest(formulaCatalog)
        formulaRoot["catalog"] = formulaCatalog
        #expect(throws: AdvisorReportError.self) { try decode(formulaRoot, against: input) }
    }

    @Test("catalog rejects negative zero and has an independent golden digest")
    func catalogDigestAndNegativeZero() throws {
        #expect(throws: AdvisorReportError.self) {
            try AdvisorEvidenceCatalog(input: makeInput(maximumAllowedConfidence: -0.0))
        }
        let catalog = try AdvisorEvidenceCatalog(input: makeInput())
        let object = try catalogJSONObject(catalog)
        let independentDigest = try independentCatalogDigest(object)
        #expect(catalog.integrityDigest == independentDigest)
        #expect(catalog.integrityDigest == "e1c85b669fb191a9bfd461f639135487c083ab13936e23875489306e64ae6d41")
    }

    @Test("statements require known, unique, nonempty evidence")
    func statementEvidence() throws {
        let input = try makeInput()
        #expect(throws: AdvisorReportError.self) {
            try makeReport(
                input: input,
                conclusion: try statement("conclusion", metrics: [], news: [])
            )
        }
        #expect(throws: AdvisorReportError.self) {
            try makeReport(
                input: input,
                conclusion: try statement("conclusion", metrics: ["metric:unknown"])
            )
        }
        #expect(throws: AdvisorReportError.self) {
            try makeReport(
                input: input,
                conclusion: try statement("conclusion", news: [String(repeating: "c", count: 64)])
            )
        }
        #expect(throws: AdvisorReportError.self) {
            _ = try statement("duplicate", metrics: [metricA, metricA])
        }
        #expect(throws: AdvisorReportError.self) {
            _ = try statement("too-many", metrics: (0...20).map { "metric:\($0)" })
        }
    }

    @Test("plans bind exactly one catalog proposal and disappear without proposals")
    func planEvidence() throws {
        let input = try makeInput()
        #expect(throws: AdvisorReportError.self) {
            try makeReport(
                input: input,
                plans: [try plan(proposalTaskID: "proposal:\(fingerprint):stock")]
            )
        }
        #expect(throws: AdvisorReportError.self) {
            try makeReport(
                input: input,
                plans: [try plan(metricIDs: ["metric:unknown"])]
            )
        }

        let noProposalInput = try makeInput(includeProposal: false)
        #expect(throws: AdvisorReportError.self) {
            try makeReport(input: noProposalInput, plans: [try plan()])
        }
        _ = try makeReport(input: noProposalInput, plans: [])
    }

    @Test("confidence cannot exceed the evidence ceiling")
    func confidenceCeiling() throws {
        let input = try makeInput(maximumAllowedConfidence: 0.4)
        #expect(throws: AdvisorReportError.self) {
            try makeReport(input: input, confidence: 0.400_000_1)
        }
        _ = try makeReport(input: input, confidence: 0.4)
        #expect(throws: AdvisorReportError.self) {
            try makeReport(input: input, confidence: .nan)
        }
    }

    @Test("audit accepts only local Ollama and validated metadata")
    func auditPolicy() throws {
        let digest = try makeInput().canonicalDigest
        for provider in ["cloud", "ollama.local ", "OLLAMA.LOCAL"] {
            #expect(throws: AdvisorReportError.self) {
                try audit(providerID: provider, digest: digest)
            }
        }
        for model in ["", "   ", "bad\nmodel", String(repeating: "m", count: 257)] {
            #expect(throws: AdvisorReportError.self) {
                try audit(modelID: model, digest: digest)
            }
        }
        #expect(throws: AdvisorReportError.self) { try audit(promptVersion: 0, digest: digest) }
        #expect(throws: AdvisorReportError.self) {
            try audit(generatedAt: Date(timeIntervalSinceReferenceDate: .infinity), digest: digest)
        }
        #expect(throws: AdvisorReportError.self) {
            try audit(digest: String(repeating: "x", count: 64))
        }
    }

    @Test("IDs, text, scenarios, and section sizes are bounded")
    func primitiveAndCollectionBounds() throws {
        _ = try statement(String(repeating: "i", count: 128), text: String(repeating: "界", count: 1_365))
        for id in ["", "bad id", "é", String(repeating: "i", count: 129)] {
            #expect(throws: AdvisorReportError.self) { try statement(id) }
        }
        for text in ["", "   ", "line\nbreak", "line\u{2028}break", String(repeating: "界", count: 1_366)] {
            #expect(throws: AdvisorReportError.self) { try statement("id", text: text) }
        }
        #expect(throws: AdvisorReportError.self) {
            try AdvisorScenarioInterpretation(
                id: "scenario:item",
                scenarioID: String(repeating: "s", count: 129),
                text: "情景解释",
                metricIDs: [metricA],
                officialNewsItemIDs: []
            )
        }

        let input = try makeInput()
        let entries = try (0...20).map { try statement("item:\($0)") }
        #expect(throws: AdvisorReportError.self) {
            try makeReport(input: input, advantages: entries)
        }
    }

    @Test("duplicate item IDs and noncanonical decoded ordering fail closed")
    func duplicatesAndCanonicalOrdering() throws {
        let input = try makeInput()
        let duplicate = try statement("same")
        #expect(throws: AdvisorReportError.self) {
            try makeReport(input: input, support: [duplicate], risks: [duplicate])
        }
        let scenario = try AdvisorScenarioInterpretation(
            id: "scenario:a", scenarioID: "stress:duplicate", text: "解释 A",
            metricIDs: [metricA], officialNewsItemIDs: []
        )
        let duplicateScenario = try AdvisorScenarioInterpretation(
            id: "scenario:b", scenarioID: "stress:duplicate", text: "解释 B",
            metricIDs: [metricB], officialNewsItemIDs: []
        )
        #expect(throws: AdvisorReportError.self) {
            try makeCustomReport(
                input: input,
                scenarios: [scenario, duplicateScenario],
                plans: [try plan()]
            )
        }
        #expect(throws: AdvisorReportError.self) {
            try makeCustomReport(
                input: input,
                scenarios: [scenario],
                plans: [
                    try plan(),
                    try AdvisorPlanInterpretation(
                        id: "plan:cash:second", text: "重复提案解释",
                        proposalTaskID: "proposal:\(fingerprint):cash", metricIDs: []
                    )
                ]
            )
        }

        let pristine = try jsonObject(makeReport(input: input))
        try expectDecodeFailure(pristine) { root in
            var support = root["support"] as! [[String: Any]]
            support.reverse()
            root["support"] = support
        }
        try expectDecodeFailure(pristine) { root in
            var conclusion = root["conclusion"] as! [String: Any]
            conclusion["metricIDs"] = [metricB, metricA]
            root["conclusion"] = conclusion
        }
    }

    @Test("unknown root and nested keys fail closed")
    func unknownKeys() throws {
        let pristine = try jsonObject(makeReport(input: makeInput()))
        try expectDecodeFailure(pristine) { $0["surprise"] = true }
        try expectDecodeFailure(pristine) { root in
            var conclusion = root["conclusion"] as! [String: Any]
            conclusion["surprise"] = true
            root["conclusion"] = conclusion
        }
        try expectDecodeFailure(pristine) { root in
            var audit = root["audit"] as! [String: Any]
            audit["surprise"] = true
            root["audit"] = audit
        }
        try expectDecodeFailure(pristine) { root in
            var catalog = root["catalog"] as! [String: Any]
            catalog["surprise"] = true
            root["catalog"] = catalog
        }
    }

    @Test("schema, revision, audit digest, and catalog integrity revalidate on decode")
    func derivedAndRootValidation() throws {
        let pristine = try jsonObject(makeReport(input: makeInput()))
        try expectDecodeFailure(pristine) { $0["schemaVersion"] = 2 }
        try expectDecodeFailure(pristine) { $0["sourceLedgerRevision"] = -1 }
        try expectDecodeFailure(pristine) { root in
            var audit = root["audit"] as! [String: Any]
            audit["inputDigest"] = String(repeating: "c", count: 64)
            root["audit"] = audit
        }
        try expectDecodeFailure(pristine) { root in
            var catalog = root["catalog"] as! [String: Any]
            catalog["inputDigest"] = String(repeating: "c", count: 64)
            root["catalog"] = catalog
        }
        try expectDecodeFailure(pristine) { root in
            var catalog = root["catalog"] as! [String: Any]
            catalog["allowedMetricIDs"] = [metricA, "metric:forged"]
            root["catalog"] = catalog
        }
    }

    @Test("bounded decode rejects limit plus one before decoding poison")
    func boundedDecodeStopsBeforePoison() throws {
        var root = try jsonObject(makeReport(input: makeInput()))
        let valid = try #require((root["advantages"] as? [[String: Any]])?.first)
        var oversized = Array(repeating: valid, count: 20)
        oversized.append(["poison": true])
        root["advantages"] = oversized

        let data = try JSONSerialization.data(withJSONObject: root, options: [.fragmentsAllowed])
        let input = try makeInput()
        do {
            _ = try AdvisorReport.decode(
                from: data, against: input,
                audit: audit(digest: input.canonicalDigest)
            )
            Issue.record("expected bounded decode failure")
        } catch let error as AdvisorReportError {
            #expect(error == .invalidCollection("advantages"))
        }
    }

    private func makeInput(
        includeProposal: Bool = true,
        maximumAllowedConfidence: Double = 0.8
    ) throws -> AdvisorAnalysisInput {
        let proposal = includeProposal ? try AdvisorProposalReference(
            fingerprint: fingerprint,
            sourceLedgerRevision: 7,
            formulaVersion: "analysis-v1",
            tasks: [try AdvisorProposalTaskReference(
                id: "proposal:\(fingerprint):cash",
                category: .cash,
                priority: .high
            )]
        ) : nil
        return try AdvisorAnalysisInput(
            sourceLedgerRevision: 7,
            formulaVersion: "analysis-v1",
            reportingCurrency: .cny,
            generatedAt: Date(timeIntervalSince1970: 1_700_000_000.123),
            metrics: [
                try AdvisorMetric(id: metricB, value: "2", unit: .count),
                try AdvisorMetric(id: metricA, value: "1", unit: .count)
            ],
            allocations: [], goals: [], dataGapIDs: [], proposal: proposal,
            officialNewsItemIDs: [newsB, newsA],
            maximumAllowedConfidence: maximumAllowedConfidence
        )
    }

    private func statement(
        _ id: String,
        text: String = "有证据的判断",
        metrics: [String]? = nil,
        news: [String] = []
    ) throws -> AdvisorCitedStatement {
        try AdvisorCitedStatement(
            id: id,
            text: text,
            metricIDs: metrics ?? [metricA],
            officialNewsItemIDs: news
        )
    }

    private func plan(
        proposalTaskID: String? = nil,
        metricIDs: [String] = []
    ) throws -> AdvisorPlanInterpretation {
        try AdvisorPlanInterpretation(
            id: "plan:cash",
            text: "复核现金类别提案",
            proposalTaskID: proposalTaskID ?? "proposal:\(fingerprint):cash",
            metricIDs: metricIDs
        )
    }

    private func audit(
        providerID: String = "ollama.local",
        modelID: String = "qwen3:14b",
        promptVersion: Int = 1,
        generatedAt: Date = Date(timeIntervalSince1970: 1_700_000_100),
        digest: String
    ) throws -> AdvisorAuditMetadata {
        try AdvisorAuditMetadata(
            providerID: providerID,
            modelID: modelID,
            promptVersion: promptVersion,
            generatedAt: generatedAt,
            validationStatus: .validated,
            inputDigest: digest
        )
    }

    private func makeReport(
        input: AdvisorAnalysisInput,
        conclusion: AdvisorCitedStatement? = nil,
        support: [AdvisorCitedStatement]? = nil,
        advantages: [AdvisorCitedStatement]? = nil,
        risks: [AdvisorCitedStatement] = [],
        plans: [AdvisorPlanInterpretation]? = nil,
        confidence: Double = 0.7
    ) throws -> AdvisorReport {
        let catalog = try AdvisorEvidenceCatalog(input: input)
        let conclusion = try conclusion ?? statement("conclusion", news: [newsA])
        let support = try support ?? [statement("support:z"), statement("support:a", metrics: [metricB])]
        let advantages = try advantages ?? [statement("advantage:a")]
        let plans = try plans ?? (catalog.proposalTaskIDs.isEmpty ? [] : [plan(metricIDs: [metricA])])
        return try AdvisorReport(
            id: "advisor:report:1",
            against: input,
            conclusion: conclusion,
            support: support,
            counterevidence: [try statement("counter:a", news: [newsB])],
            advantages: advantages,
            risks: risks,
            dataGaps: [try statement("gap:a")],
            scenarios: [try AdvisorScenarioInterpretation(
                id: "scenario:item:a", scenarioID: "stress:baseline", text: "压力情景解释",
                metricIDs: [metricA], officialNewsItemIDs: []
            )],
            plans: plans,
            triggers: [try statement("trigger:a")],
            reviewConditions: [try statement("review:a")],
            confidence: confidence,
            audit: audit(digest: input.canonicalDigest)
        )
    }

    private func makeCustomReport(
        input: AdvisorAnalysisInput,
        scenarios: [AdvisorScenarioInterpretation],
        plans: [AdvisorPlanInterpretation]
    ) throws -> AdvisorReport {
        try AdvisorReport(
            id: "advisor:report:custom", against: input,
            conclusion: statement("conclusion:custom"), support: [], counterevidence: [],
            advantages: [], risks: [], dataGaps: [], scenarios: scenarios, plans: plans,
            triggers: [], reviewConditions: [], confidence: 0.7,
            audit: audit(digest: input.canonicalDigest)
        )
    }

    private func jsonObject(_ report: AdvisorReport) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
    }

    private func catalogJSONObject(_ catalog: AdvisorEvidenceCatalog) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(catalog)) as? [String: Any])
    }

    private func candidateJSON(conclusionMetricIDs: [String]) throws -> Data {
        let input = try makeInput()
        let report = try makeReport(input: input)
        var object = try jsonObject(report)
        object.removeValue(forKey: "sourceLedgerRevision")
        object.removeValue(forKey: "catalog")
        object.removeValue(forKey: "audit")
        var conclusion = object["conclusion"] as! [String: Any]
        conclusion["metricIDs"] = conclusionMetricIDs
        object["conclusion"] = conclusion
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private func decode(
        _ object: [String: Any],
        against input: AdvisorAnalysisInput
    ) throws -> AdvisorReport {
        try AdvisorReport.decode(
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
            against: input,
            audit: audit(digest: input.canonicalDigest)
        )
    }

    private func decodeCandidate(_ object: [String: Any]) throws -> AdvisorReportCandidate {
        try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
    }

    private func independentCatalogDigest(_ object: [String: Any]) throws -> String {
        struct Payload: Encodable {
            let sourceLedgerRevision: Int
            let formulaVersion: String
            let allowedMetricIDs: [String]
            let officialNewsItemIDs: [String]
            let proposalTaskIDs: [String]
            let inputDigest: String
            let maximumAllowedConfidence: Double
        }
        let payload = Payload(
            sourceLedgerRevision: try #require(object["sourceLedgerRevision"] as? Int),
            formulaVersion: try #require(object["formulaVersion"] as? String),
            allowedMetricIDs: try #require(object["allowedMetricIDs"] as? [String]),
            officialNewsItemIDs: try #require(object["officialNewsItemIDs"] as? [String]),
            proposalTaskIDs: try #require(object["proposalTaskIDs"] as? [String]),
            inputDigest: try #require(object["inputDigest"] as? String),
            maximumAllowedConfidence: try #require(object["maximumAllowedConfidence"] as? Double)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(payload)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func expectDecodeFailure(
        _ pristine: [String: Any],
        mutate: (inout [String: Any]) -> Void
    ) throws {
        var object = pristine
        mutate(&object)
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let input = try makeInput()
        #expect(throws: (any Error).self) {
            try AdvisorReport.decode(
                from: data, against: input,
                audit: audit(digest: input.canonicalDigest)
            )
        }
    }
}
