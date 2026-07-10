import Foundation
import Testing
@testable import Prism

@Suite("SettingsTests", .serialized)
struct SettingsTests {
    @Test("Preferences default to CNY with every data-sharing option off")
    @MainActor
    func safeDefaults() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }

        let preferences = AppPreferences(defaults: fixture.defaults)

        #expect(preferences.preferredReportCurrency == .cny)
        #expect(preferences.cloudAnalysisConsent == false)
        #expect(preferences.launchAtLoginPreference == false)
        #expect(preferences.analyticsSharing == false)
    }

    @Test("An invalid stored currency falls back to CNY and repairs persistence")
    @MainActor
    func invalidCurrencyRepairsStorage() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }
        fixture.defaults.set("EUR", forKey: AppPreferences.StorageKey.preferredReportCurrency)

        let preferences = AppPreferences(defaults: fixture.defaults)

        #expect(preferences.preferredReportCurrency == .cny)
        #expect(
            fixture.defaults.string(forKey: AppPreferences.StorageKey.preferredReportCurrency)
                == Currency.cny.rawValue
        )
    }

    @Test("Preferences round trip through an injected defaults suite")
    @MainActor
    func roundTrip() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }
        let first = AppPreferences(defaults: fixture.defaults)

        first.preferredReportCurrency = .usd
        first.cloudAnalysisConsent = true
        first.launchAtLoginPreference = true
        let second = AppPreferences(defaults: fixture.defaults)

        #expect(second.preferredReportCurrency == .usd)
        #expect(second.cloudAnalysisConsent)
        #expect(second.launchAtLoginPreference)
        #expect(second.analyticsSharing == false)
    }

    @Test("Reset restores safe defaults")
    @MainActor
    func reset() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }
        let preferences = AppPreferences(defaults: fixture.defaults)
        preferences.preferredReportCurrency = .hkd
        preferences.cloudAnalysisConsent = true
        preferences.launchAtLoginPreference = true

        preferences.reset()

        #expect(preferences.preferredReportCurrency == .cny)
        #expect(preferences.cloudAnalysisConsent == false)
        #expect(preferences.launchAtLoginPreference == false)
        #expect(preferences.analyticsSharing == false)
    }

    @Test("Privacy copy names full financial data, provider state, and permanent exclusions")
    func privacyCopyIsExplicit() {
        #expect(PrivacySettingsCopy.cloudAnalysisExplanation.contains("完整资产"))
        #expect(PrivacySettingsCopy.cloudAnalysisExplanation.contains("持仓"))
        #expect(PrivacySettingsCopy.cloudAnalysisExplanation.contains("OpenAI API"))
        #expect(PrivacySettingsCopy.providerUnavailable.contains("未配置"))
        #expect(PrivacySettingsCopy.permanentlyExcluded.contains("身份"))
        #expect(PrivacySettingsCopy.permanentlyExcluded.contains("账号"))
        #expect(PrivacySettingsCopy.permanentlyExcluded.contains("凭证"))
        #expect(PrivacySettingsCopy.permanentlyExcluded.contains("永远不会发送"))
    }

    @Test("Focused scene actions route refresh and add while import stays unavailable")
    @MainActor
    func focusedActions() {
        var refreshCount = 0
        var addCount = 0
        let actions = PrismFocusedActions(
            refresh: { refreshCount += 1 },
            addAsset: { addCount += 1 },
            importAssets: nil
        )

        actions.refresh()
        actions.addAsset()

        #expect(refreshCount == 1)
        #expect(addCount == 1)
        #expect(actions.importAssets == nil)
    }
}

private struct DefaultsFixture {
    let suiteName: String
    let defaults: UserDefaults

    init() throws {
        suiteName = "Prism.SettingsTests.\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    func remove() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}
