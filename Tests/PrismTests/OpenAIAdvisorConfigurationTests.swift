import Foundation
import Testing
@testable import Prism

@Suite("OpenAI advisor configuration")
struct OpenAIAdvisorConfigurationTests {
    @Test("Pins the Responses provider, model, and HTTPS endpoints")
    func pinnedConfiguration() {
        #expect(OpenAIAdvisorConfiguration.providerID == "openai.responses")
        #expect(OpenAIAdvisorConfiguration.requestModelID == "gpt-5.6-terra")
        #expect(OpenAIAdvisorConfiguration.endpoint.absoluteString == "https://api.openai.com/v1/responses")
        #expect(OpenAIAdvisorConfiguration.modelEndpoint.absoluteString == "https://api.openai.com/v1/models/gpt-5.6-terra")
    }
}
