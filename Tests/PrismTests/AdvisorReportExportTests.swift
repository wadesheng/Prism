import Foundation
import Testing
@testable import Prism

@Suite("Advisor report exports")
struct AdvisorReportExportTests {
    @Test("Markdown contains the complete local presentation, origin, citations and audit summary")
    func markdownReport() throws {
        let record = try historyRecord(origin: .automatic)

        let data = try AdvisorReportExportService().markdown(record: record)
        let text = try #require(String(data: data, encoding: .utf8))

        #expect(text.contains("# Prism 顾问报告"))
        #expect(text.contains("**报告来源：** 每日自动"))
        #expect(text.contains("**生成时间（北京时间）：** 2026-07-14 08:00"))
        #expect(text.contains("## 概览"))
        #expect(text.contains("整体财务结构处于可评估状态。"))
        #expect(!text.contains("## 来源事实"))
        #expect(!text.contains("本次分析没有可验证内容。"))
        #expect(text.contains("## 支持证据"))
        #expect(text.contains("## 引用资讯"))
        #expect(text.contains("本报告未引用资讯。"))
        #expect(text.contains("## 审计摘要"))
        #expect(text.contains("openai.responses"))
        #expect(text.contains(record.exactInputDigest))
        #expect(text.contains("未加密"))
        #expect(!text.localizedCaseInsensitiveContains("apiKey"))
        #expect(!text.contains("reportData"))
    }

    @Test("HTML is self-contained, script-free and escapes every untrusted local label")
    func offlineHTML() throws {
        let record = try historyRecordWithNews(
            title: "<script>alert(\"news\")</script> & policy",
            sourceName: "Authority <unsafe>"
        )

        let data = try AdvisorReportExportService().html(record: record)
        let text = try #require(String(data: data, encoding: .utf8))
        let lowercased = text.lowercased()

        #expect(text.hasPrefix("<!doctype html>"))
        #expect(text.contains("Content-Security-Policy"))
        #expect(text.contains("&lt;script&gt;alert(&quot;news&quot;)&lt;/script&gt; &amp; policy"))
        #expect(text.contains("Authority &lt;unsafe&gt;"))
        #expect(text.contains("<a href=\"https://example.gov/releases/1\""))
        #expect(!lowercased.contains("<script"))
        #expect(!lowercased.contains("<link"))
        #expect(!lowercased.contains("src="))
        #expect(!lowercased.contains("@import"))
        #expect(!lowercased.contains("url("))
        #expect(!lowercased.contains("javascript:"))
        #expect(text.contains("报告来源"))
        #expect(text.contains("审计摘要"))
        #expect(text.contains("置信度"))
        #expect(text.contains("未加密"))
    }

