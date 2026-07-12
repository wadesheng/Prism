import Foundation
import Testing
@testable import Prism

@Suite("Advisor analysis input")
struct AdvisorAnalysisInputTests {
    @Test("valid input canonicalizes every collection and round trips")
    func canonicalRoundTrip() throws {
        let fingerprint = String(repeating: "f", count: 64)
        let input = try makeInput(
            metrics: [
                try AdvisorMetric(id: "metric:z", value: " 42 ", unit: .count),
                try AdvisorMetric(id: "metric:a", value: "1.25", unit: .ratio)
            ],
            allocations: [
                try allocation(.stock),
                try allocation(.cash)
            ],
            goals: [
                try goal("goal:retirement:2", kind: .retirement),
                try goal("goal:housing:1", kind: .housing)
            ],
            dataGapIDs: ["gap:z", "gap:a"],
            proposal: try AdvisorProposalReference(
                fingerprint: fingerprint,
                sourceLedgerRevision: 7,
                formulaVersion: "analysis-v1",
                tasks: [
                    try AdvisorProposalTaskReference(
                        id: "proposal:\(fingerprint):cash",
                        category: .cash,
                        priority: .high
                    )
                ]
            ),
            officialNewsItemIDs: [String(repeating: "b", count: 64), String(repeating: "a", count: 64)]
        )

        #expect(input.schemaVersion == 1)
        #expect(input.metrics.map(\.id) == ["metric:a", "metric:z"])
        #expect(input.metrics.last?.value == "42")
        #expect(input.allocations.map(\.category.rawValue) == ["cash", "stock"])
        #expect(input.goals.map(\.id) == ["goal:housing:1", "goal:retirement:2"])
        #expect(input.dataGapIDs == ["gap:a", "gap:z"])
        #expect(input.officialNewsItemIDs == [String(repeating: "a", count: 64), String(repeating: "b", count: 64)])
        #expect(input.sentFieldNames == AdvisorAnalysisInput.versionOneSentFieldNames)
        #expect(Set(try jsonObject(input).keys) == Set(input.sentFieldNames))
        #expect(input.canonicalDigest.count == 64)
        #expect(input.canonicalDigest.allSatisfy { $0.isHexDigit && !$0.isUppercase })

        let decoded = try JSONDecoder().decode(
            AdvisorAnalysisInput.self,
            from: JSONEncoder().encode(input)
        )
        #expect(decoded == input)
    }

