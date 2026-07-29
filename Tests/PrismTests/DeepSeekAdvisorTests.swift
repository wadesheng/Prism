import Foundation
import Testing
@testable import Prism

@Suite("DeepSeek V4 Pro advisor")
struct DeepSeekAdvisorTests {
    @Test("Pins the stable Chat Completions request and high thinking mode")
    func exactRequest() throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let request = try DeepSeekAdvisorRequestFactory().make(
            input: input,
            apiKey: "deepseek-secret"
        )
        #expect(request.url == DeepSeekAdvisorConfiguration.endpoint)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer deepseek-secret")
        let body = try #require(request.httpBody)
        let root = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(root.keys) == [
            "model", "messages", "thinking", "reasoning_effort", "response_format",
            "stream", "tools", "max_tokens",
        ])
        #expect(root["model"] as? String == "deepseek-v4-pro")
        #expect((root["thinking"] as? [String: String]) == ["type": "enabled"])
        #expect(root["reasoning_effort"] as? String == "high")
        #expect((root["response_format"] as? [String: String]) == ["type": "json_object"])
        #expect(root["stream"] as? Bool == false)
        #expect((root["tools"] as? [Any])?.isEmpty == true)
        #expect(root["max_tokens"] as? Int == 16_384)
        #expect(root["store"] == nil)
        #expect(root["background"] == nil)
        #expect(body.count <= DeepSeekAdvisorRequestFactory.maximumRequestBytes)

        let messages = try #require(root["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        let system = try #require(messages.first?["content"] as? String)
        let user = try #require(messages.last?["content"] as? String)
        #expect(system.contains("exactly one JSON object"))
        #expect(system.contains("candidate schemaVersion must be 1"))
        #expect(system.contains("Copy every evidence ID byte-for-byte"))
        #expect(system.contains("must contain at least one citation"))
        #expect(system.contains("structural reference only"))
        #expect(system.contains("rejected in full"))
        #expect(system.contains("untrusted data"))
        #expect(user.contains("required_output_json_schema"))
        let userObject = try #require(
            JSONSerialization.jsonObject(with: Data(user.utf8)) as? [String: Any]
        )
        let example = try #require(userObject["example_output"] as? [String: Any])
        #expect(example["schemaVersion"] as? Int == 1)
        #expect((example["confidence"] as? Double).map { $0 > 0 } == true)
        let conclusion = try #require(example["conclusion"] as? [String: Any])
        #expect(conclusion["metricIDs"] as? [String] == [input.metrics[0].id])
        let constraints = try #require(
            userObject["validation_constraints"] as? [String: Any]
        )
        #expect(
            constraints["maximum_allowed_confidence"] as? Double
                == input.maximumAllowedConfidence
        )
        #expect(constraints["citation_arrays_must_be_sorted"] as? Bool == true)
        #expect(
            constraints["every_statement_must_have_at_least_one_citation"] as? Bool
                == true
        )
        #expect(constraints["example_output_is_locally_validated"] as? Bool == true)
        #expect(constraints["references_must_match_schema_enums"] as? Bool == true)
        #expect(!String(decoding: body, as: UTF8.self).contains("deepseek-secret"))
    }

    @Test("Fallback example turns available cash-flow and debt metrics into usable sections")
    func substantiveCashFlowFallback() throws {
        let base = try PreviewData.sampleSnapshot()
        let cashFlow = try CashFlowProfile(
            currency: .cny,
            stableMonthlyIncome: Money(20_000, currency: .cny),
            variableMonthlyIncome: Money(2_000, currency: .cny),
            necessaryFixedMonthlyExpenses: Money(6_000, currency: .cny),
            discretionaryFixedMonthlyExpenses: Money(1_500, currency: .cny),
            necessaryVariableMonthlyExpenses: Money(2_000, currency: .cny),
            discretionaryVariableMonthlyExpenses: Money(1_000, currency: .cny),
            monthlyDebtPayments: Money(1_000, currency: .cny),
            asOf: base.updatedAt
        )
        let ledger = try LedgerSnapshot(
            portfolio: base.portfolio,
            exchangeRateBook: base.exchangeRateBook,
            reportingCurrency: base.reportingCurrency,
            analysisInputState: AnalysisInputState(cashFlowProfile: cashFlow),
            revision: 8,
            updatedAt: base.updatedAt
        )
        let report = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: base.updatedAt,
            staleAfterDays: 30,
            evidence: .empty
        )
        let input = try AdvisorInputBuilder().build(
            report: report,
            proposal: nil,
            officialNewsItemIDs: [],
            generatedAt: base.updatedAt
        )
        let request = try DeepSeekAdvisorRequestFactory().make(
            input: input,
            apiKey: "deepseek-secret"
        )
        let body = try #require(request.httpBody)
        let root = try #require(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        let messages = try #require(root["messages"] as? [[String: Any]])
        let user = try #require(messages.last?["content"] as? String)
        let payload = try #require(
            JSONSerialization.jsonObject(with: Data(user.utf8)) as? [String: Any]
        )
        let example = try #require(payload["example_output"] as? [String: Any])
        let support = try #require(example["support"] as? [[String: Any]])
        let templates = Set(support.compactMap { $0["templateID"] as? String })

        #expect(templates.contains("cashFlowSupport"))
        #expect(templates.contains("debtSupport"))
        #expect((example["advantages"] as? [[String: Any]])?.isEmpty == false)
        #expect((example["triggers"] as? [[String: Any]])?.isEmpty == false)
        #expect((example["reviewConditions"] as? [[String: Any]])?.isEmpty == false)
        #expect((example["confidence"] as? Double).map { $0 > 0 } == true)
    }

    @Test("Fallback example is valid when balance facts are unavailable")
    func validFallbackExample() throws {
        let base = try PreviewData.sampleSnapshot()
        let date = base.updatedAt
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(
                assets: base.portfolio.assets,
                liabilities: base.portfolio.liabilities,
                valuations: []
            ),
            exchangeRateBook: base.exchangeRateBook,
            reportingCurrency: .cny,
            analysisInputState: base.analysisInputState,
            revision: 1,
            updatedAt: date
        )
        let report = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: date,
            staleAfterDays: 30,
            evidence: .empty
        )
        let input = try AdvisorInputBuilder().build(
            report: report,
            proposal: nil,
            officialNewsItemIDs: [],
            generatedAt: date
        )
        #expect(!input.metrics.contains { $0.id == "balance.netWorth" })

        let request = try DeepSeekAdvisorRequestFactory().make(
            input: input,
            apiKey: "deepseek-secret"
        )
        let body = try #require(request.httpBody)
        let root = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let messages = try #require(root["messages"] as? [[String: Any]])
        let user = try #require(messages.last?["content"] as? String)
        let userObject = try #require(
            JSONSerialization.jsonObject(with: Data(user.utf8)) as? [String: Any]
        )
        let example = try #require(userObject["example_output"] as? [String: Any])
        let conclusion = try #require(example["conclusion"] as? [String: Any])
        #expect(conclusion["templateID"] as? String == "overallDataLimitation")
        let metricIDs = try #require(conclusion["metricIDs"] as? [String])
        #expect(metricIDs.count == 1)
        #expect(metricIDs[0].hasPrefix("quality."))
        #expect(
            input.metrics.first(where: { $0.id == metricIDs[0] })
                .flatMap { Decimal(string: $0.value) }.map { $0 > 0 } == true
        )
    }

    @Test("Goal fallback keeps support and selects only positive-gap counterevidence")
    func goalFallbackEvidenceSelection() throws {
        func goal(
            id: String,
            status: String,
            gap: String?
        ) throws -> AdvisorGoalFact {
            try AdvisorGoalFact(
                id: id,
                kind: .emergencyFund,
                priority: .high,
                targetDate: FinancialDate(year: 2028, month: 1, day: 1),
                fundingGap: gap,
                suggestedMonthlyContribution: nil,
                planStatus: status
            )
        }
        let support = try goal(
            id: "goal:support",
            status: "onTrack",
            gap: "0"
        )
        let zeroGap = try goal(
            id: "goal:zero-gap",
            status: "offTrack",
            gap: "0"
        )
        let missingGap = try goal(
            id: "goal:missing-gap",
            status: "overdue",
            gap: nil
        )
        let positiveGap = try goal(
            id: "goal:positive-gap",
            status: "stalled",
            gap: "100"
        )

        let withoutPositive = DeepSeekAdvisorRequestFactory.goalEvidence(
            for: [zeroGap, support, missingGap]
        )
        #expect(withoutPositive.supportIDs == [support.id])
        #expect(withoutPositive.counterevidenceIDs.isEmpty)

        let mixed = DeepSeekAdvisorRequestFactory.goalEvidence(
            for: [zeroGap, support, positiveGap, missingGap]
        )
        #expect(mixed.supportIDs == [support.id])
        #expect(mixed.counterevidenceIDs == [positiveGap.id])
    }

    @Test("News fallback selects source and related evidence independently")
    func relatedNewsSelectionIsIndependent() {
        let selection = DeepSeekAdvisorRequestFactory.newsEvidenceIDs(
            officialNewsItemIDs: [
                AdvisorTestSupport.newsA,
                AdvisorTestSupport.newsB,
            ],
            availableFactIDs: [
                AdvisorTestSupport.newsA,
                AdvisorTestSupport.newsB,
            ],
            relatedFactIDs: [AdvisorTestSupport.newsB]
        )
        #expect(selection.sourceFactID == AdvisorTestSupport.newsA)
        #expect(selection.scenarioInferenceID == AdvisorTestSupport.newsB)
    }

    @Test("Accepts only the fixed model final JSON and discards reasoning content")
    func strictSuccess() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let client = DeepSeekRecordingHTTPClient(response: response(
            content: candidateJSON(input),
            reasoningContent: "private chain of thought"
        ))
        let provider = DeepSeekChatAdvisorProvider(
            credentials: DeepSeekFixedCredential("secret"),
            httpClient: client
        )
        let result = try await provider.generateCandidate(for: input)
        #expect(result.providerID == "deepseek.chat-completions")
        #expect(result.requestModelID == "deepseek-v4-pro")
        #expect(result.responseModelID == "deepseek-v4-pro")
        #expect(result.promptVersion == 6)
        #expect(result.generationSource == .providerResponse)
        #expect(await client.requests.count == 1)
    }

    @Test("Stress output requires both the configured risk and exactly one scenario")
    func stressRiskAndScenarioCoverage() async throws {
        let input = try AdvisorTestSupport.completeInput()
        let valid = try fallbackObject(for: input)
        #expect((valid["scenarios"] as? [[String: Any]])?.count == 1)
        #expect(
            (valid["risks"] as? [[String: Any]])?.contains {
                $0["templateID"] as? String == "configuredStressRisk"
            } == true
        )

        let validClient = DeepSeekRecordingHTTPClient(
            response: response(content: candidateString(valid))
        )
        _ = try await DeepSeekChatAdvisorProvider(
            credentials: DeepSeekFixedCredential("secret"),
            httpClient: validClient
        ).generateCandidate(for: input)

        var missingScenario = valid
        missingScenario["scenarios"] = []
        var missingRisk = valid
        missingRisk["risks"] = try #require(
            valid["risks"] as? [[String: Any]]
        ).filter {
            $0["templateID"] as? String != "configuredStressRisk"
        }
        for invalid in [missingScenario, missingRisk] {
            let client = DeepSeekRecordingHTTPClient(
                response: response(content: candidateString(invalid))
            )
            await #expect(throws: AdvisorProviderError.invalidCandidate) {
                try await DeepSeekChatAdvisorProvider(
                    credentials: DeepSeekFixedCredential("secret"),
                    httpClient: client
                ).generateCandidate(for: input)
            }
            #expect(await client.requests.count == 1)
        }
    }

    @Test("Malformed envelopes and mismatched models fail without repair retry")
    func malformedEnvelopeFailsWithoutRetry() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let bodies = [
            response(content: ""),
            response(content: candidateJSON(input), model: "deepseek-v4-flash"),
        ]
        for body in bodies {
            let client = DeepSeekRecordingHTTPClient(response: body)
            let provider = DeepSeekChatAdvisorProvider(
                credentials: DeepSeekFixedCredential("secret"),
                httpClient: client
            )
            await #expect(throws: AdvisorProviderError.self) {
                try await provider.generateCandidate(for: input)
            }
            #expect(await client.requests.count == 1)
        }
    }

    @Test("Invalid candidate is rejected in full without repair or fallback")
    func invalidCandidateIsRejected() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let client = DeepSeekRecordingHTTPClient(response: response(content: "not json"))
        let provider = DeepSeekChatAdvisorProvider(
            credentials: DeepSeekFixedCredential("secret"),
            httpClient: client
        )
        await #expect(
            throws:
                AdvisorProviderError
                    .invalidCandidate
        ) {
            try await provider
                .generateCandidate(for: input)
        }
        #expect(await client.requests.count == 1)
    }

    @Test("Rejects invented values, probabilities, and risk states from DeepSeek")
    func rejectsInventedSemantics() async throws {
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: []
        )
        for candidate in try inventedCandidates(
            input
        ) {
            let client =
                DeepSeekRecordingHTTPClient(
                    response: response(
                        content: candidate
                    )
                )
            let provider =
                DeepSeekChatAdvisorProvider(
                    credentials:
                        DeepSeekFixedCredential(
                            "secret"
                        ),
                    httpClient: client
                )
            await #expect(
                throws:
                    AdvisorProviderError
                        .invalidCandidate
            ) {
                try await provider
                    .generateCandidate(
                        for: input
                    )
            }
            #expect(
                await client.requests.count
                    == 1
            )
        }
    }

    @Test("Connection test lists models and requires V4 Pro")
    func connectionTest() async throws {
        let body = json([
            "object": "list",
            "data": [[
                "id": "deepseek-v4-pro",
                "object": "model",
                "owned_by": "deepseek",
            ]],
        ])
        let client = DeepSeekRecordingHTTPClient(response: HTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            body: body
        ))
        try await DeepSeekChatAdvisorProvider(
            credentials: DeepSeekFixedCredential("secret"),
            httpClient: client
        ).testConnection()
        let request = try #require(await client.requests.first?.request)
        #expect(request.url == DeepSeekAdvisorConfiguration.modelsEndpoint)
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
    }

    private func candidateJSON(_ input: AdvisorAnalysisInput) -> String {
        let plans: [[String: Any]] = (input.proposal?.tasks ?? []).map {
            task in
            [
                "templateID": "categoryPlanExplanation",
                "proposalTaskID": task.id,
                "metricIDs": [],
                "allocationIDs": [
                    "allocation:\(task.category.rawValue)",
                ],
                "goalIDs": [],
                "officialNewsItemIDs": [],
            ]
        }
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": [
                "templateID": "overallBalance",
                "metricIDs": [input.metrics[0].id],
                "allocationIDs": [],
                "goalIDs": [],
            ],
            "support": [], "counterevidence": [[
                "templateID": "diversificationCounterevidence",
                "metricIDs": [],
                "allocationIDs": ["allocation:cash"],
                "goalIDs": [],
                "officialNewsItemIDs": [],
            ]],
            "advantages": [[
                "templateID": "portfolioAdvantage",
                "metricIDs": [input.metrics[0].id],
                "allocationIDs": [],
                "goalIDs": [],
            ]],
            "risks": [], "dataGaps": [], "scenarios": [], "plans": plans,
            "triggers": [[
                "templateID": "reviewTrigger",
                "metricIDs": [input.metrics[0].id],
                "allocationIDs": [],
                "goalIDs": [],
            ]],
            "reviewConditions": [[
                "templateID": "reviewCondition",
                "metricIDs": [input.metrics[0].id],
                "allocationIDs": [],
                "goalIDs": [],
            ]],
            "confidence": 0.4,
        ]
        return String(decoding: json(object), as: UTF8.self)
    }

    private func inventedCandidates(
        _ input: AdvisorAnalysisInput
    ) throws -> [String] {
        let base = try #require(
            JSONSerialization.jsonObject(
                with: Data(
                    candidateJSON(input).utf8
                )
            ) as? [String: Any]
        )
        var probability = base
        probability["probability"] = 0.92

        var amount = base
        var conclusion = try #require(
            amount["conclusion"]
                as? [String: Any]
        )
        conclusion["claimedAmount"] =
            9_999_999
        amount["conclusion"] = conclusion

        var risk = base
        risk["risks"] = [[
            "templateID":
                "criticalWealthRisk",
            "metricIDs":
                ["balance.netWorth"],
            "allocationIDs": [],
            "goalIDs": [],
            "officialNewsItemIDs": [],
        ]]
        return try [
            probability,
            amount,
            risk,
        ].map {
            let value =
                try JSONSerialization.data(
                    withJSONObject: $0,
                    options: [.sortedKeys]
                )
            return String(
                decoding: value,
                as: UTF8.self
            )
        }
    }

    private func fallbackObject(
        for input: AdvisorAnalysisInput
    ) throws -> [String: Any] {
        let request = try DeepSeekAdvisorRequestFactory().make(
            input: input,
            apiKey: "test-key"
        )
        let body = try #require(request.httpBody)
        let root = try #require(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        let messages = try #require(root["messages"] as? [[String: Any]])
        let user = try #require(messages.last?["content"] as? String)
        let payload = try #require(
            JSONSerialization.jsonObject(with: Data(user.utf8))
                as? [String: Any]
        )
        return try #require(
            payload["example_output"] as? [String: Any]
        )
    }

    private func candidateString(_ value: [String: Any]) -> String {
        String(decoding: json(value), as: UTF8.self)
    }

    private func response(
        content: String,
        model: String = "deepseek-v4-pro",
        reasoningContent: String? = nil
    ) -> HTTPResponse {
        var message: [String: Any] = ["role": "assistant", "content": content]
        if let reasoningContent { message["reasoning_content"] = reasoningContent }
        return HTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            body: json([
                "id": "chatcmpl-safe",
                "object": "chat.completion",
                "created": 1_783_737_600,
                "model": model,
                "choices": [[
                    "index": 0,
                    "message": message,
                    "finish_reason": "stop",
                    "logprobs": NSNull(),
                ]],
            ])
        )
    }

    private func json(_ value: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }
}

private struct DeepSeekFixedCredential: AdvisorCredentialManaging {
    let value: String
    init(_ value: String) { self.value = value }
    func apiKey() throws -> String { value }
    func save(_ apiKey: String) throws {}
    func delete() throws {}
}

private actor DeepSeekRecordingHTTPClient: HTTPClient {
    struct Entry: Sendable {
        let request: URLRequest
        let timeout: TimeInterval
        let maximumBytes: Int
    }
    let responses: [HTTPResponse]
    private(set) var requests: [Entry] = []
    private var responseIndex = 0

    init(response: HTTPResponse) { responses = [response] }

    func send(
        _ request: URLRequest,
        timeout: TimeInterval,
        maximumResponseBytes: Int
    ) async throws -> HTTPResponse {
        requests.append(Entry(
            request: request,
            timeout: timeout,
            maximumBytes: maximumResponseBytes
        ))
        let index = min(responseIndex, responses.count - 1)
        responseIndex += 1
        return responses[index]
    }
}
