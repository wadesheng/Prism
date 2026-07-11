import Foundation
import Testing
@testable import Prism

@Suite("Loopback-only Ollama brief provider")
struct OllamaBriefProviderTests {
    @Test("Allows only explicit HTTP loopback endpoints")
    func endpointPolicy() throws {
        for raw in [
            "http://192.168.1.8:11434", "https://127.0.0.1:11434",
            "http://ollama.local:11434", "http://127.0.0.1:11434/path",
            "http://user@localhost:11434"
        ] {
            #expect(throws: OllamaConfigurationError.nonLoopbackEndpoint) {
                _ = try OllamaConfiguration(endpoint: URL(string: raw)!, model: "qwen3:8b")
            }
        }
        for raw in [
            "http://localhost:11434", "http://127.0.0.1:11434", "http://[::1]:11434"
        ] {
            _ = try OllamaConfiguration(endpoint: URL(string: raw)!, model: "qwen3:8b")
        }
    }

    @Test("Sends bounded structured input to the local chat endpoint")
    func structuredGeneration() async throws {
        let response = try responseData(content: outputJSON)
        let client = OllamaHTTPClientStub(result: .success(HTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            body: response,
            finalURL: URL(string: "http://127.0.0.1:11434/api/chat")
        )))
        let provider = OllamaBriefProvider(
            httpClient: client,
            configuration: try OllamaConfiguration(
                endpoint: URL(string: "http://127.0.0.1:11434")!, model: "qwen3:8b"
            ),
            now: { Date(timeIntervalSince1970: 1_783_741_200) }
        )

        let output = try await provider.generate(input: try fixtureInput())
        #expect(output.modelID == "qwen3:8b")
        #expect(output.schemaVersion == 1)
        let request = try #require(await client.lastRequest)
        #expect(request.url?.absoluteString == "http://127.0.0.1:11434/api/chat")
        #expect(request.httpMethod == "POST")
        #expect(await client.lastTimeout == 90)
        #expect(await client.lastMaximumResponseBytes == 65_536)
        let body = try #require(request.httpBody)
        let object = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(object["stream"] as? Bool == false)
        #expect(object["format"] is [String: Any])
        let messages = try #require(object["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        #expect((messages[0]["content"] as? String)?.contains("untrusted data") == true)
        #expect((messages[1]["content"] as? String)?.contains(fixtureNewsID) == true)
    }

    @Test("Rejects malformed, oversized-input and transport failures without fallback")
    func failsClosed() async throws {
        let invalidClient = OllamaHTTPClientStub(result: .success(HTTPResponse(
            statusCode: 200, headers: [:], body: Data("not json".utf8)
        )))
        let invalidProvider = try provider(client: invalidClient)
        await #expect(throws: OllamaBriefProviderError.malformedResponse) {
            _ = try await invalidProvider.generate(input: try fixtureInput())
        }

        for failure in [HTTPClientError.timeout, .cancelled, .responseTooLarge(maximumBytes: 65_536)] {
            let client = OllamaHTTPClientStub(result: .failure(failure))
            let provider = try self.provider(client: client)
            do {
                _ = try await provider.generate(input: try fixtureInput())
                Issue.record("Expected a local provider failure")
            } catch {
                #expect(await client.requestCount == 1)
                #expect(error is OllamaBriefProviderError)
            }
        }
    }

    @Test("Rejects a valid but over-budget analysis input before network access")
    func rejectsOversizedInput() async throws {
        let client = OllamaHTTPClientStub(result: .failure(.transportUnavailable))
        let provider = try self.provider(client: client)
        let items = try (0..<20).map { index in
            try BriefAnalysisNewsItem(
                id: String(format: "%064x", index + 1),
                title: "Official item \(index)",
                excerpt: String(repeating: "x", count: 4_096),
                sourceName: "Official",
                publishedAt: Date(timeIntervalSince1970: 1_783_737_600)
            )
        }
        let input = try BriefAnalysisInput(
            newsItems: items, exposures: [], metrics: [],
            maximumAllowedConfidence: Decimal(string: "0.8")!,
            generatedAt: Date(timeIntervalSince1970: 1_783_741_200)
        )
        await #expect(throws: OllamaBriefProviderError.inputTooLarge) {
            _ = try await provider.generate(input: input)
        }
        #expect(await client.requestCount == 0)
    }

    private func provider(client: OllamaHTTPClientStub) throws -> OllamaBriefProvider {
        OllamaBriefProvider(
            httpClient: client,
            configuration: try OllamaConfiguration(
                endpoint: URL(string: "http://localhost:11434")!, model: "qwen3:8b"
            )
        )
    }

    private func fixtureInput() throws -> BriefAnalysisInput {
        try BriefAnalysisInput(
            newsItems: [BriefAnalysisNewsItem(
                id: fixtureNewsID, title: "Decision", excerpt: "Rate unchanged.",
                sourceName: "Official", publishedAt: Date(timeIntervalSince1970: 1_783_737_600)
            )],
            exposures: [BriefAnalysisExposure(id: "asset:cash", displayName: "Cash", kind: "asset")],
            metrics: [], maximumAllowedConfidence: Decimal(string: "0.8")!,
            generatedAt: Date(timeIntervalSince1970: 1_783_741_200)
        )
    }

    private func responseData(content: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "model": "qwen3:8b",
            "message": ["role": "assistant", "content": content],
            "done": true
        ])
    }

    private var outputJSON: String {
        """
        {"schemaVersion":1,"sourceReportedFacts":[],"sourceOpinions":[],"inferences":[{"text":"The decision may affect cash exposure.","supportingNewsItemIDs":["\(fixtureNewsID)"],"counterevidenceNewsItemIDs":[],"exposureIDs":["asset:cash"],"metricIDs":[]}],"advantages":[],"risks":[],"dataGaps":["Limited evidence."],"confidence":0.6}
        """
    }

    private var fixtureNewsID: String { String(repeating: "a", count: 64) }
}

private actor OllamaHTTPClientStub: HTTPClient {
    private let result: Result<HTTPResponse, HTTPClientError>
    private(set) var lastRequest: URLRequest?
    private(set) var lastTimeout: TimeInterval?
    private(set) var lastMaximumResponseBytes: Int?
    private(set) var requestCount = 0

    init(result: Result<HTTPResponse, HTTPClientError>) { self.result = result }

    func send(
        _ request: URLRequest,
        timeout: TimeInterval,
        maximumResponseBytes: Int
    ) async throws -> HTTPResponse {
        requestCount += 1
        lastRequest = request
        lastTimeout = timeout
        lastMaximumResponseBytes = maximumResponseBytes
        return try result.get()
    }
}
