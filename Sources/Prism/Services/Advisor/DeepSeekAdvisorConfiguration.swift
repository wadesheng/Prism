import Foundation

enum DeepSeekAdvisorConfiguration {
    static let providerID = CloudAdvisorProviderID.deepSeekChatCompletions.rawValue
    static let requestModelID = "deepseek-v4-pro"
    static let endpoint = URL(string: "https://api.deepseek.com/chat/completions")!
    static let modelsEndpoint = URL(string: "https://api.deepseek.com/models")!
}
