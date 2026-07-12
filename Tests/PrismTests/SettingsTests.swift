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
        #expect(preferences.hasCompletedOnboarding == false)
    }

    @Test("Onboarding completion is strict, persistent and not reset with display preferences")
    @MainActor
    func onboardingPreference() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }
        fixture.defaults.set("yes", forKey: AppPreferences.StorageKey.onboardingCompleted)
        let repaired = AppPreferences(defaults: fixture.defaults)
        #expect(repaired.hasCompletedOnboarding == false)

        repaired.completeOnboarding()
        repaired.reset()
        let reloaded = AppPreferences(defaults: fixture.defaults)
        #expect(reloaded.hasCompletedOnboarding)
    }

    @Test("An existing non-empty ledger is adopted without showing first-run onboarding")
    @MainActor
    func existingLedgerAdoption() throws {
        let fixture = try DefaultsFixture()
        defer { fixture.remove() }
        let preferences = AppPreferences(defaults: fixture.defaults)
        let empty = try onboardingSnapshot(revision: 0)
        let existing = try onboardingSnapshot(revision: 1)

        #expect(preferences.adoptExistingLedgerIfNeeded(empty) == false)
        #expect(preferences.hasCompletedOnboarding == false)
        #expect(preferences.adoptExistingLedgerIfNeeded(existing))
        #expect(preferences.hasCompletedOnboarding)
    }

    @Test("Onboarding draft builds all five risk dimensions and loopback-only AI")
    func onboardingDraftValidation() throws {
        var draft = OnboardingDraft()
        draft.riskCapacityScore = 65
        draft.riskWillingnessScore = 45
        draft.investmentHorizonYears = 10
        draft.liquidityNeedScore = 70
        draft.maximumAcceptableDrawdown = 0.2

        let profile = try draft.makeRiskProfile(
            effectiveAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        #expect(profile.riskCapacityScore == 65)
        #expect(profile.riskWillingnessScore == 45)
        #expect(profile.investmentHorizonYears == 10)
        #expect(profile.liquidityNeedScore == 70)
        #expect(profile.maximumAcceptableDrawdown == 0.2)

        draft.enableLocalAI = true
        draft.ollamaEndpoint = "http://192.168.1.5:11434"
        #expect(throws: OllamaConfigurationError.nonLoopbackEndpoint) {
            try draft.makeOllamaConfiguration()
        }
        draft.ollamaEndpoint = "http://127.0.0.1:11434"
        #expect(try draft.makeOllamaConfiguration()?.model == "qwen3:8b")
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
        #expect(PrivacySettingsCopy.noTelemetry.contains("不上传"))
        #expect(PrivacySettingsCopy.noTelemetry.contains("当前 Mac"))
    }

    @Test("Diagnostics settings policy is local-only, bounded, and non-exportable")
    func diagnosticsSettingsPolicy() {
        #expect(LocalDiagnosticsSettingsCopy.localOnly.contains("当前 Mac"))
        #expect(LocalDiagnosticsSettingsCopy.retention.contains("100"))
        #expect(LocalDiagnosticsSettingsCopy.noSensitiveContent.contains("金额"))
        #expect(!LocalDiagnosticsSettingsPolicy.allowsCopy)
        #expect(!LocalDiagnosticsSettingsPolicy.allowsShare)
        #expect(!LocalDiagnosticsSettingsPolicy.allowsExport)
    }

    @Test("Focused scene actions expose import only when its workspace supplies it")
    @MainActor
    func focusedActions() {
        var refreshCount = 0
        var addCount = 0
        var importCount = 0
        var selectedSections: [AppSection] = []
        let actions = PrismFocusedActions(
            refresh: { refreshCount += 1 },
            addAsset: { addCount += 1 },
            importAssets: { importCount += 1 },
            selectSection: { selectedSections.append($0) }
        )

        actions.refresh()
        actions.addAsset()
        actions.importAssets?()
        actions.selectSection(.reports)

        #expect(refreshCount == 1)
        #expect(addCount == 1)
        #expect(importCount == 1)
        #expect(selectedSections == [.reports])
        #expect(PrismFocusedActions(
            refresh: {},
            addAsset: {},
            selectSection: { _ in }
        ).importAssets == nil)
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

    @Test("Workspace commands follow the canonical sidebar with stable Command-number shortcuts")
    func commandNavigationIsStable() {
        let commands = PrismCommandPresentation.workspaceNavigation

        #expect(commands.map(\.section) == AppSection.sidebarSections)
        #expect(commands.map(\.title) == [
            "前往总览", "前往资产", "前往分析", "前往情报",
            "前往计划", "前往报告", "前往提醒", "前往数据质量",
        ])
        #expect(commands.map(\.key) == ["1", "2", "3", "4", "5", "6", "7", "8"])
        #expect(commands.allSatisfy { $0.modifiers == [.command] })
        #expect(Set(commands.map(\.key)).count == commands.count)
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

private func onboardingSnapshot(revision: Int) throws -> LedgerSnapshot {
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    return try LedgerSnapshot(
        portfolio: Portfolio(),
        exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: date),
        reportingCurrency: .cny,
        revision: revision,
        updatedAt: date
    )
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
