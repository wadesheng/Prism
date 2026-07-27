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
