import Foundation
import Testing
@testable import Prism

@Suite("OpenAI advisor configuration")
struct OpenAIAdvisorConfigurationTests {
    @Test("Pins the Responses provider, model, and HTTPS endpoints")
    func pinnedConfiguration() {
        #expect(OpenAIAdvisorConfiguration.providerID == "openai.responses")
        #expect(OpenAIAdvisorConfiguration.requestModelID == "gpt-5.6-sol")
        #expect(OpenAIAdvisorConfiguration.endpoint.absoluteString == "https://api.openai.com/v1/responses")
        #expect(OpenAIAdvisorConfiguration.modelEndpoint.absoluteString == "https://api.openai.com/v1/models/gpt-5.6-sol")
    }

    @Test("Accepts API roots but rejects already-derived endpoint paths")
    func endpointSuffixValidation() throws {
        #expect(
            try OpenAIAdvisorConfiguration.normalizedCustomBaseURL(
                from: "http://localhost:8080/openai/v1"
            ) == URL(string: "http://localhost:8080/openai/v1")
        )
        for value in [
            "http://localhost:8080/v1/responses/",
            "http://localhost:8080/v1/models",
            "http://localhost:8080/v1/models/gpt-5.6-sol/",
        ] {
            #expect(throws: OpenAIAdvisorBaseURLError.invalid) {
                try OpenAIAdvisorConfiguration.normalizedCustomBaseURL(
                    from: value
                )
            }
        }
    }
}
