import CryptoKit
import Foundation
import Testing
@testable import Prism

@Suite("Advisor analysis input")
struct AdvisorAnalysisInputTests {
    @Test("Cloud input reuses complete local analysis evidence for the same ledger revision")
    func reusesLocalAnalysisEvidence() throws {
        let ledger = try PreviewData.completeAnalysisSnapshot()
        let referenceDate = PreviewData.completeAnalysisReferenceDate
        let evidence = try PreviewData.completeAnalysisEvidence(
            snapshot: ledger,
            referenceDate: referenceDate
        )
        let state = AdvisorAnalysisEvidenceState()
        state.replace(
            evidence: evidence,
            ledgerRevision: ledger.revision,
            referenceDate: referenceDate
        )
        let input = try DefaultAdvisorAnalysisInputBuilder(
            analysisEvidenceState: state
        ).build(
            ledger: ledger,
            generatedAt: referenceDate.addingTimeInterval(60),
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let ids = Set(input.metrics.map(\.id))

        for required in [
            "return.timeWeighted", "return.moneyWeighted",
            "risk.volatility.annualized", "risk.drawdown.maximum",
            "risk.contribution.portfolioVolatility", "stress.baseline.netWorth",
            "account.active.count", "institution.active.count",
        ] {
            #expect(ids.contains(required))
        }
        #expect(input.dataGapIDs.isEmpty)
    }

    @Test("Cloud input rejects local evidence from a different ledger revision")
    func rejectsStaleLocalAnalysisEvidence() throws {
        let ledger = try PreviewData.completeAnalysisSnapshot()
        let referenceDate = PreviewData.completeAnalysisReferenceDate
        let state = AdvisorAnalysisEvidenceState()
        state.replace(
            evidence: try PreviewData.completeAnalysisEvidence(
                snapshot: ledger,
                referenceDate: referenceDate
            ),
            ledgerRevision: ledger.revision + 1,
            referenceDate: referenceDate
        )
        let input = try DefaultAdvisorAnalysisInputBuilder(
            analysisEvidenceState: state
        ).build(
            ledger: ledger,
            generatedAt: referenceDate.addingTimeInterval(60),
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let ids = Set(input.metrics.map(\.id))

        #expect(!ids.contains("return.timeWeighted"))
        #expect(!ids.contains("stress.baseline.netWorth"))
        #expect(input.dataGapIDs.contains("report.timeWeightedReturn.notProvided"))
        #expect(input.dataGapIDs.contains("report.stressTest.notProvided"))
    }

    @Test("Joint-news coverage becomes bounded data gaps and a stricter confidence ceiling")
    func newsCoverageConstraints() throws {
        let ledger = try PreviewData.sampleSnapshot()
        let generatedAt = Date(timeIntervalSince1970: 1_784_006_400)
        let fact = try AdvisorTestSupport.newsFact()
        let coverage = AdvisorNewsCoverage(
            status: .included,
            briefItemCount: 3,
            selectedCount: 1,
            permissionExcludedCount: 1,
            byteBudgetExcludedCount: 1,
            truncatedItemCount: 1,
            failedSourceCount: 1
        )

        let input = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: ledger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!,
            officialNewsFacts: [fact],
            newsCoverage: coverage
        )

        #expect(Set(input.dataGapIDs).isSuperset(of: [
            "news.selection.permissionExcluded",
            "news.selection.byteBudgetExcluded",
            "news.selection.textTruncated",
            "news.source.refreshFailed",
        ]))
        #expect(input.maximumAllowedConfidence <= 0.5)
    }

    @Test("Disclosure contract covers every encoded field path and approved metric identifier")
    func disclosureContractCoversWireSchema() throws {
        let input = try AdvisorTestSupport.input()
        let encoded = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any]
        )
        let actualPaths = recursiveFieldPaths(encoded)

        #expect(actualPaths.isSubset(of: AdvisorAnalysisInputDisclosure.fieldPathAllowlist))
        #expect(Set(input.metrics.map(\.id)).isSubset(of: AdvisorAnalysisInputDisclosure.metricIDs))
        #expect(AdvisorAnalysisInputDisclosure.valueDisclosure.contains("数值"))
        #expect(AdvisorAnalysisInputDisclosure.valueDisclosure.contains("枚举"))
        #expect(AdvisorAnalysisInputDisclosure.groups.flatMap(\.fieldPaths).contains("canonicalDigest"))
        #expect(AdvisorAnalysisInputDisclosure.groups.flatMap(\.fieldPaths).contains("proposal.tasks[].priority"))
    }

    @Test("Only the trusted builder constructs an encodable canonical root")
    func builderOnlyRoot() throws {
        #expect(!(AdvisorAnalysisInput.self is any Decodable.Type))
        let input = try AdvisorTestSupport.input()

        #expect(input.schemaVersion == 1)
        #expect(input.sourceLedgerRevision == 7)
        #expect(input.formulaVersion == DeterministicAnalysisReport.formulaVersion)
        #expect(input.reportingCurrency == .cny)
        #expect(input.metrics == input.metrics.sorted { $0.id < $1.id })
        #expect(input.allocations == input.allocations.sorted {
            $0.category.rawValue < $1.category.rawValue
        })
        #expect(input.allocations.map(\.id) == input.allocations.map { "allocation:\($0.category.rawValue)" })
        #expect(input.dataGapIDs == input.dataGapIDs.sorted())
        #expect(input.officialNewsItemIDs == [AdvisorTestSupport.newsA, AdvisorTestSupport.newsB])
        #expect(input.sentFieldNames == AdvisorAnalysisInput.versionOneSentFieldNames)
        #expect(Set(try jsonObject(input).keys) == Set(input.sentFieldNames))
        #expect(input.canonicalDigest.count == 64)
        #expect(input.canonicalDigest.allSatisfy { $0.isHexDigit && !$0.isUppercase })
    }

    @Test("Maximum confidence rejects negative zero and every invalid boundary")
    func confidenceValidation() throws {
        for invalid in [-0.0, -0.01, 0.81, Double.nan, Double.infinity] {
            #expect(throws: AdvisorInputError.invalidField("maximumAllowedConfidence")) {
                try AdvisorMaximumConfidenceValidator.validate(invalid)
            }
        }
        try AdvisorMaximumConfidenceValidator.validate(0.0)
        try AdvisorMaximumConfidenceValidator.validate(0.8)

        #expect(try AdvisorTestSupport.input().maximumAllowedConfidence == 0.5)
        #expect(try AdvisorTestSupport.input(
            includeProposal: false,
            degraded: true
        ).maximumAllowedConfidence == 0.35)
    }

    @Test("Stable IDs and bounded values enforce byte and character policy")
    func boundedPrimitiveStrings() throws {
        _ = try AdvisorMetric(
            id: String(repeating: "a", count: 128),
            value: String(repeating: "v", count: 128),
            unit: .text
        )
        for invalidID in ["", " has-space", "é", String(repeating: "a", count: 129)] {
            #expect(throws: AdvisorInputError.self) {
                try AdvisorMetric(id: invalidID, value: "1", unit: .count)
            }
        }
        for invalidValue in ["", "   ", String(repeating: "界", count: 43)] {
            #expect(throws: AdvisorInputError.self) {
                try AdvisorMetric(id: "metric:valid", value: invalidValue, unit: .text)
            }
        }
        for unsafeValue in ["line\nbreak", "line\u{2028}break", "line\u{2029}break"] {
            #expect(throws: AdvisorInputError.self) {
                try AdvisorMetric(id: "metric:valid", value: unsafeValue, unit: .text)
            }
        }
        #expect(throws: AdvisorInputError.self) {
            try AdvisorGoalFact(
                id: "goal:ok",
                kind: .custom,
                priority: .medium,
                targetDate: FinancialDate(year: 2030, month: 1, day: 1),
                fundingGap: "\u{0001}",
                suggestedMonthlyContribution: nil,
                planStatus: "active"
            )
        }
    }

    @Test("Nested facts canonicalize constructor input and reject noncanonical wire strings")
    func nestedCanonicalization() throws {
        let metric = try AdvisorMetric(id: "metric:a", value: " 1.25 ", unit: .ratio)
        #expect(metric.value == "1.25")
        var metricObject = try jsonObject(metric)
        metricObject["value"] = " 1.25 "
        #expect(throws: AdvisorInputError.self) {
            try decode(AdvisorMetric.self, object: metricObject)
        }

        let allocation = try allocation(.cash)
        #expect(allocation.id == "allocation:cash")
        #expect(try jsonObject(allocation)["id"] as? String == "allocation:cash")
        for key in [
            "currentWeight", "minimumWeight", "targetWeight", "maximumWeight",
            "status", "adjustmentToBoundary", "adjustmentToTarget"
        ] {
            var object = try jsonObject(allocation)
            object[key] = " \(object[key] as! String) "
            #expect(throws: AdvisorInputError.self) {
                try decode(AdvisorAllocationFact.self, object: object)
            }
        }
        var mismatchedAllocation = try jsonObject(allocation)
        mismatchedAllocation["id"] = "allocation:fund"
        #expect(throws: AdvisorInputError.derivedFieldMismatch("allocation.id")) {
            try decode(AdvisorAllocationFact.self, object: mismatchedAllocation)
        }

        let goal = try goal("goal:custom:1")
        for key in ["fundingGap", "suggestedMonthlyContribution", "planStatus"] {
            var object = try jsonObject(goal)
            object[key] = " \(object[key] as! String) "
            #expect(throws: AdvisorInputError.self) {
                try decode(AdvisorGoalFact.self, object: object)
            }
        }
    }

    @Test("Proposal references validate fingerprints bindings task IDs and canonical wire order")
    func proposalBinding() throws {
        let fingerprint = String(repeating: "a", count: 64)
        let cash = try AdvisorProposalTaskReference(
            id: "proposal:\(fingerprint):cash",
            category: .cash,
            priority: .high
        )
        let stock = try AdvisorProposalTaskReference(
            id: "proposal:\(fingerprint):stock",
            category: .stock,
            priority: .medium
        )
        let proposal = try AdvisorProposalReference(
            fingerprint: fingerprint,
            sourceLedgerRevision: 7,
            formulaVersion: "analysis-v1",
            tasks: [stock, cash]
        )
        #expect(proposal.tasks.map(\.category) == [.cash, .stock])

        for bad in [String(repeating: "A", count: 64), String(repeating: "a", count: 63)] {
            #expect(throws: AdvisorInputError.self) {
                try AdvisorProposalReference(
                    fingerprint: bad,
                    sourceLedgerRevision: 7,
                    formulaVersion: "analysis-v1",
                    tasks: []
                )
            }
        }
        #expect(throws: AdvisorInputError.self) {
            try AdvisorProposalTaskReference(id: "wrong", category: .cash, priority: .high)
        }
        #expect(throws: AdvisorInputError.self) {
            try AdvisorProposalReference(
                fingerprint: fingerprint,
                sourceLedgerRevision: 7,
                formulaVersion: "bad\nversion",
                tasks: []
            )
        }

        var object = try jsonObject(proposal)
        (object["tasks"] as? [Any]).map { object["tasks"] = Array($0.reversed()) }
        #expect(throws: AdvisorInputError.self) {
            try decode(AdvisorProposalReference.self, object: object)
        }
    }

    @Test("Builder enforces root news and generated-date bounds without a construction bypass")
    func builderRootBounds() throws {
        #expect(throws: AdvisorInputError.invalidCollection("officialNewsItemIDs")) {
            try AdvisorTestSupport.input(
                officialNewsItemIDs: (0...20).map { String(format: "%064x", $0) }
            )
        }
        #expect(throws: AdvisorInputError.invalidField("officialNewsItemIDs")) {
            try AdvisorTestSupport.input(
                officialNewsItemIDs: [String(repeating: "A", count: 64)]
            )
        }
        #expect(throws: AdvisorInputError.invalidField("generatedAt")) {
            try AdvisorTestSupport.input(
                generatedAt: Date(timeIntervalSinceReferenceDate: .infinity)
            )
        }
    }

    @Test("Nil proposal remains an explicit audited wire field")
    func nilProposalWireContract() throws {
        let input = try AdvisorTestSupport.input(includeProposal: false)
        let object = try jsonObject(input)
        #expect(Set(object.keys) == Set(AdvisorAnalysisInput.versionOneSentFieldNames))
        #expect(object["proposal"] is NSNull)
    }

    @Test("Cloud news uses the version-two minimal fact contract")
    func cloudNewsWireContract() throws {
        let fact = try AdvisorTestSupport.newsFact()
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            officialNewsFacts: [fact]
        )
        let object = try jsonObject(input)
        let facts = try #require(object["officialNewsFacts"] as? [[String: Any]])
        let encodedFact = try #require(facts.first)

        #expect(input.schemaVersion == 2)
        #expect(input.officialNewsItemIDs == [fact.newsItemID])
        #expect(input.officialNewsFacts == [fact])
        #expect(input.sentFieldNames == AdvisorAnalysisInput.versionTwoSentFieldNames)
        #expect(Set(object.keys) == Set(input.sentFieldNames))
        #expect(Set(encodedFact.keys) == [
            "newsItemID", "title", "excerpt", "sourceID", "publishedAt", "relationships",
        ])
        for forbidden in [
            "originalURL", "canonicalURL", "authors", "sourceName", "licenseID",
            "attributionText", "termsURL", "retrievedAt", "updatedAt",
        ] {
            #expect(encodedFact[forbidden] == nil)
        }
    }

    @Test("Builder digest is stable and changes with approved canonical evidence")
    func digestDeterminism() throws {
        let first = try AdvisorTestSupport.input()
        let second = try AdvisorTestSupport.input()
        let withoutProposal = try AdvisorTestSupport.input(includeProposal: false)
        #expect(first == second)
        #expect(first.canonicalDigest == second.canonicalDigest)
        #expect(first.canonicalDigest != withoutProposal.canonicalDigest)
        #expect(try independentDigest(first) == first.canonicalDigest)
        #expect(first.canonicalDigest == "fa36e951b21764b08b802b8f183cf5e974b6a0e3cbfd5ccff5741952d2a0ad7a")
    }

    private func allocation(_ category: AssetCategory) throws -> AdvisorAllocationFact {
        try AdvisorAllocationFact(
            category: category,
            currentWeight: "0.25",
            minimumWeight: "0.10",
            targetWeight: "0.20",
            maximumWeight: "0.30",
            status: "withinRange",
            adjustmentToBoundary: "0",
            adjustmentToTarget: "-100.00"
        )
    }

    private func goal(_ id: String) throws -> AdvisorGoalFact {
        try AdvisorGoalFact(
            id: id,
            kind: .custom,
            priority: .high,
            targetDate: FinancialDate(year: 2030, month: 1, day: 1),
            fundingGap: "1000.00",
            suggestedMonthlyContribution: "100.00",
            planStatus: "onTrack"
        )
    }

    private func jsonObject<Value: Encodable>(_ value: Value) throws -> [String: Any] {
        try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any]
        )
    }

    private func decode<Value: Decodable>(
        _ type: Value.Type,
        object: [String: Any]
    ) throws -> Value {
        try JSONDecoder().decode(
            type,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
    }

    private func independentDigest(_ input: AdvisorAnalysisInput) throws -> String {
        struct Payload: Encodable {
            let schemaVersion: Int
            let sourceLedgerRevision: Int
            let formulaVersion: String
            let reportingCurrency: Currency
            let generatedAt: Date
            let metrics: [AdvisorMetric]
            let allocations: [AdvisorAllocationFact]
            let goals: [AdvisorGoalFact]
            let dataGapIDs: [String]
            let proposal: AdvisorProposalReference?
            let officialNewsItemIDs: [String]
            let maximumAllowedConfidence: Double
            let sentFieldNames: [String]
        }
        let payload = Payload(
            schemaVersion: input.schemaVersion,
            sourceLedgerRevision: input.sourceLedgerRevision,
            formulaVersion: input.formulaVersion,
            reportingCurrency: input.reportingCurrency,
            generatedAt: input.generatedAt,
            metrics: input.metrics,
            allocations: input.allocations,
            goals: input.goals,
            dataGapIDs: input.dataGapIDs,
            proposal: input.proposal,
            officialNewsItemIDs: input.officialNewsItemIDs,
            maximumAllowedConfidence: input.maximumAllowedConfidence,
            sentFieldNames: input.sentFieldNames
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return SHA256.hash(data: try encoder.encode(payload))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private func recursiveFieldPaths(_ value: Any, prefix: String = "") -> Set<String> {
        if let object = value as? [String: Any] {
            return object.reduce(into: Set<String>()) { result, pair in
                let path = prefix.isEmpty ? pair.key : "\(prefix).\(pair.key)"
                result.insert(path)
                result.formUnion(recursiveFieldPaths(pair.value, prefix: path))
            }
        }
        if let array = value as? [Any] {
            let arrayPath = "\(prefix)[]"
            return array.reduce(into: Set([arrayPath])) {
                $0.formUnion(recursiveFieldPaths($1, prefix: arrayPath))
            }
        }
        return []
    }
}
