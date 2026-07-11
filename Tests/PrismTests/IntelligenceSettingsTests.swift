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

    @Test("Custom feed is stored only after HTTPS construction and a successful provider test")
    func validatesCustomFeedBeforeSave() async throws {
        let fixture = try IntelligenceDefaultsFixture()
        defer { fixture.remove() }
        let preferences = IntelligencePreferences(defaults: fixture.defaults)

        #expect(throws: NewsSourceValidationError.invalidFeedURL) {
            _ = try preferences.makeCustomSource(
                displayName: "Unsafe",
                feedURL: "http://example.com/feed.xml",
                homepageURL: "https://example.com",
                termsURL: "https://example.com/terms"
            )
        }
        let source = try preferences.makeCustomSource(
            displayName: "My Official Watchlist",
            feedURL: "https://example.com/feed.xml",
            homepageURL: "https://example.com",
            termsURL: "https://example.com/terms"
        )
        let failed = IntelligenceSettingsNewsProvider(result: .failure(.unsupportedFormat))
        await #expect(throws: NewsProviderError.unsupportedFormat) {
            try await preferences.testAndAddCustomSource(source, provider: failed)
        }
        #expect(preferences.customSources.isEmpty)

        let success = IntelligenceSettingsNewsProvider(result: .success(NewsProviderResponse(
            status: .modified, entries: [], conditionalState: nil,
            retrievedAt: Date(timeIntervalSince1970: 1_783_741_200)
        )))
        try await preferences.testAndAddCustomSource(
            source,
            provider: success,
            now: Date(timeIntervalSince1970: 1_783_741_200)
        )
        #expect(preferences.customSources.map(\.sourceID) == [source.sourceID])
        #expect(preferences.configuredSources.contains { $0.sourceID == source.sourceID })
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

private struct IntelligenceSettingsNewsProvider: NewsProvider {
    let result: Result<NewsProviderResponse, NewsProviderError>
    func fetch(_ request: NewsProviderRequest) async throws -> NewsProviderResponse {
        try result.get()
    }
}
