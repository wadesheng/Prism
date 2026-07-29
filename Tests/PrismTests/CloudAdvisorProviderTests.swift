import Foundation
import Testing
@testable import Prism

@Suite("Cloud advisor Provider selection")
@MainActor
struct CloudAdvisorProviderTests {
    @Test("Fresh state has no implicit Provider and selection persists")
    func initialSelection() {
        let defaults = isolatedDefaults()
        let preferences = CloudAdvisorProviderPreferences(defaults: defaults)
        #expect(preferences.selectedProvider == nil)
        #expect(preferences.selectionState.selectedProvider() == nil)

        preferences.select(.deepSeekChatCompletions)
        #expect(preferences.selectedProvider == .deepSeekChatCompletions)
        #expect(preferences.selectionState.selectedProvider() == .deepSeekChatCompletions)

        let restored = CloudAdvisorProviderPreferences(defaults: defaults)
        #expect(restored.selectedProvider == .deepSeekChatCompletions)
        restored.select(nil)
        #expect(defaults.string(forKey: CloudAdvisorProviderPreferences.StorageKey.selectedProvider) == nil)
    }

    @Test("Use confirmations are Provider-scoped and survive switching")
    func scopedConfirmations() {
        let defaults = isolatedDefaults()
        let preferences = CloudAdvisorProviderPreferences(defaults: defaults)
        preferences.select(.openAIResponses)
        #expect(!preferences.hasCurrentUseConfirmation(for: .openAIResponses))
        #expect(!preferences.hasCurrentUseConfirmation(for: .deepSeekChatCompletions))

        preferences.confirmUse(
            of: .openAIResponses,
            at: Date(timeIntervalSince1970: 1_783_737_600)
        )
        preferences.select(.deepSeekChatCompletions)
        #expect(preferences.hasCurrentUseConfirmation(for: .openAIResponses))
        #expect(!preferences.hasCurrentUseConfirmation(for: .deepSeekChatCompletions))

        preferences.confirmUse(
            of: .deepSeekChatCompletions,
            at: Date(timeIntervalSince1970: 1_783_737_601)
        )
        let restored = CloudAdvisorProviderPreferences(defaults: defaults)
        #expect(restored.hasCurrentUseConfirmation(for: .openAIResponses))
        #expect(restored.hasCurrentUseConfirmation(for: .deepSeekChatCompletions))
    }

