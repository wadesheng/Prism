import Foundation
import Testing
@testable import Prism

@Suite("OpenAI live end-to-end")
struct OpenAILiveE2ETests {
    @Test("Complete local analysis evidence produces a useful validated report")
    func completeAnalysisReport() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["PRISM_RUN_REAL_OPENAI_E2E"] == "1" else {
            return
        }
        let apiKey = try #require(
            environment["OPENAI_API_KEY"]
                ?? (try? LocalDatabaseOpenAIAdvisorCredentialStore().apiKey()),
            "Configure an OpenAI API Key in Prism Development or OPENAI_API_KEY."
        )
        #expect(!apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "prism-openai-live-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let credentials = LocalDatabaseOpenAIAdvisorCredentialStore(
            databaseURL: root.appendingPathComponent("prism.sqlite3")
        )
        try credentials.save(apiKey)
        let configuredBaseURL =
            environment["OPENAI_BASE_URL"]
            ?? UserDefaults(suiteName: "com.wadesheng.Prism")?
                .string(
                    forKey: CloudAdvisorProviderPreferences.StorageKey.openAIBaseURL
                )
            ?? ""
        let resolvedBaseURL =
            try OpenAIAdvisorConfiguration.normalizedCustomBaseURL(
                from: configuredBaseURL
            )
        let httpClient = OpenAILiveRecordingHTTPClient()
        let provider = OpenAIResponsesAdvisorProvider(
            credentials: credentials,
            httpClient: httpClient,
            requestFactory: OpenAIAdvisorRequestFactory(
                endpointState: OpenAIAdvisorEndpointState(
                    customBaseURL: resolvedBaseURL
                )
            )
        )
        do {
            try await provider.testConnection()
        } catch {
            if let response = await httpClient.connectionResponse() {
                Issue.record(
                    "OpenAI connection response rejected: \(Self.connectionRejectionReason(response))"
                )
            }
            if let resolvedBaseURL {
                var listRequest = URLRequest(
                    url: resolvedBaseURL.appending(path: "models")
                )
                listRequest.httpMethod = "GET"
                listRequest.setValue(
                    "Bearer \(apiKey)",
                    forHTTPHeaderField: "Authorization"
                )
                if let response = try? await httpClient.send(
                    listRequest,
                    timeout: 30,
                    maximumResponseBytes: 32_768
                ) {
                    Issue.record(
                        "OpenAI model-list probe: \(Self.modelListProbeReason(response))"
                    )
                }
            }
            throw error
        }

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

        let result: AdvisorCandidateResult
        do {
            result = try await provider.generateCandidate(for: input)
        } catch {
            if let response = await httpClient.generationResponse() {
                Issue.record(
                    "OpenAI response rejected: \(Self.rejectionReason(response, input: input))"
                )
            }
            throw error
        }
        #expect(result.providerID == CloudAdvisorProviderID.openAIResponses.rawValue)
        #expect(result.requestModelID == "gpt-5.6-sol")
        #expect(result.responseModelID == "gpt-5.6-sol")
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
        #expect(!presentation.conclusion.summary.contains("可评估状态"))
        #expect(presentation.risksAndLimitations.allSatisfy {
            !$0.evidence.isEmpty && $0.evidence.contains {
                $0.contains("¥") || $0.contains("%") || $0.contains("项")
            }
        })
        #expect(presentation.risksAndLimitations.allSatisfy {
            $0.summary.contains("¥")
                || $0.summary.contains("%")
                || $0.summary.contains("项")
        })
        let nextStepText = presentation.nextSteps.map(\.summary).joined(separator: " ")
        #expect(nextStepText.contains("无需重复评估"))
        #expect(nextStepText.contains("不需要重新生成"))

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
                  let output = root["output"] as? [[String: Any]] else {
                return "Responses envelope did not contain output items"
            }
            let textParts = output.compactMap { item -> String? in
                guard item["type"] as? String == "message",
                      let content = item["content"] as? [[String: Any]] else {
                    return nil
                }
                return content.first {
                    $0["type"] as? String == "output_text"
                }?["text"] as? String
            }
            guard textParts.count == 1 else {
                return "Responses envelope contained \(textParts.count) output_text parts"
            }
            let data = Data(textParts[0].utf8)
            try StrictJSONPreflight.validate(data, maximumBytes: 131_072)
            let candidate = try JSONDecoder().decode(AdvisorReportCandidate.self, from: data)
            do {
                _ = try AdvisorCandidateValidator().validate(
                    candidate: candidate,
                    against: input
                )
            } catch {
                func statements(
                    _ section: String,
                    _ values: [AdvisorStatementCandidate]
                ) -> String {
                    values.map {
                        "\(section):template=\($0.templateID.rawValue),"
                            + "metrics=[\($0.metricIDs.joined(separator: ","))],"
                            + "allocations=[\($0.allocationIDs.joined(separator: ","))],"
                            + "goals=[\($0.goalIDs.joined(separator: ","))]"
                    }.joined(separator: " | ")
                }
                let statementSummary = [
                    statements("conclusion", [candidate.conclusion]),
                    statements("support", candidate.support),
                    statements("counterevidence", candidate.counterevidence),
                    statements("advantages", candidate.advantages),
                    statements("risks", candidate.risks),
                    statements("dataGaps", candidate.dataGaps),
                    statements("triggers", candidate.triggers),
                    statements("reviewConditions", candidate.reviewConditions),
                ].filter { !$0.isEmpty }.joined(separator: " | ")
                let scenarios = candidate.scenarios.map {
                    "template=\($0.templateID.rawValue),"
                        + "kind=\($0.scenarioKind.rawValue),"
                        + "metrics=[\($0.metricIDs.joined(separator: ","))],"
                        + "allocations=[\($0.allocationIDs.joined(separator: ","))],"
                        + "goals=[\($0.goalIDs.joined(separator: ","))]"
                }.joined(separator: " | ")
                return "\(error); statements=[\(statementSummary)]; "
                    + "scenarios=[\(scenarios)]"
            }
            let rootKeys = root.keys.sorted().joined(separator: ",")
            let status = root["status"] as? String ?? "<missing-or-non-string>"
            let model = root["model"] as? String ?? "<missing-or-non-string>"
            let object = root["object"] as? String ?? "<missing-or-non-string>"
            let itemShapes = output.map { item in
                let keys = item.keys.sorted().joined(separator: "+")
                let type = item["type"] as? String ?? "<missing-or-non-string>"
                let contentShapes = (item["content"] as? [[String: Any]])?.map {
                    let partKeys = $0.keys.sorted().joined(separator: "+")
                    let partType =
                        $0["type"] as? String ?? "<missing-or-non-string>"
                    return "\(partType){\(partKeys)}"
                }.joined(separator: ",") ?? "<none>"
                return "\(type){\(keys)}[\(contentShapes)]"
            }.joined(separator: " | ")
            return "candidate validated independently; "
                + "rootKeys=[\(rootKeys)], status=\(status), model=\(model), "
                + "object=\(object), outputShapes=[\(itemShapes)]"
        } catch {
            return String(describing: error)
        }
    }

    private static func connectionRejectionReason(
        _ response: HTTPResponse
    ) -> String {
        let contentType = response.header(named: "Content-Type") ?? "<missing>"
        guard let root = try? JSONSerialization.jsonObject(with: response.body)
                as? [String: Any] else {
            return "status=\(response.statusCode), contentType=\(contentType), non-object JSON"
        }
        let keys = root.keys.sorted().joined(separator: ",")
        let id = root["id"] as? String ?? "<missing-or-non-string>"
        let object = root["object"] as? String ?? "<missing-or-non-string>"
        return "status=\(response.statusCode), contentType=\(contentType), "
            + "keys=[\(keys)], id=\(id), object=\(object)"
    }

    private static func modelListProbeReason(_ response: HTTPResponse) -> String {
        let contentType = response.header(named: "Content-Type") ?? "<missing>"
        guard let root = try? JSONSerialization.jsonObject(with: response.body)
                as? [String: Any] else {
            return "status=\(response.statusCode), contentType=\(contentType), non-object JSON"
        }
        let keys = root.keys.sorted().joined(separator: ",")
        let modelIDs = (root["data"] as? [[String: Any]])?
            .compactMap { $0["id"] as? String }
            .sorted()
            .joined(separator: ",") ?? "<missing>"
        let itemShapes = Set(
            (root["data"] as? [[String: Any]])?.map {
                let keys = $0.keys.sorted().joined(separator: "+")
                let object = $0["object"] as? String ?? "<missing-or-non-string>"
                let type = $0["type"] as? String ?? "<missing-or-non-string>"
                return "keys(\(keys));object(\(object));type(\(type))"
            } ?? []
        ).sorted().joined(separator: " | ")
        return "status=\(response.statusCode), contentType=\(contentType), "
            + "keys=[\(keys)], modelIDs=[\(modelIDs)], itemShapes=[\(itemShapes)]"
    }
}

private actor OpenAILiveRecordingHTTPClient: HTTPClient {
    private let base = URLSessionHTTPClient(redirectPolicy: .rejectAll)
    private var storedConnectionResponse: HTTPResponse?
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
        } else if request.httpMethod == "GET" {
            storedConnectionResponse = response
        }
        return response
    }

    func connectionResponse() -> HTTPResponse? { storedConnectionResponse }
    func generationResponse() -> HTTPResponse? { storedGenerationResponse }
}
