import Foundation
import CoreFoundation
import SwiftUI
import Testing
@testable import Prism

@Suite("SettingsTests", .serialized)
struct SettingsTests {
    @Test("Preferences default to CNY with every persisted option off")
    @MainActor
    func safeDefaults() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }

        let preferences = AppPreferences(defaults: fixture.defaults)

        #expect(preferences.preferredReportCurrency == .cny)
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

    @Test("Malformed boolean preferences fail closed and repair to CFBoolean false")
    @MainActor
    func malformedBooleanPreferencesFailClosed() throws {
        let malformedValues: [Any] = ["YES", 2, 0, 0.0]

        for malformedValue in malformedValues {
            let fixture = try DefaultsFixture()
            fixture.defaults.set(
                malformedValue,
                forKey: AppPreferences.StorageKey.launchAtLoginPreference
            )

            let preferences = AppPreferences(defaults: fixture.defaults)

            #expect(preferences.launchAtLoginPreference == false)
            #expect(
                isStoredCFBoolean(
                    fixture.defaults,
                    key: AppPreferences.StorageKey.launchAtLoginPreference,
                    expected: false
                ),
                "launch malformed value: \(String(describing: malformedValue))"
            )
            fixture.remove()
        }
    }

    @Test("Real CFBoolean true and false preferences round trip without coercion")
    @MainActor
    func roundTrip() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }
        let first = AppPreferences(defaults: fixture.defaults)

        first.preferredReportCurrency = .usd
        first.launchAtLoginPreference = false
        let second = AppPreferences(defaults: fixture.defaults)

        #expect(second.preferredReportCurrency == .usd)
        #expect(second.launchAtLoginPreference == false)
        #expect(second.analyticsSharing == false)
        #expect(
            isStoredCFBoolean(
                fixture.defaults,
                key: AppPreferences.StorageKey.launchAtLoginPreference,
                expected: false
            )
        )

        second.launchAtLoginPreference = true
        let third = AppPreferences(defaults: fixture.defaults)

        #expect(third.launchAtLoginPreference)
    }

    @Test("Reset restores safe defaults")
    @MainActor
    func reset() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }
        let preferences = AppPreferences(defaults: fixture.defaults)
        preferences.preferredReportCurrency = .hkd
        preferences.launchAtLoginPreference = true

        preferences.reset()

        #expect(preferences.preferredReportCurrency == .cny)
        #expect(preferences.launchAtLoginPreference == false)
        #expect(preferences.analyticsSharing == false)
    }

    @Test("Legacy cloud consent is removed because cloud AI is not a product capability")
    @MainActor
    func legacyCloudConsentIsRemoved() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }
        fixture.defaults.set(true, forKey: AppPreferences.StorageKey.legacyCloudAnalysisConsent)

        _ = AppPreferences(defaults: fixture.defaults)

        #expect(fixture.defaults.object(forKey: AppPreferences.StorageKey.legacyCloudAnalysisConsent) == nil)
    }

    @Test("Privacy copy states the local-only AI and narrow network boundary")
    func privacyCopyIsExplicit() {
        #expect(PrivacySettingsCopy.localAI.contains("本地"))
        #expect(PrivacySettingsCopy.localAI.contains("不会发送到云端 AI"))
        #expect(PrivacySettingsCopy.networkBoundary.contains("行情"))
        #expect(PrivacySettingsCopy.networkBoundary.contains("资讯"))
        #expect(PrivacySettingsCopy.noTelemetry.contains("不收集"))
    }

    @Test("Focused scene actions expose import only when its workspace supplies it")
    @MainActor
    func focusedActions() {
        var refreshCount = 0
        var addCount = 0
        var importCount = 0
        let actions = PrismFocusedActions(
            refresh: { refreshCount += 1 },
            addAsset: { addCount += 1 },
            importAssets: { importCount += 1 }
        )

        actions.refresh()
        actions.addAsset()
        actions.importAssets?()

        #expect(refreshCount == 1)
        #expect(addCount == 1)
        #expect(importCount == 1)
        #expect(PrismFocusedActions(refresh: {}, addAsset: {}).importAssets == nil)
    }

    @Test("Command presentation reserves Command-N for the system new-window action")
    func commandPresentationAvoidsNewWindowConflict() {
        let addAsset = PrismCommandPresentation.addAsset
        let refresh = PrismCommandPresentation.refresh
        let importAssets = PrismCommandPresentation.importAssets

        #expect(addAsset.title == "添加资产")
        #expect(addAsset.key == "a")
        #expect(addAsset.modifiers == [.command, .option])
        #expect(refresh.modifiers == [.command])
        #expect(importAssets.key == "i")
        #expect(importAssets.modifiers == [.command, .shift])
    }

    @Test("Market provider entitlement defaults off and round-trips validated metadata")
    @MainActor
    func marketProviderEntitlementRoundTrip() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }
        let settings = MarketDataProviderPreferences(defaults: fixture.defaults)
        #expect(settings.twelveDataConfiguration == nil)

        let expiry = Date().addingTimeInterval(365 * 24 * 3_600)
        let configuration = try TwelveDataProviderConfiguration(
            licenseID: "commercial-license",
            approvedVenues: [.nasdaq, .newYork],
            expiresAt: expiry,
            commercialDisplayConfirmed: true
        )
        settings.save(configuration)

        let reloaded = MarketDataProviderPreferences(defaults: fixture.defaults)
        #expect(reloaded.twelveDataConfiguration == configuration)
        let entitlement = try #require(reloaded.entitlement)
        #expect(entitlement.providerID == TwelveDataQuoteProvider.providerID)
        #expect(entitlement.permitsCommercialDisplay)
        #expect(entitlement.approvedVenues == [.nasdaq, .newYork])
        #expect(entitlement.expiresAt == expiry)
    }

    @Test("Malformed or unconfirmed provider metadata fails closed")
    @MainActor
    func marketProviderMetadataFailsClosed() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }
        fixture.defaults.set(
            Data("not-json".utf8),
            forKey: MarketDataProviderPreferences.StorageKey.twelveDataConfiguration
        )
        let repaired = MarketDataProviderPreferences(defaults: fixture.defaults)
        #expect(repaired.twelveDataConfiguration == nil)
        #expect(
            fixture.defaults.data(
                forKey: MarketDataProviderPreferences.StorageKey.twelveDataConfiguration
            ) == nil
        )

        let unconfirmed = try TwelveDataProviderConfiguration(
            licenseID: "commercial-license",
            approvedVenues: [.nasdaq],
            expiresAt: nil,
            commercialDisplayConfirmed: false
        )
        repaired.save(unconfirmed)
        #expect(repaired.entitlement == nil)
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

private func isStoredCFBoolean(
    _ defaults: UserDefaults,
    key: String,
    expected: Bool
) -> Bool {
    guard let storedValue = defaults.object(forKey: key),
          CFGetTypeID(storedValue as CFTypeRef) == CFBooleanGetTypeID(),
          let number = storedValue as? NSNumber else {
        return false
    }
    return number.boolValue == expected
}
