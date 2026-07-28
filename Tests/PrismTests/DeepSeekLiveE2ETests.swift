import Foundation
import Testing
@testable import Prism

@Suite("DeepSeek live end-to-end")
struct DeepSeekLiveE2ETests {
    @Test("Complete local analysis evidence produces a useful validated report")
    func completeAnalysisReport() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["PRISM_RUN_REAL_DEEPSEEK_E2E"] == "1",
              let apiKey = environment["DEEPSEEK_API_KEY"],
              !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "prism-deepseek-live-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let credentials = LocalDatabaseDeepSeekAdvisorCredentialStore(
            databaseURL: root.appendingPathComponent("prism.sqlite3")
        )
        try credentials.save(apiKey)
        let httpClient = DeepSeekLiveRecordingHTTPClient()
        let provider = DeepSeekChatAdvisorProvider(
            credentials: credentials,
            httpClient: httpClient
        )
        try await provider.testConnection()

        let ledger = try PreviewData.completeAnalysisSnapshot()
        let referenceDate = PreviewData.completeAnalysisReferenceDate
        let evidence = try PreviewData.completeAnalysisEvidence(
            snapshot: ledger,
            referenceDate: referenceDate
        )
        let evidenceState = AdvisorAnalysisEvidenceState()
        evidenceState.replace(
            evidence: evidence,
            ledgerRevision: ledger.revision,
            referenceDate: referenceDate
        )
        let generatedAt = referenceDate.addingTimeInterval(60)
        let input = try DefaultAdvisorAnalysisInputBuilder(
            analysisEvidenceState: evidenceState
        ).build(
            ledger: ledger,
            generatedAt: generatedAt,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )

        let metricIDs = Set(input.metrics.map(\.id))
        #expect(input.dataGapIDs.isEmpty)
        #expect(metricIDs.isSuperset(of: [
            "return.timeWeighted",
            "return.moneyWeighted",
            "risk.volatility.annualized",
            "risk.drawdown.maximum",
            "risk.contribution.portfolioVolatility",
            "stress.baseline.netWorth",
            "account.active.count",
            "institution.active.count",
        ]))

        let result = try await provider.generateCandidate(for: input)
        #expect(result.providerID == CloudAdvisorProviderID.deepSeekChatCompletions.rawValue)
        #expect(result.requestModelID == "deepseek-v4-pro")
        #expect(result.responseModelID == "deepseek-v4-pro")
        if result.generationSource != .providerResponse,
           let response = await httpClient.generationResponse() {
            Issue.record(
                "DeepSeek response rejected: \(Self.rejectionReason(response, input: input))"
            )
        }
        #expect(result.generationSource == .providerResponse)

        let guarded = try AdvisorCandidateValidator().validate(
            candidate: result.candidate,
            against: input
        )
        let audit = try AdvisorAuditMetadata(
            providerID: result.providerID,
            requestModelID: result.requestModelID,
            responseModelID: result.responseModelID,
            promptVersion: result.promptVersion,
            generatedAt: generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest,
            generationSource: result.generationSource
        )
        let report = try AdvisorReport.finalize(
            guarded: guarded,
            audit: audit,
            labelSnapshot: AdvisorReportLabelSnapshot(
                ledger: ledger,
                candidate: result.candidate
            )
        )
        try report.validate(against: input)

        let presentation = AdvisorReportPresentation(
            report: report,
            ledgerSnapshot: ledger,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        #expect(!presentation.conclusion.summary.isEmpty)
        #expect(presentation.keyMetrics.count >= 5)
        #expect(!presentation.decisionEvidence.isEmpty)
        #expect(!presentation.risksAndLimitations.isEmpty)
        #expect(!presentation.nextSteps.isEmpty)

        var visibleItems = [presentation.conclusion]
        visibleItems.append(contentsOf: presentation.decisionEvidence)
        visibleItems.append(contentsOf: presentation.risksAndLimitations)
        visibleItems.append(contentsOf: presentation.nextSteps)
        let visibleText = visibleItems
            .flatMap { [$0.summary] + $0.evidence }
            .joined(separator: " ")
        for wireIdentifier in [
            "return.timeWeighted",
            "risk.volatility.annualized",
            "stress.baseline.netWorth",
            "allocation:",
        ] {
            #expect(!visibleText.contains(wireIdentifier))
        }
        try credentials.delete()
    }

    private static func rejectionReason(
        _ response: HTTPResponse,
        input: AdvisorAnalysisInput
    ) -> String {
        do {
            guard let root = try JSONSerialization.jsonObject(with: response.body)
                    as? [String: Any],
                  let choices = root["choices"] as? [[String: Any]],
                  let message = choices.first?["message"] as? [String: Any],
                  let content = message["content"] as? String else {
                return "chat envelope did not contain assistant JSON"
            }
            let data = Data(content.utf8)
            try StrictJSONPreflight.validate(data, maximumBytes: 131_072)
            let candidate = try JSONDecoder().decode(AdvisorReportCandidate.self, from: data)
            _ = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
            return "candidate validated independently; inspect provider envelope handling"
        } catch {
            return String(describing: error)
        }
    }
}

private actor DeepSeekLiveRecordingHTTPClient: HTTPClient {
    private let base = URLSessionHTTPClient(redirectPolicy: .rejectAll)
    private var storedGenerationResponse: HTTPResponse?

    func send(
        _ request: URLRequest,
        timeout: TimeInterval,
        maximumResponseBytes: Int
    ) async throws -> HTTPResponse {
        let response = try await base.send(
            request,
            timeout: timeout,
            maximumResponseBytes: maximumResponseBytes
        )
        if request.httpMethod == "POST" {
            storedGenerationResponse = response
        }
        return response
    }

    func generationResponse() -> HTTPResponse? { storedGenerationResponse }
}
