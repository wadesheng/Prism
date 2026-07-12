import Foundation

enum OpenAIAdvisorConfiguration {
    static let providerID = "openai.responses"
    static let requestModelID = "gpt-5.6-terra"
    static let endpoint = URL(string: "https://api.openai.com/v1/responses")!
    static let modelEndpoint = URL(
        string: "https://api.openai.com/v1/models/gpt-5.6-terra"
    )!
}