    @Test("stable IDs and bounded values enforce byte and character policy")
    func boundedPrimitiveStrings() throws {
        _ = try AdvisorMetric(id: String(repeating: "a", count: 128), value: String(repeating: "v", count: 128), unit: .text)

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
        for unsafeValue in ["line\nbreak", "line\u{2028}break", "line\u{2029}break"] {
            #expect(throws: AdvisorInputError.self) {
                try AdvisorMetric(id: "metric:valid", value: unsafeValue, unit: .text)
            }
        }
    }

    @Test("formula version and generated instant are validated")
    func formulaAndDateValidation() throws {
        #expect(throws: AdvisorInputError.self) {
            try makeInput(formulaVersion: "bad\nversion")
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(formulaVersion: String(repeating: "f", count: 129))
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(generatedAt: Date(timeIntervalSinceReferenceDate: .infinity))
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(generatedAt: Date(timeIntervalSince1970: -100_000_000_000))
        }
        #expect(throws: AdvisorInputError.invalidField("proposal.formulaVersion")) {
            try AdvisorProposalReference(
                fingerprint: String(repeating: "a", count: 64),
                sourceLedgerRevision: 7,
                formulaVersion: "bad\nversion",
                tasks: []
            )
        }
    }

    @Test("collection limits and uniqueness are enforced")
    func collectionLimits() throws {
        let duplicateMetric = try AdvisorMetric(id: "metric:a", value: "1", unit: .count)
        #expect(throws: AdvisorInputError.self) {
            try makeInput(metrics: [duplicateMetric, duplicateMetric])
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(metrics: try (0...200).map {
                try AdvisorMetric(id: "metric:\($0)", value: "1", unit: .count)
            })
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(allocations: [try allocation(.cash), try allocation(.cash)])
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(goals: try (0...100).map { try goal("goal:\($0)") })
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(dataGapIDs: ["gap:a", "gap:a"])
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(officialNewsItemIDs: (0...20).map { String(format: "%064x", $0) })
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(dataGapIDs: (0...100).map { "gap:\($0)" })
        }

        _ = try makeInput(
            metrics: try (0..<200).map {
                try AdvisorMetric(id: "metric:\($0)", value: "1", unit: .count)
            },
            goals: try (0..<100).map { try goal("goal:\($0)") },
            dataGapIDs: (0..<100).map { "gap:\($0)" },
            officialNewsItemIDs: (0..<20).map { String(format: "%064x", $0) }
        )
    }

    @Test("confidence, revision, news fingerprints, and versions reject invalid data")
    func rootValidation() throws {
        for confidence in [-0.01, 0.81, Double.nan, Double.infinity] {
            #expect(throws: AdvisorInputError.self) {
                try makeInput(maximumAllowedConfidence: confidence)
            }
        }
        #expect(throws: AdvisorInputError.self) { try makeInput(sourceLedgerRevision: -1) }
        #expect(throws: AdvisorInputError.self) { try makeInput(officialNewsItemIDs: [String(repeating: "A", count: 64)]) }
        #expect(throws: AdvisorInputError.self) { try makeInput(officialNewsItemIDs: [String(repeating: "a", count: 63)]) }

        var object = try jsonObject(makeInput())
        object["schemaVersion"] = 2
        #expect(throws: AdvisorInputError.self) { try decode(object) }
    }

    @Test("proposal binds fingerprint, revision, formula, task IDs, and categories")
    func proposalBinding() throws {
        let fingerprint = String(repeating: "a", count: 64)
        let valid = try AdvisorProposalReference(
            fingerprint: fingerprint,
            sourceLedgerRevision: 7,
            formulaVersion: "analysis-v1",
            tasks: [
                try AdvisorProposalTaskReference(
                    id: "proposal:\(fingerprint):cash",
                    category: .cash,
                    priority: .high
                )
            ]
        )
        _ = try makeInput(proposal: valid)

        for badFingerprint in [String(repeating: "A", count: 64), String(repeating: "a", count: 63)] {
            #expect(throws: AdvisorInputError.self) {
                try AdvisorProposalReference(
                    fingerprint: badFingerprint,
                    sourceLedgerRevision: 7,
                    formulaVersion: "analysis-v1",
                    tasks: []
                )
            }
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(proposal: AdvisorProposalReference(
                fingerprint: fingerprint,
                sourceLedgerRevision: 8,
                formulaVersion: "analysis-v1",
                tasks: []
            ))
        }
        #expect(throws: AdvisorInputError.self) {
            try makeInput(proposal: AdvisorProposalReference(
                fingerprint: fingerprint,
                sourceLedgerRevision: 7,
                formulaVersion: "analysis-v2",
                tasks: []
            ))
        }
        #expect(throws: AdvisorInputError.self) {
            try AdvisorProposalReference(
                fingerprint: fingerprint,
                sourceLedgerRevision: 7,
                formulaVersion: "analysis-v1",
                tasks: [
                    try AdvisorProposalTaskReference(id: "wrong", category: .cash, priority: .high)
                ]
            )
        }
        #expect(throws: AdvisorInputError.self) {
            try AdvisorProposalReference(
                fingerprint: fingerprint,
                sourceLedgerRevision: 7,
                formulaVersion: "analysis-v1",
                tasks: (0...24).map { index in
                    try AdvisorProposalTaskReference(
                        id: "proposal:\(fingerprint):cash",
                        category: .cash,
                        priority: index == 0 ? .high : .low
                    )
                }
            )
        }
    }

    @Test("decoding rejects reordered arrays, duplicates, and derived-field tampering")
    func decodingRejectsTampering() throws {
        let fingerprint = String(repeating: "f", count: 64)
        let original = try makeInput(
            metrics: [
                try AdvisorMetric(id: "metric:b", value: "2", unit: .count),
                try AdvisorMetric(id: "metric:a", value: "1", unit: .count)
            ],
            allocations: [try allocation(.stock), try allocation(.cash)],
            goals: [try goal("goal:b"), try goal("goal:a")],
            dataGapIDs: ["gap:b", "gap:a"],
            proposal: try AdvisorProposalReference(
                fingerprint: fingerprint,
                sourceLedgerRevision: 7,
                formulaVersion: "analysis-v1",
                tasks: [
                    try AdvisorProposalTaskReference(
                        id: "proposal:\(fingerprint):stock",
                        category: .stock,
                        priority: .medium
                    ),
                    try AdvisorProposalTaskReference(
                        id: "proposal:\(fingerprint):cash",
                        category: .cash,
                        priority: .high
                    )
                ]
            ),
            officialNewsItemIDs: [String(repeating: "b", count: 64), String(repeating: "a", count: 64)]
        )
        let pristine = try jsonObject(original)

        for key in ["metrics", "allocations", "goals", "dataGapIDs", "officialNewsItemIDs"] {
            var reordered = pristine
            let array = try #require(pristine[key] as? [Any])
            reordered[key] = Array(array.reversed())
            #expect(throws: AdvisorInputError.self) { try decode(reordered) }
        }

        var reorderedProposal = pristine
        var proposal = try #require(pristine["proposal"] as? [String: Any])
        let tasks = try #require(proposal["tasks"] as? [Any])
        proposal["tasks"] = Array(tasks.reversed())
        reorderedProposal["proposal"] = proposal
        #expect(throws: AdvisorInputError.self) { try decode(reorderedProposal) }

        var duplicate = pristine
        duplicate["dataGapIDs"] = ["gap:a", "gap:a"]
        #expect(throws: AdvisorInputError.self) { try decode(duplicate) }

        var duplicateNews = pristine
        duplicateNews["officialNewsItemIDs"] = [String(repeating: "a", count: 64), String(repeating: "a", count: 64)]
        #expect(throws: AdvisorInputError.self) { try decode(duplicateNews) }

        var fields = pristine
        fields["sentFieldNames"] = ["metrics"]
        #expect(throws: AdvisorInputError.self) { try decode(fields) }

        var digest = pristine
        digest["canonicalDigest"] = String(repeating: "0", count: 64)
        #expect(throws: AdvisorInputError.self) { try decode(digest) }
    }

    @Test("nil proposal remains an explicit audited wire field and missing keys fail closed")
    func nilProposalWireContract() throws {
        let input = try makeInput()
        let object = try jsonObject(input)
        #expect(Set(object.keys) == Set(AdvisorAnalysisInput.versionOneSentFieldNames))
        #expect(object["proposal"] is NSNull)

        var missingProposal = object
        missingProposal.removeValue(forKey: "proposal")
        #expect(throws: AdvisorInputError.self) { try decode(missingProposal) }
    }

    @Test("decoding rejects unknown root and nested fields outside the audited schema")
    func unknownFieldsFailClosed() throws {
        let input = try makeInput(
            metrics: [try AdvisorMetric(id: "metric:a", value: "1", unit: .count)],
            goals: [try goal("goal:a")]
        )
        let pristine = try jsonObject(input)

        var rootUnknown = pristine
        rootUnknown["unknownSecret"] = "must-not-be-ignored"
        #expect(throws: AdvisorInputError.self) { try decode(rootUnknown) }

        var nestedUnknown = pristine
        var metrics = nestedUnknown["metrics"] as! [[String: Any]]
        metrics[0]["unknownSecret"] = "must-not-be-ignored"
        nestedUnknown["metrics"] = metrics
        #expect(throws: AdvisorInputError.self) { try decode(nestedUnknown) }

        var dateUnknown = pristine
        var goals = dateUnknown["goals"] as! [[String: Any]]
        var targetDate = goals[0]["targetDate"] as! [String: Any]
        targetDate["unknownSecret"] = "must-not-be-ignored"
        goals[0]["targetDate"] = targetDate
        dateUnknown["goals"] = goals
        #expect(throws: AdvisorInputError.self) { try decode(dateUnknown) }
    }

    @Test("bounded decoding rejects limit plus one before touching later poison")
    func boundedDecodeStopsBeforePoison() throws {
        let pristine = try jsonObject(makeInput())
        var oversized = pristine
        var metrics: [[String: Any]] = (0...200).map { index in
            ["id": "metric:\(index)", "value": "1", "unit": "count"] as [String: Any]
        }
        metrics.append(["id": 42, "value": ["poison": true], "unit": "unknown"])
        oversized["metrics"] = metrics

        #expect(throws: AdvisorInputError.invalidCollection("metrics")) {
            try decode(oversized)
        }
    }

    @Test("decoding rejects every noncanonical normalized string")
    func decodingRejectsNonCanonicalStrings() throws {
        let fingerprint = String(repeating: "f", count: 64)
        let input = try makeInput(
            metrics: [try AdvisorMetric(id: "metric:a", value: "1.25", unit: .ratio)],
            allocations: [try allocation(.cash)],
            goals: [try goal("goal:a")],
            proposal: try AdvisorProposalReference(
                fingerprint: fingerprint,
                sourceLedgerRevision: 7,
                formulaVersion: "analysis-v1",
                tasks: [
                    try AdvisorProposalTaskReference(
                        id: "proposal:\(fingerprint):cash",
                        category: .cash,
                        priority: .high
                    )
                ]
            )
        )
        let pristine = try jsonObject(input)

        try expectDecodeFailure(pristine) { object in
            var metrics = object["metrics"] as! [[String: Any]]
            metrics[0]["value"] = " 1.25 "
            object["metrics"] = metrics
        }

        for key in [
            "currentWeight", "minimumWeight", "targetWeight", "maximumWeight",
            "status", "adjustmentToBoundary", "adjustmentToTarget"
        ] {
            try expectDecodeFailure(pristine) { object in
                var allocations = object["allocations"] as! [[String: Any]]
                allocations[0][key] = " \(allocations[0][key] as! String) "
                object["allocations"] = allocations
            }
        }

        for key in ["fundingGap", "suggestedMonthlyContribution", "planStatus"] {
            try expectDecodeFailure(pristine) { object in
                var goals = object["goals"] as! [[String: Any]]
                goals[0][key] = " \(goals[0][key] as! String) "
                object["goals"] = goals
            }
        }

        try expectDecodeFailure(pristine) { object in
            object["formulaVersion"] = " analysis-v1 "
        }
        try expectDecodeFailure(pristine) { object in
            var proposal = object["proposal"] as! [String: Any]
            proposal["formulaVersion"] = " analysis-v1 "
            object["proposal"] = proposal
        }
    }

    @Test("canonical digest matches the independent version-one golden vector")
    func goldenDigest() throws {
        let input = try makeInput()
        #expect(input.canonicalDigest == "4a49619bee59baa2b7f0f941c1cc0321bc0b6a6d9cfa95ad315ec35197c9ca4b")
    }

    @Test("digest is deterministic and changes with canonical payload")
    func digestDeterminism() throws {
        let first = try makeInput()
        let second = try makeInput()
        #expect(first.canonicalDigest == second.canonicalDigest)
        #expect(try makeInput(maximumAllowedConfidence: 0.7).canonicalDigest != first.canonicalDigest)
    }

    private func makeInput(
        sourceLedgerRevision: Int = 7,
        formulaVersion: String = "analysis-v1",
        generatedAt: Date = Date(timeIntervalSince1970: 1_700_000_000.123),
        metrics: [AdvisorMetric] = [],
        allocations: [AdvisorAllocationFact] = [],
        goals: [AdvisorGoalFact] = [],
        dataGapIDs: [String] = [],
        proposal: AdvisorProposalReference? = nil,
        officialNewsItemIDs: [String] = [],
        maximumAllowedConfidence: Double = 0.8
    ) throws -> AdvisorAnalysisInput {
        try AdvisorAnalysisInput(
            sourceLedgerRevision: sourceLedgerRevision,
            formulaVersion: formulaVersion,
            reportingCurrency: .cny,
            generatedAt: generatedAt,
            metrics: metrics,
            allocations: allocations,
            goals: goals,
            dataGapIDs: dataGapIDs,
            proposal: proposal,
            officialNewsItemIDs: officialNewsItemIDs,
            maximumAllowedConfidence: maximumAllowedConfidence
        )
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

    private func goal(_ id: String, kind: GoalKind = .custom) throws -> AdvisorGoalFact {
        try AdvisorGoalFact(
            id: id,
            kind: kind,
            priority: .high,
            targetDate: FinancialDate(year: 2030, month: 1, day: 1),
            fundingGap: "1000.00",
            suggestedMonthlyContribution: "100.00",
            planStatus: "onTrack"
        )
    }

    private func jsonObject(_ input: AdvisorAnalysisInput) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
    }

    private func decode(_ object: [String: Any]) throws -> AdvisorAnalysisInput {
        try JSONDecoder().decode(
            AdvisorAnalysisInput.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
    }

    private func expectDecodeFailure(
        _ pristine: [String: Any],
        mutate: (inout [String: Any]) -> Void
    ) throws {
        var tampered = pristine
        mutate(&tampered)
        #expect(throws: AdvisorInputError.self) { try decode(tampered) }
    }
}
