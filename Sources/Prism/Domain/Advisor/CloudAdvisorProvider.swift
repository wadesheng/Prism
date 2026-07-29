import Foundation

enum CloudAdvisorProviderID: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case openAIResponses = "openai.responses"
    case deepSeekChatCompletions = "deepseek.chat-completions"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAIResponses: "OpenAI Responses API"
        case .deepSeekChatCompletions: "DeepSeek Chat Completions API"
        }
    }

    var shortName: String {
        switch self {
        case .openAIResponses: "OpenAI"
        case .deepSeekChatCompletions: "DeepSeek"
        }
    }

    var modelID: String {
        switch self {
        case .openAIResponses: OpenAIAdvisorConfiguration.requestModelID
        case .deepSeekChatCompletions: DeepSeekAdvisorConfiguration.requestModelID
        }
    }

    var promptVersion: Int {
        switch self {
        case .openAIResponses: OpenAIAdvisorRequestFactory.promptVersion
        case .deepSeekChatCompletions: DeepSeekAdvisorRequestFactory.promptVersion
        }
    }

    var apiKeyFieldLabel: String { "\(shortName) API Key" }

    var privacyURL: URL {
        switch self {
        case .openAIResponses:
            URL(string: "https://developers.openai.com/api/docs/guides/your-data")!
        case .deepSeekChatCompletions:
            URL(string: "https://cdn.deepseek.com/policies/zh-CN/deepseek-privacy-policy.html")!
        }
    }

    var termsURL: URL? {
        switch self {
        case .openAIResponses: nil
        case .deepSeekChatCompletions:
            URL(string: "https://cdn.deepseek.com/policies/en-US/deepseek-open-platform-terms-of-service.html")!
        }
    }

    var privacyDisclosure: String {
        switch self {
        case .openAIResponses:
            "OpenAI 请求明确设置 store:false；这不保证 OpenAI 的所有数据保留均关闭，OpenAI 仍可能依据其数据控制、滥用监测与组织策略处理或保留部分数据。"
        case .deepSeekChatCompletions:
            "DeepSeek 稳定 Chat Completions API 未提供与 OpenAI store:false 等价的数据控制保证。数据处理、存储地点与保留规则以 DeepSeek 开放平台条款和隐私政策为准。"
        }
    }

    var billingDisclosure: String {
        "这是 BYOK 功能：API 使用费用由你的 \(shortName) 账户承担，Prism 不代收 API 费用。"
    }
}

struct CloudAdvisorProviderUseConfirmation: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let currentDisclosureVersion = 2
    static let currentPrivacyVersion = 1

    let schemaVersion: Int
    let providerID: CloudAdvisorProviderID
    let disclosureVersion: Int
    let privacyVersion: Int
    let confirmedAt: Date
    let destinationIdentity: String?

    init(
        providerID: CloudAdvisorProviderID,
        confirmedAt: Date,
        destinationIdentity: String? = nil
    ) {
        schemaVersion = Self.currentSchemaVersion
        self.providerID = providerID
        disclosureVersion = Self.currentDisclosureVersion
        privacyVersion = Self.currentPrivacyVersion
        self.confirmedAt = confirmedAt
        self.destinationIdentity = destinationIdentity
    }

    var isCurrent: Bool {
        schemaVersion == Self.currentSchemaVersion
            && disclosureVersion == Self.currentDisclosureVersion
            && privacyVersion == Self.currentPrivacyVersion
            && BusinessDateValidator.isSupportedUTCInstant(confirmedAt)
            && (
                providerID != .openAIResponses
                    || destinationIdentity?.isEmpty == false
            )
    }
}
