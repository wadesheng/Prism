import Foundation
import Testing
@testable import Prism

@Suite("OpenAI Responses advisor provider")
struct OpenAIResponsesAdvisorProviderTests {
    @Test("accepts one completed assistant output_text and verifies model")
    func success() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let client = RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: responseBody(candidate: candidateJSON(input))))
        let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: client)
        let result = try await provider.generateCandidate(for: input)
        #expect(result.requestModelID == "gpt-5.6-sol")
        #expect(result.responseModelID == "gpt-5.6-sol")
        #expect(result.promptVersion == 6)
        let requests = await client.requests
        #expect(requests.count == 1)
        #expect(requests[0].timeout == 90)
        #expect(requests[0].maximumBytes == 131_072)
    }

    @Test("accepts the official completed response timestamp field")
    func officialCompletedEnvelope() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let officialMessage: [String: Any] = [
            "type":"message", "id":"msg_safe", "status":"completed", "role":"assistant",
            "phase":"final_answer",
            "content":[["type":"output_text", "text":candidateJSON(input), "annotations":[], "logprobs":[]]]
        ]
        let reasoning: [String: Any] = [
            "type":"reasoning", "id":"rs_safe", "summary":[],
            "content":[], "encrypted_content":"opaque-encrypted-reasoning",
        ]
        let body = json([
            "id":"resp_safe", "object":"response", "created_at":1_700_000_000,
            "completed_at":1_700_000_001, "status":"completed", "error":NSNull(),
            "incomplete_details":NSNull(), "model":"gpt-5.6-sol",
            "output":[reasoning, officialMessage], "store":false, "background":false,
            "previous_response_id":NSNull(), "tools":[],
            "frequency_penalty":0, "presence_penalty":0,
            "moderation":NSNull(), "prompt_cache_retention":NSNull(),
            "tool_usage":[],
        ])
        let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: body)))
        _ = try await provider.generateCandidate(for: input)
    }

    @Test("rejects model mismatch refusal incomplete duplicate and unknown output")
    func maliciousEnvelopes() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let candidate = candidateJSON(input)
        let bodies: [Data] = [
            responseBody(candidate: candidate, model: "gpt-5.6-sol-latest"),
            json(["status":"completed", "model":"gpt-5.6-sol", "output":[["type":"message", "status":"completed", "role":"assistant", "content":[["type":"refusal", "refusal":"no"]]]]]),
            json(["status":"incomplete", "model":"gpt-5.6-sol", "output":[]]),
            json(["status":"completed", "model":"gpt-5.6-sol", "output":[message(candidate), message(candidate)]]),
            json(["status":"completed", "model":"gpt-5.6-sol", "output":[["type":"web_search_call"]]]),
            json(["status":"completed", "model":"gpt-5.6-sol", "output":[message(candidate)], "unexpected":true]),
            Data(#"{"status":"completed","status":"completed","model":"gpt-5.6-sol","output":[]}"#.utf8),
            responseBody(candidate: candidate.replacingOccurrences(of: "balance.netWorth", with: "forged.metric"))
        ]
        for body in bodies {
            let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: body)))
            await #expect(throws: AdvisorProviderError.self) { try await provider.generateCandidate(for: input) }
        }
    }

    @Test("Rejects invented values, probabilities, and risk states from OpenAI")
    func rejectsInventedSemantics() async throws {
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: []
        )
        let candidates = try inventedCandidates(
            input
        )
        for candidate in candidates {
            let provider =
                OpenAIResponsesAdvisorProvider(
                    credentials:
                        FixedCredential("secret"),
                    httpClient:
                        RecordingAdvisorHTTPClient(
                            response: HTTPResponse(
                                statusCode: 200,
                                headers:
                                    jsonHeaders,
                                body: responseBody(
                                    candidate:
                                        candidate
                                )
                            )
                        )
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
        }
    }

    @Test("rejects completed envelopes that contradict request state")
    func contradictoryTopLevelState() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let candidate = candidateJSON(input)
        let base: [String: Any] = [
            "object":"response", "status":"completed", "model":"gpt-5.6-sol",
            "store":false, "background":false, "previous_response_id":NSNull(),
            "tools":[], "error":NSNull(), "incomplete_details":NSNull(),
            "output":[message(candidate)]
        ]
        let mutations: [(String, Any)] = [
            ("object", "evil"), ("store", true), ("store", 0),
            ("background", true), ("background", 0),
            ("previous_response_id", "resp_prior"),
            ("tools", [["type":"web_search"]]), ("error", ["message":"hidden"]),
            ("incomplete_details", ["reason":"max_output_tokens"])
        ]
        for (key, value) in mutations {
            var root = base; root[key] = value
            let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: json(root))))
            await #expect(throws: AdvisorProviderError.self) {
                try await provider.generateCandidate(for: input)
            }
        }
    }

    @Test("validates official reasoning DTO and rejects raw or incomplete reasoning")
    func strictReasoningDTO() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let candidate = candidateJSON(input)
        let validReasoning: [String: Any] = [
            "type":"reasoning", "id":"rs_safe", "status":"completed",
            "summary":[["type":"summary_text", "text":"bounded summary"]],
            "encrypted_content":NSNull()
        ]
        let validBody = json(["status":"completed", "model":"gpt-5.6-sol", "output":[validReasoning, message(candidate)]])
        _ = try await OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: validBody))).generateCandidate(for: input)

        let invalidReasoning: [[String: Any]] = [
            ["type":"reasoning", "id":"", "status":"completed", "summary":[]],
            ["type":"reasoning", "id":"rs_safe", "status":"in_progress", "summary":[]],
            ["type":"reasoning", "id":"rs_safe", "summary":[["type":"evil", "text":"x"]]],
            ["type":"reasoning", "id":"rs_safe", "summary":[], "content":[["type":"reasoning_text", "text":"raw"]]],
            ["type":"reasoning", "id":"rs_safe", "summary":[], "encrypted_content":0]
        ]
        for reasoning in invalidReasoning {
            let body = json(["status":"completed", "model":"gpt-5.6-sol", "output":[reasoning, message(candidate)]])
            let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: body)))
            await #expect(throws: AdvisorProviderError.malformedEnvelope) {
                try await provider.generateCandidate(for: input)
            }
        }
    }

    @Test("output text metadata must be absent or empty")
    func outputTextMetadata() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let candidate = candidateJSON(input)
        for (field, value) in [("annotations", [["type":"url_citation"]] as Any), ("logprobs", [["token":"secret"]] as Any)] {
            let part: [String: Any] = ["type":"output_text", "text":candidate, field:value]
            let message: [String: Any] = ["type":"message", "status":"completed", "role":"assistant", "content":[part]]
            let body = json(["status":"completed", "model":"gpt-5.6-sol", "output":[message]])
            let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: body)))
            await #expect(throws: AdvisorProviderError.malformedEnvelope) {
                try await provider.generateCandidate(for: input)
            }
        }
    }

    @Test("accepts reasoning before the sole final message")
    func reasoningItem() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let body = json(["status":"completed", "model":"gpt-5.6-sol", "output":[["type":"reasoning", "id":"r_1", "status":"completed", "summary":[]], message(candidateJSON(input))]])
        let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: body)))
        _ = try await provider.generateCandidate(for: input)
    }

    @Test("maps transport and response byte limits")
    func transportMapping() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let cases: [(HTTPClientError, AdvisorProviderError)] = [
            (.timeout, .timeout), (.cancelled, .cancelled), (.transportUnavailable, .networkUnavailable),
            (.invalidResponse, .serviceUnavailable), (.responseTooLarge(maximumBytes: 131_072), .responseTooLarge)
        ]
        for (source, expected) in cases {
            let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(error: source))
            await #expect(throws: expected) { try await provider.generateCandidate(for: input) }
        }
        let oversized = Data(("{}" + String(repeating: " ", count: 131_071)).utf8)
        let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: oversized)))
        await #expect(throws: AdvisorProviderError.responseTooLarge) {
            try await provider.generateCandidate(for: input)
        }
    }

    @Test("maps status and transport errors without response text")
    func errorMapping() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        for (status, expected) in [(401, AdvisorProviderError.invalidKey), (403, .permissionDenied), (429, .rateLimitedOrQuota), (408, .timeout), (500, .serviceUnavailable)] {
            let client = RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: status, headers: [:], body: Data("secret server detail".utf8)))
            let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: client)
            await #expect(throws: expected) { try await provider.generateCandidate(for: input) }
        }
    }

    @Test("bounded news facts reach the provider while ID-only news fails before credentials")
    func newsInputPreflight() async throws {
        let newsInput = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            officialNewsFacts: [AdvisorTestSupport.newsFact()]
        )
        let successClient = RecordingAdvisorHTTPClient(response: HTTPResponse(
            statusCode: 200,
            headers: jsonHeaders,
            body: responseBody(candidate: candidateJSON(newsInput))
        ))
        let provider = OpenAIResponsesAdvisorProvider(
            credentials: FixedCredential("secret"),
            httpClient: successClient
        )
        _ = try await provider.generateCandidate(for: newsInput)
        #expect(await successClient.requests.count == 1)

        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [AdvisorTestSupport.newsA])
        let credentials = CountingCredential()
        let client = RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 500, headers: [:], body: Data()))
        let rejectingProvider = OpenAIResponsesAdvisorProvider(credentials: credentials, httpClient: client)
        await #expect(throws: AdvisorProviderError.invalidCandidate) {
            try await rejectingProvider.generateCandidate(for: input)
        }
        #expect(credentials.readCount == 0)
        #expect(await client.requests.isEmpty)
    }

    @Test("unordered unique structured-output citations are normalized before validation")
    func normalizesCitationOrder() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let metricIDs = input.metrics.map(\.id).sorted()
        let firstMetricID = try #require(metricIDs.first)
        let lastMetricID = try #require(metricIDs.last)
        #expect(firstMetricID != lastMetricID)
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": [
                "templateID": "overallBalance",
                "metricIDs": ["balance.netWorth"],
                "allocationIDs": [],
                "goalIDs": [],
            ],
            "support": [],
            "counterevidence": [
                [
                    "templateID": "diversificationCounterevidence",
                    "metricIDs": [],
                    "allocationIDs": ["allocation:cash"],
                    "goalIDs": [],
                ],
            ],
            "advantages": [
                [
                    "templateID": "portfolioAdvantage",
                    "metricIDs": [firstMetricID],
                    "allocationIDs": [],
                    "goalIDs": [],
                ],
            ],
            "risks": [],
            "dataGaps": [],
            "scenarios": [],
            "plans": (input.proposal?.tasks ?? []).map { task in
                [
                    "templateID": "categoryPlanExplanation",
                    "proposalTaskID": task.id,
                    "metricIDs": [],
                    "allocationIDs": [
                        "allocation:\(task.category.rawValue)",
                    ],
                    "goalIDs": [],
                ] as [String: Any]
            },
            "triggers": [
                [
                    "templateID": "reviewTrigger",
                    "metricIDs": [lastMetricID],
                    "allocationIDs": [],
                    "goalIDs": [],
                ],
                [
                    "templateID": "reviewTrigger",
                    "metricIDs": [firstMetricID],
                    "allocationIDs": [],
                    "goalIDs": [],
                ],
            ],
            "reviewConditions": [
                [
                    "templateID": "reviewCondition",
                    "metricIDs": [firstMetricID],
                    "allocationIDs": [],
                    "goalIDs": [],
                ],
            ],
            "confidence": 0.4,
        ]
        let candidateData = json(object)
        let decoded = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: candidateData
        )
        #expect(decoded.triggers.map(\.metricIDs) == [[firstMetricID], [lastMetricID]])
        _ = try AdvisorCandidateValidator().validate(
            candidate: decoded,
            against: input
        )
        let candidate = String(decoding: candidateData, as: UTF8.self)
        let client = RecordingAdvisorHTTPClient(
            response: HTTPResponse(
                statusCode: 200,
                headers: jsonHeaders,
                body: responseBody(candidate: candidate)
            )
        )
        let result = try await OpenAIResponsesAdvisorProvider(
            credentials: FixedCredential("secret"),
            httpClient: client
        ).generateCandidate(for: input)

        #expect(
            result.candidate.triggers.map(\.metricIDs)
                == [[firstMetricID], [lastMetricID]]
        )
    }

    @Test("pre-cancellation maps to provider cancelled without HTTP")
    func preCancellation() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        for operation in CancellationOperation.allCases {
            let client = RecordingAdvisorHTTPClient(response: successResponse(for: operation, input: input))
            let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: client)
            let task = Task<Void, Error> {
                withUnsafeCurrentTask { $0?.cancel() }
                try await operation.run(provider: provider, input: input)
            }
            await #expect(throws: AdvisorProviderError.cancelled) { try await task.value }
            #expect(await client.requests.isEmpty)
        }
    }

    @Test("cancellation during detached credential read performs no HTTP")
    func credentialReadCancellation() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        for operation in CancellationOperation.allCases {
            let credentials = BlockingCredential()
            let client = RecordingAdvisorHTTPClient(response: successResponse(for: operation, input: input))
            let provider = OpenAIResponsesAdvisorProvider(credentials: credentials, httpClient: client)
            let task = Task<Void, Error> { try await operation.run(provider: provider, input: input) }
            #expect(await credentials.waitUntilStarted())
            task.cancel()
            credentials.release()
            await #expect(throws: AdvisorProviderError.cancelled) { try await task.value }
            #expect(await client.requests.isEmpty)
        }
    }

    @Test("successful generation and connection require JSON content type")
    func contentType() async throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        for operation in CancellationOperation.allCases {
            for headers in [[:], ["Content-Type":"text/plain"]] {
                let response = successResponse(for: operation, input: input, headers: headers)
                let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(response: response))
                await #expect(throws: AdvisorProviderError.malformedEnvelope) {
                    try await operation.run(provider: provider, input: input)
                }
            }
            let valid = successResponse(
                for: operation, input: input,
                headers: ["cOnTeNt-TyPe":"Application/JSON; charset=utf-8; profile=safe"]
            )
            let provider = OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: RecordingAdvisorHTTPClient(response: valid))
            try await operation.run(provider: provider, input: input)
        }
    }

    @Test("connection test sends no body and requires exact model identity")
    func connection() async throws {
        let body = json(["id":"gpt-5.6-sol", "object":"model"])
        let client = RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: body))
        try await OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: client).testConnection()
        let request = try #require(await client.requests.first?.request)
        #expect(request.httpMethod == "GET")
        #expect(request.httpBody == nil)
        #expect(request.url == OpenAIAdvisorConfiguration.modelEndpoint)

        let mismatch = RecordingAdvisorHTTPClient(response: HTTPResponse(statusCode: 200, headers: jsonHeaders, body: json(["id":"other", "object":"model"])))
        await #expect(throws: AdvisorProviderError.malformedEnvelope) {
            try await OpenAIResponsesAdvisorProvider(credentials: FixedCredential("secret"), httpClient: mismatch).testConnection()
        }
    }

    @Test("connection test uses the configured compatible API root")
    func customBaseURLConnection() async throws {
        let resolvedBaseURL =
            try OpenAIAdvisorConfiguration.normalizedCustomBaseURL(
                from: "http://gateway.example.com/openai/v1"
            )
        let baseURL = try #require(
            resolvedBaseURL
        )
        let factory = OpenAIAdvisorRequestFactory(
            endpointState: OpenAIAdvisorEndpointState(customBaseURL: baseURL)
        )
        let client = RecordingAdvisorHTTPClient(
            response: HTTPResponse(
                statusCode: 200,
                headers: jsonHeaders,
                body: json([
                    "object": "list",
                    "data": [
                        [
                            "id": "gpt-5.6-sol",
                            "type": "model",
                            "created_at": "2026-07-28T00:00:00Z",
                            "display_name": "GPT-5.6 Sol",
                        ],
                    ],
                ])
            )
        )
        let provider = OpenAIResponsesAdvisorProvider(
            credentials: FixedCredential("secret"),
            httpClient: client,
            requestFactory: factory
        )

        try await provider.testConnection()

        let request = try #require(await client.requests.first?.request)
        #expect(
            request.url
                == URL(
                    string: "http://gateway.example.com/openai/v1/models"
                )
        )
    }

    @Test("custom API root connection requires the fixed model in the model list")
    func customBaseURLRequiresFixedModel() async throws {
        let resolvedBaseURL =
            try OpenAIAdvisorConfiguration.normalizedCustomBaseURL(
                from: "http://gateway.example.com/openai/v1"
            )
        let baseURL = try #require(resolvedBaseURL)
        let factory = OpenAIAdvisorRequestFactory(
            endpointState: OpenAIAdvisorEndpointState(customBaseURL: baseURL)
        )
        let client = RecordingAdvisorHTTPClient(
            response: HTTPResponse(
                statusCode: 200,
                headers: jsonHeaders,
                body: json([
                    "object": "list",
                    "data": [
                        ["id": "other-model", "object": "model"],
                    ],
                ])
            )
        )
        let provider = OpenAIResponsesAdvisorProvider(
            credentials: FixedCredential("secret"),
            httpClient: client,
            requestFactory: factory
        )

        await #expect(throws: AdvisorProviderError.malformedEnvelope) {
            try await provider.testConnection()
        }
    }

    private func candidateJSON(_ input: AdvisorAnalysisInput) -> String {
        let metricID = input.metrics[0].id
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
        var risks: [[String: Any]] = []
        if input.metrics.contains(where: { $0.id.hasPrefix("stress.") }) {
            risks.append([
                "templateID": "configuredStressRisk",
                "metricIDs": ["stress.impact.netWorthChange"],
                "allocationIDs": [],
                "goalIDs": [],
                "officialNewsItemIDs": [],
            ])
        }
        if let newsID = input.officialNewsItemIDs.first {
            risks.append([
                "templateID": "newsScenarioInference",
                "metricIDs": [metricID],
                "allocationIDs": [],
                "goalIDs": [],
                "officialNewsItemIDs": [newsID],
            ])
        }
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": ["templateID": "overallBalance", "metricIDs": [metricID],
                           "allocationIDs": [], "goalIDs": []],
            "support": [], "counterevidence": [[
                "templateID": "diversificationCounterevidence",
                "metricIDs": [],
                "allocationIDs": ["allocation:cash"],
                "goalIDs": [],
                "officialNewsItemIDs": [],
            ]],
            "advantages": [["templateID": "portfolioAdvantage", "metricIDs": [metricID],
                            "allocationIDs": [], "goalIDs": []]],
            "risks": risks,
            "dataGaps": [],
            "scenarios": [],
            "plans": plans,
            "triggers": [["templateID": "reviewTrigger", "metricIDs": [metricID],
                          "allocationIDs": [], "goalIDs": []]],
            "reviewConditions": [["templateID": "reviewCondition", "metricIDs": [metricID],
                                  "allocationIDs": [], "goalIDs": []]],
            "confidence": 0.4,
        ]
        return String(decoding: Self.json(object), as: UTF8.self)
    }

    private func inventedCandidates(
        _ input: AdvisorAnalysisInput
    ) throws -> [String] {
        let data = Data(
            candidateJSON(input).utf8
        )
        let base = try #require(
            JSONSerialization.jsonObject(
                with: data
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
    private func responseBody(candidate: String, model: String = "gpt-5.6-sol") -> Data { Self.json(["status":"completed", "model":model, "output":[message(candidate)]]) }
    private var jsonHeaders: [String: String] { ["Content-Type":"application/json"] }
    private func message(_ candidate: String) -> [String: Any] { ["type":"message", "status":"completed", "role":"assistant", "content":[["type":"output_text", "text":candidate]]] }
    private func json(_ object: Any) -> Data { Self.json(object) }
    private static func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) }

    private func successResponse(
        for operation: CancellationOperation,
        input: AdvisorAnalysisInput,
        headers: [String: String] = ["Content-Type":"application/json"]
    ) -> HTTPResponse {
        let body = switch operation {
        case .generate: responseBody(candidate: candidateJSON(input))
        case .connection: json(["id":"gpt-5.6-sol", "object":"model"])
        }
        return HTTPResponse(statusCode: 200, headers: headers, body: body)
    }
}

