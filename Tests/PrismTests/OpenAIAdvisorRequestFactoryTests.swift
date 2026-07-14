import Foundation
import Testing
@testable import Prism

@Suite("OpenAI advisor request factory")
struct OpenAIAdvisorRequestFactoryTests {
    @Test("builds exact stored-false structured Responses request")
    func exactRequest() throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [])
        let request = try OpenAIAdvisorRequestFactory().make(input: input, apiKey: "top-secret-key")
        #expect(request.url == OpenAIAdvisorConfiguration.endpoint)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer top-secret-key")
        let body = try #require(request.httpBody)
        let root = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(root.keys) == ["model", "reasoning", "store", "stream", "background", "tools", "max_output_tokens", "instructions", "input", "text"])
        #expect(root["model"] as? String == "gpt-5.6-terra")
        #expect(root["store"] as? Bool == false)
        #expect(root["background"] as? Bool == false)
        #expect(root["stream"] as? Bool == false)
        #expect((root["tools"] as? [Any])?.isEmpty == true)
        #expect((root["reasoning"] as? [String: String]) == ["effort": "medium"])
        let instructions = try #require(root["instructions"] as? String)
        #expect(instructions.contains("candidate v2"))
        for required in [
            "anonymous and aggregated", "account names", "institution names",
            "financial identifiers", "internal UUIDs", "transfer details",
        ] {
            #expect(instructions.contains(required))
        }
        let text = try #require(root["text"] as? [String: Any])
        let format = try #require(text["format"] as? [String: Any])
        #expect(format["name"] as? String == "prism_advisor_candidate_v2")
        #expect(!String(decoding: body, as: UTF8.self).contains("top-secret-key"))
        #expect(body.count <= 65_536)
        let inputItems = try #require(root["input"] as? [[String: Any]])
        let content = try #require(inputItems.first?["content"] as? [[String: Any]])
        let sentText = try #require(content.first?["text"] as? String)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        #expect(Data(sentText.utf8) == (try encoder.encode(input)))
        for forbidden in ["previous_response_id", "conversation", "metadata", "include", "file_search", "web_search", "mcp", "input_image", "input_file"] {
            #expect(root[forbidden] == nil)
        }
    }

    @Test("rejects news before credential or networking boundary")
    func rejectsNews() throws {
        let input = try AdvisorTestSupport.input(officialNewsItemIDs: [AdvisorTestSupport.newsA])
        #expect(throws: AdvisorProviderError.invalidCandidate) {
            try OpenAIAdvisorRequestFactory().make(input: input, apiKey: "secret")
        }
    }

    @Test("input and complete body byte ceilings are inclusive")
    func byteCeilings() throws {
        try OpenAIAdvisorRequestFactory.validateInputByteCount(65_536)
        try OpenAIAdvisorRequestFactory.validateRequestByteCount(65_536)
        #expect(throws: AdvisorProviderError.invalidCandidate) {
            try OpenAIAdvisorRequestFactory.validateInputByteCount(65_537)
        }
        #expect(throws: AdvisorProviderError.invalidCandidate) {
            try OpenAIAdvisorRequestFactory.validateRequestByteCount(65_537)
        }
    }
}
