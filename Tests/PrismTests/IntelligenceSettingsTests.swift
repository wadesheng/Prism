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

    @Test("Ollama settings reject LAN and persist only validated loopback configuration")
    func validatesOllama() throws {
        let fixture = try IntelligenceDefaultsFixture()
        defer { fixture.remove() }
        let preferences = IntelligencePreferences(defaults: fixture.defaults)

        #expect(throws: OllamaConfigurationError.nonLoopbackEndpoint) {
            try preferences.saveOllama(
                enabled: true,
                endpoint: "http://192.168.1.8:11434",
                model: "qwen3:8b"
            )
        }
        try preferences.saveOllama(
            enabled: true,
            endpoint: "http://127.0.0.1:11434",
            model: "qwen3:8b"
        )
        #expect(preferences.ollamaConfiguration?.model == "qwen3:8b")
        #expect(preferences.noCloudFallbackCopy.contains("不会切换到云端"))

        try preferences.saveOllama(
            enabled: false,
            endpoint: "not a valid endpoint",
            model: ""
        )
        #expect(preferences.ollamaConfiguration == nil)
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