    @Test("OpenAI Base URL is optional, normalized, persisted, and destination-scoped")
    func openAIBaseURL() throws {
        let defaults = isolatedDefaults()
        let preferences = CloudAdvisorProviderPreferences(defaults: defaults)
        preferences.confirmUse(
            of: .openAIResponses,
            at: Date(timeIntervalSince1970: 1_783_737_600)
        )

        try preferences.setOpenAIBaseURL(
            " HTTP://gateway.example.com/openai/v1/ "
        )
        #expect(
            preferences.openAIBaseURLString
                == "http://gateway.example.com/openai/v1"
        )
        #expect(
            preferences.openAIEndpointState.endpoints().responses
                == URL(string: "http://gateway.example.com/openai/v1/responses")
        )
        #expect(!preferences.hasCurrentUseConfirmation(for: .openAIResponses))

        let restored = CloudAdvisorProviderPreferences(defaults: defaults)
        #expect(
            restored.openAIBaseURLString
                == "http://gateway.example.com/openai/v1"
        )
        try restored.setOpenAIBaseURL("https://api.openai.com/v1/")
        #expect(restored.openAIBaseURLString.isEmpty)
        #expect(
            defaults.string(
                forKey: CloudAdvisorProviderPreferences.StorageKey.openAIBaseURL
            ) == nil
        )
        #expect(
            restored.openAIEndpointState.endpoints().responses
                == OpenAIAdvisorConfiguration.endpoint
        )
    }

    @Test("Invalid persisted OpenAI Base URL fails closed to the official endpoint")
    func invalidPersistedOpenAIBaseURL() {
        let defaults = isolatedDefaults()
        defaults.set(
            "ftp://unsupported.example.com/v1",
            forKey: CloudAdvisorProviderPreferences.StorageKey.openAIBaseURL
        )
        let preferences = CloudAdvisorProviderPreferences(defaults: defaults)
        #expect(preferences.openAIBaseURLString.isEmpty)
        #expect(
            preferences.openAIEndpointState.endpoints().responses
                == OpenAIAdvisorConfiguration.endpoint
        )
        #expect(
            defaults.string(
                forKey: CloudAdvisorProviderPreferences.StorageKey.openAIBaseURL
            ) == nil
        )
    }

    @Test("Persisted OpenAI confirmation is bound to its normalized Base URL")
    func persistedConfirmationIsDestinationBound() throws {
        let defaults = isolatedDefaults()
        let preferences = CloudAdvisorProviderPreferences(defaults: defaults)
        preferences.confirmUse(
            of: .openAIResponses,
            at: Date(timeIntervalSince1970: 1_783_737_600)
        )
        #expect(preferences.hasCurrentUseConfirmation(for: .openAIResponses))

        defaults.set(
            "HTTP://gateway.example.com/openai/v1/",
            forKey: CloudAdvisorProviderPreferences.StorageKey.openAIBaseURL
        )
        let changed = CloudAdvisorProviderPreferences(defaults: defaults)
        #expect(
            changed.openAIBaseURLString
                == "http://gateway.example.com/openai/v1"
        )
        #expect(!changed.hasCurrentUseConfirmation(for: .openAIResponses))
    }

    @Test("Invalid persisted OpenAI Base URL cannot reuse a custom destination confirmation")
    func invalidPersistedURLRevokesConfirmation() throws {
        let defaults = isolatedDefaults()
        let preferences = CloudAdvisorProviderPreferences(defaults: defaults)
        try preferences.setOpenAIBaseURL(
            "https://gateway.example.com/openai/v1"
        )
        preferences.confirmUse(
            of: .openAIResponses,
            at: Date(timeIntervalSince1970: 1_783_737_600)
        )
        #expect(preferences.hasCurrentUseConfirmation(for: .openAIResponses))

        defaults.set(
            "ftp://unsupported.example.com/v1",
            forKey: CloudAdvisorProviderPreferences.StorageKey.openAIBaseURL
        )
        let restored = CloudAdvisorProviderPreferences(defaults: defaults)
        #expect(restored.openAIBaseURLString.isEmpty)
        #expect(!restored.hasCurrentUseConfirmation(for: .openAIResponses))
    }

    @Test("Destination disclosure follows each normalized URL-bound confirmation")
    func disclosureTracksDestinationBoundConfirmation() throws {
        let preferences = CloudAdvisorProviderPreferences(
            defaults: isolatedDefaults()
        )
        try preferences.setOpenAIBaseURL(
            " HTTP://Gateway.Example.com/openai/v1/ "
        )
        let firstDisclosure = AdvisorAnalysisPresentation
            .providerUseConfirmationDisclosure(
                for: .openAIResponses,
                openAIBaseURLString:
                    preferences.openAIBaseURLString
            )
        #expect(
            firstDisclosure.contains(
                "http://gateway.example.com/openai/v1"
            )
        )
        #expect(
            firstDisclosure.contains(
                "只向当前配置的云端接收地址发送"
            )
        )
        #expect(
            !firstDisclosure.contains(
                "只向 OpenAI 发送"
            )
        )
        #expect(
            !firstDisclosure.contains(
                "只向OpenAI发送"
            )
        )
        #expect(firstDisclosure.contains("传输未加密"))
        #expect(
            firstDisclosure.contains(
                "该运营方是否遵守、如何处理及保留数据"
            )
        )
        #expect(
            firstDisclosure.contains(
                "OpenAI 官方账户的计费方式不构成"
            )
        )
        #expect(
            !firstDisclosure.contains(
                "API 使用费用由你的 OpenAI 账户承担"
            )
        )

        preferences.confirmUse(
            of: .openAIResponses,
            at: Date(timeIntervalSince1970: 1_783_737_600)
        )
        #expect(
            preferences.hasCurrentUseConfirmation(
                for: .openAIResponses
            )
        )

        try preferences.setOpenAIBaseURL(
            "https://proxy.example.net/api/v1/"
        )
        #expect(
            !preferences.hasCurrentUseConfirmation(
                for: .openAIResponses
            )
        )
        let changedDisclosure = AdvisorAnalysisPresentation
            .providerUseConfirmationDisclosure(
                for: .openAIResponses,
                openAIBaseURLString:
                    preferences.openAIBaseURLString
            )
        #expect(
            changedDisclosure.contains(
                "https://proxy.example.net/api/v1"
            )
        )
        #expect(
            !changedDisclosure.contains(
                "gateway.example.com"
            )
        )
        #expect(!changedDisclosure.contains("传输未加密"))
        #expect(
            changedDisclosure.contains(
                "可能与 OpenAI 不同"
            )
        )
        #expect(
            changedDisclosure.contains(
                "费用由该地址运营方的规则决定"
            )
        )
        #expect(
            !changedDisclosure.contains(
                "OpenAI 请求明确设置 store:false"
            )
        )

        preferences.confirmUse(
            of: .openAIResponses,
            at: Date(timeIntervalSince1970: 1_783_737_601)
        )
        #expect(
            preferences.hasCurrentUseConfirmation(
                for: .openAIResponses
            )
        )
    }

    @Test("Changing the required Provider invalidates daily automatic authorization")
    func providerChangeRevokesAutomaticAuthorization() throws {
        let preferences = AdvisorDailyAnalysisPreferences(
            defaults: isolatedDefaults(),
            providerID: CloudAdvisorProviderID.openAIResponses.rawValue
        )
        try preferences.enable(
            providerID: CloudAdvisorProviderID.openAIResponses.rawValue,
            disclosureVersion: AdvisorAutomaticAuthorization.currentDisclosureVersion,
            privacyVersion: AdvisorAutomaticAuthorization.currentPrivacyVersion,
            enabledAt: Date(timeIntervalSince1970: 1_783_737_600)
        )
        #expect(preferences.isEnabled)
        preferences.updateRequiredProvider(CloudAdvisorProviderID.deepSeekChatCompletions.rawValue)
        #expect(!preferences.isEnabled)
    }

    private func isolatedDefaults() -> UserDefaults {
        let suite = "CloudAdvisorProviderTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}
