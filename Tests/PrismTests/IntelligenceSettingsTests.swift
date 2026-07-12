import Foundation
import Testing
@testable import Prism

@Suite("Holdings intelligence settings")
@MainActor
struct IntelligenceSettingsTests {
    @Test("Official defaults enable only reviewed commercial-display sources")
    func safeOfficialDefaults() throws {
        let fixture = try IntelligenceDefaultsFixture()
        defer { fixture.remove() }
        let preferences = IntelligencePreferences(defaults: fixture.defaults)

        #expect(preferences.configuredSources.filter(\.isEnabled).map(\.sourceID) == [
            "official.ecb.press",
            "official.federal-reserve.press-all",
            "official.sec.press-releases"
        ])
        preferences.setOfficialSource(
            OfficialNewsSources.hkmaPress.sourceID,
            enabled: true
        )
        #expect(!preferences.configuredSources.first {
            $0.sourceID == OfficialNewsSources.hkmaPress.sourceID
        }!.isEnabled)
    }

    @Test("Legacy Ollama preferences are removed during initialization")
    func removesLegacyOllamaPreferences() throws {
        let fixture = try IntelligenceDefaultsFixture()
        defer { fixture.remove() }
        fixture.defaults.set(true, forKey: "intelligence.ollamaEnabled")
        fixture.defaults.set("http://127.0.0.1:11434", forKey: "intelligence.ollamaEndpoint")
        fixture.defaults.set("qwen3:8b", forKey: "intelligence.ollamaModel")

        _ = IntelligencePreferences(defaults: fixture.defaults)

        #expect(fixture.defaults.object(forKey: "intelligence.ollamaEnabled") == nil)
        #expect(fixture.defaults.object(forKey: "intelligence.ollamaEndpoint") == nil)
        #expect(fixture.defaults.object(forKey: "intelligence.ollamaModel") == nil)
    }

    @Test("Legacy custom feeds are discarded and never enter configured sources")
    func discardsLegacyCustomFeeds() throws {
        let fixture = try IntelligenceDefaultsFixture()
        defer { fixture.remove() }
        let source = try NewsSourceDescriptor(
            sourceID: "user.rss.legacy",
            displayName: "Legacy",
            feedURL: #require(URL(string: "https://example.com/feed.xml")),
            homepageURL: #require(URL(string: "https://example.com")),
            termsURL: #require(URL(string: "https://example.com/terms")),
            sourceKind: .userSupplied,
            languages: ["en"],
            licenseID: "LEGACY",
            permittedUse: .personalOnly,
            attributionText: "Legacy",
            minimumRefreshSeconds: 21_600,
            maximumEntriesPerResponse: 50,
            isEnabled: true
        )
        fixture.defaults.set(
            try JSONEncoder().encode([source]),
            forKey: IntelligencePreferences.StorageKey.customSources
        )

        let preferences = IntelligencePreferences(defaults: fixture.defaults)

        #expect(fixture.defaults.object(
            forKey: IntelligencePreferences.StorageKey.customSources
        ) == nil)
        #expect(preferences.configuredSources.allSatisfy {
            $0.sourceKind == .officialBuiltIn
        })
        #expect(Set(preferences.configuredSources.map(\.sourceID))
            == Set(OfficialNewsSources.all.map(\.sourceID)))
    }
}

private struct IntelligenceDefaultsFixture {
    let suiteName: String
    let defaults: UserDefaults

    init() throws {
        suiteName = "Prism.IntelligenceSettingsTests.\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    func remove() { defaults.removePersistentDomain(forName: suiteName) }
}