private enum CancellationOperation: CaseIterable {
    case generate, connection
    func run(provider: OpenAIResponsesAdvisorProvider, input: AdvisorAnalysisInput) async throws {
        switch self {
        case .generate: _ = try await provider.generateCandidate(for: input)
        case .connection: try await provider.testConnection()
        }
    }
}

private struct FixedCredential: AdvisorCredentialManaging {
    let value: String
    init(_ value: String) { self.value = value }
    func apiKey() throws -> String { value }
    func save(_ apiKey: String) throws {}
    func delete() throws {}
}
private final class CountingCredential: AdvisorCredentialManaging, @unchecked Sendable {
    private let lock = NSLock(); private var count = 0
    var readCount: Int { lock.withLock { count } }
    func apiKey() throws -> String { lock.withLock { count += 1 }; return "secret" }
    func save(_ apiKey: String) throws {}; func delete() throws {}
}
private final class BlockingCredential: AdvisorCredentialManaging, @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var started = false
    func apiKey() throws -> String {
        lock.withLock { started = true }
        gate.wait()
        return "secret"
    }
    func save(_ apiKey: String) throws {}
    func delete() throws {}
    func release() { gate.signal() }
    func waitUntilStarted() async -> Bool {
        for _ in 0..<10_000 {
            if lock.withLock({ started }) { return true }
            await Task.yield()
        }
        return false
    }
}
private actor RecordingAdvisorHTTPClient: HTTPClient {
    struct Entry: Sendable { let request: URLRequest; let timeout: TimeInterval; let maximumBytes: Int }
    let result: Result<HTTPResponse, HTTPClientError>; private(set) var requests: [Entry] = []
    init(response: HTTPResponse) { result = .success(response) }
    init(error: HTTPClientError) { result = .failure(error) }
    func send(_ request: URLRequest, timeout: TimeInterval, maximumResponseBytes: Int) async throws -> HTTPResponse {
        requests.append(Entry(request: request, timeout: timeout, maximumBytes: maximumResponseBytes)); return try result.get()
    }
}
