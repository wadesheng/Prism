import CryptoKit
import Foundation
import Testing
@testable import Prism

@Suite("Stored latest advisor report")
struct StoredLatestAdvisorReportTests {
    @Test("Envelope restores only against the exact regenerated input")
    func exactRestore() throws {
        let generatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let (input, report) = try latestAdvisorFixture(generatedAt: generatedAt)
        let stored = try StoredLatestAdvisorReport(report: report)

        #expect(stored.metadata.generatedAt == generatedAt)
        #expect(stored.metadata.sourceLedgerRevision == input.sourceLedgerRevision)
        #expect(stored.metadata.formulaVersion == input.formulaVersion)
        #expect(stored.metadata.inputDigest == input.canonicalDigest)
        #expect(stored.metadata.rendererVersion == report.rendererVersion)
        #expect(try stored.restore(against: input) == report)

        let changedInput = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            generatedAt: generatedAt.addingTimeInterval(1)
        )
        #expect(throws: StoredLatestAdvisorReportError.stale(.generatedAt)) {
            try stored.restore(against: changedInput)
        }
    }

    @Test("Envelope is strict bounded and rejects tampered recovery metadata")
    func strictEnvelope() throws {
        let (input, report) = try latestAdvisorFixture()
        let stored = try StoredLatestAdvisorReport(report: report)
        var root = try jsonObject(stored)
        root["unexpected"] = true
        #expect(throws: (any Error).self) { try decodeStored(root) }

        root = try jsonObject(stored)
        var metadata = root["metadata"] as! [String: Any]
        metadata["inputDigest"] = String(repeating: "f", count: 64)
        root["metadata"] = metadata
        let tampered = try decodeStored(root)
        #expect(throws: StoredLatestAdvisorReportError.corruptReport) {
            try tampered.restore(against: input)
        }

        root = try jsonObject(stored)
        root["reportData"] = Data(repeating: 0x41, count: StoredLatestAdvisorReport.maximumReportBytes + 1).base64EncodedString()
        #expect(throws: StoredLatestAdvisorReportError.reportTooLarge(
            maximumBytes: StoredLatestAdvisorReport.maximumReportBytes
        )) { try decodeStored(root) }
    }

    @Test("Outer payload contains only final report bytes and minimal recovery metadata")
    func payloadAllowlist() throws {
        let (_, report) = try latestAdvisorFixture()
        let data = try JSONEncoder().encode(StoredLatestAdvisorReport(report: report))
        let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(Set(root.keys) == ["schemaVersion", "metadata", "audit", "reportData"])
        let metadataKeys = Set((root["metadata"] as? [String: Any])?.keys.map(\.self) ?? [])
        #expect(metadataKeys == [
            "sourceLedgerRevision", "formulaVersion", "generatedAt", "inputDigest",
            "rendererVersion", "reportDigest"
        ])
        let forbidden = [
            "candidate", "analysisInput", "evidenceCatalog", "openAIRequest", "openAIResponse",
            "apiKey", "assetName", "securitySymbol", "account", "transaction", "note", "path"
        ]
        let payloadText = String(decoding: data, as: UTF8.self)
        #expect(forbidden.allSatisfy { !payloadText.localizedCaseInsensitiveContains($0) })
    }

    @Test("Corrupt record wins over stale current input")
    func corruptBeforeStale() throws {
        let (_, report) = try latestAdvisorFixture()
        let stored = try StoredLatestAdvisorReport(report: report)
        var root = try jsonObject(stored)
        var reportData = try #require(Data(base64Encoded: root["reportData"] as! String))
        reportData[reportData.index(before: reportData.endIndex)] ^= 0x01
        root["reportData"] = reportData.base64EncodedString()
        let corrupt = try decodeStored(root)
        let staleInput = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            generatedAt: Date(timeIntervalSince1970: 1_700_000_999)
        )

        #expect(throws: StoredLatestAdvisorReportError.corruptReport) {
            try corrupt.restore(against: staleInput)
        }
    }

    @Test("Metadata audit mismatch is corrupt before current input staleness")
    func metadataAuditMismatchBeforeStale() throws {
        let (_, report) = try latestAdvisorFixture()
        let stored = try StoredLatestAdvisorReport(report: report)
        var root = try jsonObject(stored)
        var metadata = root["metadata"] as! [String: Any]
        metadata["generatedAt"] = (metadata["generatedAt"] as! Double) + 100
        root["metadata"] = metadata
        let corrupt = try decodeStored(root)
        let staleInput = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            generatedAt: Date(timeIntervalSince1970: 1_700_003_000)
        )

        #expect(throws: StoredLatestAdvisorReportError.corruptReport) {
            try corrupt.restore(against: staleInput)
        }
    }

    @Test("Candidate structure tamper is corrupt before stale input")
    func candidateTamperBeforeStale() throws {
        let (_, report) = try latestAdvisorFixture()
        let stored = try StoredLatestAdvisorReport(report: report)
        var root = try jsonObject(stored)
        var reportData = try #require(Data(base64Encoded: root["reportData"] as! String))
        var reportRoot = try #require(
            JSONSerialization.jsonObject(with: reportData) as? [String: Any]
        )
        var conclusion = reportRoot["conclusion"] as! [String: Any]
        conclusion["templateID"] = "liquiditySupport"
        reportRoot["conclusion"] = conclusion
        reportData = try JSONSerialization.data(withJSONObject: reportRoot, options: [.sortedKeys])
        root["reportData"] = reportData.base64EncodedString()
        var metadata = root["metadata"] as! [String: Any]
        metadata["reportDigest"] = sha256(reportData)
        root["metadata"] = metadata
        let corrupt = try decodeStored(root)
        let staleInput = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            generatedAt: Date(timeIntervalSince1970: 1_700_003_000)
        )

        #expect(throws: StoredLatestAdvisorReportError.corruptReport) {
            try corrupt.restore(against: staleInput)
        }
    }

    @Test("Display tamper with recomputed digest fails exact input rerender")
    func displayTamperExactInput() throws {
        let (input, report) = try latestAdvisorFixture()
        let stored = try StoredLatestAdvisorReport(report: report)
        var root = try jsonObject(stored)
        var reportData = try #require(Data(base64Encoded: root["reportData"] as! String))
        var reportRoot = try #require(
            JSONSerialization.jsonObject(with: reportData) as? [String: Any]
        )
        var conclusion = reportRoot["conclusion"] as! [String: Any]
        conclusion["text"] = (conclusion["text"] as! String) + "（篡改）"
        reportRoot["conclusion"] = conclusion
        reportData = try JSONSerialization.data(withJSONObject: reportRoot, options: [.sortedKeys])
        root["reportData"] = reportData.base64EncodedString()
        var metadata = root["metadata"] as! [String: Any]
        metadata["reportDigest"] = sha256(reportData)
        root["metadata"] = metadata

        #expect(throws: StoredLatestAdvisorReportError.corruptReport) {
            try decodeStored(root).restore(against: input)
        }
    }

    @Test("Reports saved before relationship coverage remain readable")
    func legacyNewsCoverage() throws {
        let (input, report) = try latestAdvisorFixture()
        let stored = try StoredLatestAdvisorReport(report: report)
        var root = try jsonObject(stored)
        var reportData = try #require(Data(base64Encoded: root["reportData"] as! String))
        var reportRoot = try #require(
            JSONSerialization.jsonObject(with: reportData) as? [String: Any]
        )
        var coverage = try #require(reportRoot["newsCoverage"] as? [String: Any])
        coverage.removeValue(forKey: "relationshipGapCount")
        reportRoot["newsCoverage"] = coverage
        reportData = try JSONSerialization.data(
            withJSONObject: reportRoot,
            options: [.sortedKeys]
        )
        root["reportData"] = reportData.base64EncodedString()
        var metadata = root["metadata"] as! [String: Any]
        metadata["reportDigest"] = sha256(reportData)
        root["metadata"] = metadata

        #expect(try AdvisorReport.persistedNewsCoverage(reportData) == nil)
        #expect(try decodeStored(root).restore(against: input) == report)
    }

    @Test("Legacy news gaps do not retroactively constrain report input")
    func legacyNewsCoverageDoesNotConstrainInput() throws {
        let fact = try AdvisorTestSupport.newsFact()
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            officialNewsFacts: [fact]
        )
        let candidateObject: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": [
                "templateID": "overallBalance", "metricIDs": ["balance.netWorth"],
                "allocationIDs": [], "goalIDs": [], "officialNewsItemIDs": [],
            ],
            "support": [[
                "templateID": "newsSourceFact", "metricIDs": [],
                "allocationIDs": [], "goalIDs": [],
                "officialNewsItemIDs": [fact.newsItemID],
            ]],
            "counterevidence": [], "advantages": [], "risks": [], "dataGaps": [],
            "scenarios": [], "plans": [], "triggers": [], "reviewConditions": [],
            "confidence": 0.5,
        ]
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: candidateObject, options: [.sortedKeys])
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
        let evidence = try AdvisorReportNewsEvidenceSnapshot(
            cloudFact: fact,
            sourceName: "Example Authority",
            originalURL: URL(string: "https://example.gov/releases/legacy")!,
            attributionText: "Source: Example Authority",
            licenseID: "EXAMPLE-OFFICIAL"
        )
        let report = try AdvisorReport.finalize(
            guarded: guarded,
            audit: audit,
            labelSnapshot: .notRecorded,
            availableNewsEvidence: [evidence],
            newsCoverage: AdvisorNewsCoverage(
                status: .included,
                briefItemCount: 1,
                selectedCount: 1,
                permissionExcludedCount: 0,
                byteBudgetExcludedCount: 0,
                failedSourceCount: 1
            )
        )
        var root = try jsonObject(StoredLatestAdvisorReport(report: report))
        var reportData = try #require(Data(base64Encoded: root["reportData"] as! String))
        var reportRoot = try #require(
            JSONSerialization.jsonObject(with: reportData) as? [String: Any]
        )
        var coverage = try #require(reportRoot["newsCoverage"] as? [String: Any])
        coverage.removeValue(forKey: "relationshipGapCount")
        reportRoot["newsCoverage"] = coverage
        reportData = try JSONSerialization.data(
            withJSONObject: reportRoot,
            options: [.sortedKeys]
        )
        root["reportData"] = reportData.base64EncodedString()
        var metadata = root["metadata"] as! [String: Any]
        metadata["reportDigest"] = sha256(reportData)
        root["metadata"] = metadata

        #expect(try AdvisorReport.persistedNewsCoverage(reportData) == nil)
        #expect(try decodeStored(root).restore(against: input) == report)
    }

    private func decodeStored(_ object: [String: Any]) throws -> StoredLatestAdvisorReport {
        try JSONDecoder().decode(
            StoredLatestAdvisorReport.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
    }

    private func jsonObject<T: Encodable>(_ value: T) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

func latestAdvisorFixture(
    generatedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
) throws -> (AdvisorAnalysisInput, AdvisorReport) {
    let input = try AdvisorTestSupport.input(officialNewsItemIDs: [], generatedAt: generatedAt)
    let candidateObject: [String: Any] = [
        "schemaVersion": 1,
        "conclusion": [
            "templateID": "overallBalance", "metricIDs": ["balance.netWorth"],
            "allocationIDs": [], "goalIDs": []
        ],
        "support": [[
            "templateID": "liquiditySupport", "metricIDs": [],
            "allocationIDs": ["allocation:cash"], "goalIDs": []
        ]],
        "counterevidence": [], "advantages": [], "risks": [], "dataGaps": [],
        "scenarios": [], "plans": [], "triggers": [], "reviewConditions": [],
        "confidence": 0.4
    ]
    let candidate = try JSONDecoder().decode(
        AdvisorReportCandidate.self,
        from: JSONSerialization.data(withJSONObject: candidateObject, options: [.sortedKeys])
    )
    let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
    let audit = try AdvisorAuditMetadata(
        providerID: "openai.responses",
        requestModelID: "gpt-5.6-terra",
        responseModelID: "gpt-5.6-terra",
        promptVersion: 1,
        generatedAt: generatedAt,
        validationStatus: .validated,
        inputDigest: input.canonicalDigest
    )
    return (input, try AdvisorReport.finalize(guarded: guarded, audit: audit))
}