    @Test("History JSON is versioned, deterministic and contains only verified export fields")
    func completeHistoryJSON() throws {
        let first = try historyRecord(origin: .automatic)
        let second = try historyRecordWithNews(
            title: "Official <policy> update",
            sourceName: "Example Authority"
        )
        let exportedAt = Date(timeIntervalSince1970: 1_800_000_000.123)
        let service = AdvisorReportExportService()

        let data = try service.historyJSON(
            records: [second, first],
            exportedAt: exportedAt
        )
        let repeated = try service.historyJSON(
            records: [first, second],
            exportedAt: exportedAt
        )
        let root = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let reports = try #require(root["reports"] as? [[String: Any]])
        let newsRecord = try #require(reports.first { $0["id"] as? String == second.id })
        let report = try #require(newsRecord["report"] as? [String: Any])

        #expect(data == repeated)
        #expect(root["format"] as? String == "Prism Advisor Report History Export")
        #expect(root["formatVersion"] as? Int == 1)
        #expect(root["exportedAt"] as? String == "2027-01-15T08:00:00.123Z")
        #expect(reports.count == 2)
        #expect(newsRecord["origin"] as? String == "manual")
        #expect(newsRecord["exactInputDigest"] as? String == second.exactInputDigest)
        #expect(newsRecord["semanticInputDigest"] as? String == second.semanticInputDigest)
        #expect(newsRecord["presentation"] is [String: Any])
        #expect(report["audit"] is [String: Any])
        #expect(report["labelSnapshot"] is [String: Any])
        #expect(report["newsEvidence"] is [[String: Any]])
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("Official <policy> update"))
        #expect(!text.localizedCaseInsensitiveContains("apiKey"))
        #expect(!text.localizedCaseInsensitiveContains("authorization"))
        #expect(!text.contains("reportData"))
        #expect(!text.contains("requestBody"))
        #expect(!text.contains("responseEnvelope"))
        #expect(!text.contains("failedCandidate"))
    }

    @Test("Complete history streams valid reports to an atomic JSON file")
    func streamedHistoryJSON() async throws {
        let first = try historyRecord(origin: .automatic)
        let second = try historyRecordWithNews(
            title: "Official policy update",
            sourceName: "Example Authority"
        )
        let destination = FileManager.default.temporaryDirectory.appending(
            path: "prism-advisor-stream-\(UUID().uuidString).json"
        )
        defer { try? FileManager.default.removeItem(at: destination) }

        try await AdvisorReportExportService().writeHistoryJSON(
            to: destination,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000.123)
        ) { visit in
            try visit(first)
            try visit(second)
        }
        let envelope = try AdvisorReportExportJSONCoding.decoder().decode(
            AdvisorReportHistoryExportEnvelope.self,
            from: Data(contentsOf: destination)
        )

        #expect(envelope.reports.map(\.id) == [first.id, second.id])
        #expect(envelope.exportedAt == Date(timeIntervalSince1970: 1_800_000_000.123))
    }

    @Test("A failed streamed export preserves the existing destination")
    func streamedHistoryFailureIsAtomic() async throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: "prism-advisor-stream-failure-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appending(path: "history.json")
        let original = Data("existing export".utf8)
        try original.write(to: destination)
        let record = try historyRecord()

        await #expect(throws: AdvisorReportExportError.invalidHistory) {
            try await AdvisorReportExportService().writeHistoryJSON(
                to: destination,
                exportedAt: Date()
            ) { visit in
                try visit(record)
                throw AdvisorReportExportError.invalidHistory
            }
        }

        #expect(try Data(contentsOf: destination) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["history.json"])
    }

    private func historyRecord(
        origin: AdvisorReportOrigin = .manual
    ) throws -> AdvisorReportHistoryRecord {
        let generatedAt = Date(timeIntervalSince1970: 1_783_987_200)
        let fixture = try latestAdvisorFixture(generatedAt: generatedAt)
        return try AdvisorReportHistoryRecord(
            id: UUID(uuidString: "d2000000-0000-0000-0000-000000000001")!,
            origin: origin,
            report: fixture.1,
            input: fixture.0
        )
    }

    private func historyRecordWithNews(
        title: String,
        sourceName: String
    ) throws -> AdvisorReportHistoryRecord {
        let generatedAt = Date(timeIntervalSince1970: 1_783_987_200)
        let fact = try AdvisorTestSupport.newsFact(title: title)
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [fact.newsItemID],
            officialNewsFacts: [fact],
            generatedAt: generatedAt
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
            "confidence": 0.4,
        ]
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: candidateObject, options: [.sortedKeys])
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: OpenAIAdvisorConfiguration.providerID,
            requestModelID: OpenAIAdvisorConfiguration.requestModelID,
            responseModelID: OpenAIAdvisorConfiguration.requestModelID,
            promptVersion: OpenAIAdvisorRequestFactory.promptVersion,
            generatedAt: generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
        let evidence = try AdvisorReportNewsEvidenceSnapshot(
            cloudFact: fact,
            sourceName: sourceName,
            originalURL: URL(string: "https://example.gov/releases/1")!,
            attributionText: "Source: \(sourceName)",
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
                failedSourceCount: 0
            )
        )
        return try AdvisorReportHistoryRecord(
            id: UUID(uuidString: "d2000000-0000-0000-0000-000000000002")!,
            origin: .manual,
            report: report,
            input: input
        )
    }
}
