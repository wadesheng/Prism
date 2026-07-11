import Foundation
import Testing
@testable import Prism

@Suite("RSS and Atom news provider contract")
struct RSSAtomNewsProviderTests {
    private let now = Date(timeIntervalSince1970: 1_783_737_600)

    @Test("Sends conditional headers and normalizes a successful response")
    func conditionalSuccess() async throws {
        let client = StubNewsHTTPClient(response: HTTPResponse(
            statusCode: 200,
            headers: ["ETag": "\"v2\"", "Last-Modified": "Fri, 10 Jul 2026 08:00:00 GMT"],
            body: validRSS
        ))
        let provider = RSSAtomNewsProvider(
            httpClient: client,
            hostResolver: StubFeedHostResolver(addresses: ["93.184.216.34"]),
            userAgent: "Prism/1.0 support@example.com"
        )
        let response = try await provider.fetch(try request(
            conditionalState: NewsConditionalState(
                eTag: "\"v1\"", lastModified: "Thu, 09 Jul 2026 08:00:00 GMT"
            )
        ))

        #expect(response.status == .modified)
        #expect(response.entries.count == 1)
        #expect(response.conditionalState?.eTag == "\"v2\"")
        let sent = try #require(await client.lastRequest)
        #expect(sent.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
        #expect(sent.value(forHTTPHeaderField: "If-Modified-Since") == "Thu, 09 Jul 2026 08:00:00 GMT")
        #expect(sent.value(forHTTPHeaderField: "User-Agent") == "Prism/1.0 support@example.com")
    }

    @Test("A user-supplied personal feed is allowed only through the validated local-use path")
    func userSuppliedPersonalFeed() async throws {
        let source = try NewsSourceDescriptor(
            sourceID: "user.rss.fixture", displayName: "User Feed",
            feedURL: URL(string: "https://example.gov/feed.xml")!,
            homepageURL: URL(string: "https://example.gov")!,
            termsURL: URL(string: "https://example.gov/terms")!,
            sourceKind: .userSupplied, languages: ["en-US"],
            licenseID: "USER-SUPPLIED-RIGHTS-UNVERIFIED",
            permittedUse: .personalOnly,
            attributionText: "User supplied", minimumRefreshSeconds: 3_600,
            maximumEntriesPerResponse: 100, isEnabled: true
        )
        let client = StubNewsHTTPClient(response: HTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/rss+xml"],
            body: validRSS
        ))
        let provider = makeProvider(client: client)
        let response = try await provider.fetch(NewsProviderRequest(
            source: source, conditionalState: nil,
            cutoff: now.addingTimeInterval(-86_400), maximumEntries: 100,
            requestedAt: now
        ))
        #expect(response.entries.count == 1)
        #expect(await client.requestCount == 1)
    }

    @Test("Maps 304 to a successful not-modified response")
    func notModified() async throws {
        let client = StubNewsHTTPClient(response: HTTPResponse(statusCode: 304, headers: [:], body: Data()))
        let provider = makeProvider(client: client)
        let response = try await provider.fetch(try request(conditionalState: .init(eTag: "x", lastModified: nil)))
        #expect(response.status == .notModified)
        #expect(response.entries.isEmpty)
        #expect(response.conditionalState?.eTag == "x")
    }

    @Test("Maps Retry-After without parsing the body")
    func rateLimited() async throws {
        let client = StubNewsHTTPClient(response: HTTPResponse(
            statusCode: 429, headers: ["Retry-After": "120"], body: Data("not xml".utf8)
        ))
        let provider = makeProvider(client: client)
        do {
            _ = try await provider.fetch(try request())
            Issue.record("Expected rate limit")
        } catch let NewsProviderError.rateLimited(retryAfter) {
            #expect(retryAfter == now.addingTimeInterval(120))
        }
    }

    @Test("Rejects unsafe DNS resolution before HTTP")
    func rejectsDNSRebindingTarget() async throws {
        let client = StubNewsHTTPClient(response: HTTPResponse(statusCode: 200, headers: [:], body: validRSS))
        let provider = RSSAtomNewsProvider(
            httpClient: client,
            hostResolver: StubFeedHostResolver(addresses: ["10.0.0.4"]),
            userAgent: "Prism/1.0 support@example.com"
        )
        await #expect(throws: NewsProviderError.transportUnavailable) {
            _ = try await provider.fetch(try request())
        }
        #expect(await client.requestCount == 0)
    }

    @Test(arguments: [
        ProviderFailureFixture(error: .timeout, expected: .timeout),
        ProviderFailureFixture(error: .cancelled, expected: .cancelled),
        ProviderFailureFixture(error: .transportUnavailable, expected: .transportUnavailable),
        ProviderFailureFixture(error: .responseTooLarge(maximumBytes: 1), expected: .responseTooLarge),
        ProviderFailureFixture(error: .invalidResponse, expected: .redirectNotPermitted)
    ])
    func mapsTransportFailures(fixture: ProviderFailureFixture) async throws {
        let client = StubNewsHTTPClient(result: .failure(fixture.error))
        let provider = makeProvider(client: client)
        await #expect(throws: fixture.expected) {
            _ = try await provider.fetch(try request())
        }
    }

    @Test(arguments: [
        ProviderStatusFixture(code: 401, expected: .unauthorized),
        ProviderStatusFixture(code: 403, expected: .unauthorized),
        ProviderStatusFixture(code: 500, expected: .serviceUnavailable),
        ProviderStatusFixture(code: 503, expected: .serviceUnavailable),
        ProviderStatusFixture(code: 418, expected: .malformedResponse)
    ])
    func mapsHTTPFailures(fixture: ProviderStatusFixture) async throws {
        let client = StubNewsHTTPClient(response: HTTPResponse(
            statusCode: fixture.code, headers: [:], body: Data()
        ))
        let provider = makeProvider(client: client)
        await #expect(throws: fixture.expected) {
            _ = try await provider.fetch(try request())
        }
    }

    @Test("Revalidates the final URL and rejects cross-origin redirects")
    func rejectsCrossOriginFinalURL() async throws {
        let client = StubNewsHTTPClient(response: HTTPResponse(
            statusCode: 200, headers: [:], body: validRSS,
            finalURL: URL(string: "https://attacker.example/feed")
        ))
        let provider = makeProvider(client: client)
        await #expect(throws: NewsProviderError.redirectNotPermitted) {
            _ = try await provider.fetch(try request())
        }
    }

    @Test("Rejects content that is not XML before parsing")
    func rejectsUnsupportedFormat() async throws {
        let client = StubNewsHTTPClient(response: HTTPResponse(
            statusCode: 200, headers: ["Content-Type": "application/json"], body: validRSS
        ))
        let provider = makeProvider(client: client)
        await #expect(throws: NewsProviderError.unsupportedFormat) {
            _ = try await provider.fetch(try request())
        }
    }

    @Test("HTTP redirect policy allows one same-origin hop only")
    func redirectPolicy() throws {
        let origin = try #require(URL(string: "https://example.gov/feed"))
        let firstHop = URL(string: "https://example.gov:443/v2")!
        let secondHop = URL(string: "https://example.gov/v3")!
        let otherOrigin = URL(string: "https://other.gov/feed")!
        var policy = SameOriginHTTPRedirectPolicy(origin: origin)
        let firstAllowed = policy.shouldFollow(firstHop)
        let secondAllowed = policy.shouldFollow(secondHop)
        #expect(firstAllowed)
        #expect(!secondAllowed)

        var crossOrigin = SameOriginHTTPRedirectPolicy(origin: origin)
        let crossOriginAllowed = crossOrigin.shouldFollow(otherOrigin)
        #expect(!crossOriginAllowed)
    }

    private func makeProvider(client: StubNewsHTTPClient) -> RSSAtomNewsProvider {
        RSSAtomNewsProvider(
            httpClient: client,
            hostResolver: StubFeedHostResolver(addresses: ["93.184.216.34"]),
            userAgent: "Prism/1.0 support@example.com"
        )
    }

    private func request(
        conditionalState: NewsConditionalState? = nil
    ) throws -> NewsProviderRequest {
        let source = try NewsSourceDescriptor(
            sourceID: "official.example", displayName: "Official Example",
            feedURL: URL(string: "https://example.gov/feed.xml")!,
            homepageURL: URL(string: "https://example.gov")!,
            termsURL: URL(string: "https://example.gov/terms")!,
            sourceKind: .officialBuiltIn, languages: ["en-US"],
            licenseID: "official-public", permittedUse: .commercialDisplay,
            attributionText: "Official Example", minimumRefreshSeconds: 3_600,
            maximumEntriesPerResponse: 100, isEnabled: true
        )
        return try NewsProviderRequest(
            source: source, conditionalState: conditionalState,
            cutoff: now.addingTimeInterval(-86_400), maximumEntries: 100,
            requestedAt: now
        )
    }

    private var validRSS: Data {
        Data("""
        <rss><channel><item><guid>1</guid><title>Decision</title>
        <link>https://example.gov/decision</link>
        <pubDate>Fri, 10 Jul 2026 08:00:00 GMT</pubDate>
        </item></channel></rss>
        """.utf8)
    }
}

private actor StubNewsHTTPClient: HTTPClient {
    private let result: Result<HTTPResponse, HTTPClientError>
    private(set) var requestCount = 0
    private(set) var lastRequest: URLRequest?

    init(response: HTTPResponse) { result = .success(response) }
    init(result: Result<HTTPResponse, HTTPClientError>) { self.result = result }

    func send(
        _ request: URLRequest,
        timeout: TimeInterval,
        maximumResponseBytes: Int
    ) async throws -> HTTPResponse {
        requestCount += 1
        lastRequest = request
        return try result.get()
    }
}

struct ProviderFailureFixture: Sendable, CustomTestStringConvertible {
    let error: HTTPClientError
    let expected: NewsProviderError
    var testDescription: String { "\(error) -> \(expected)" }
}

struct ProviderStatusFixture: Sendable, CustomTestStringConvertible {
    let code: Int
    let expected: NewsProviderError
    var testDescription: String { "HTTP \(code) -> \(expected)" }
}

private struct StubFeedHostResolver: FeedHostResolving {
    let addresses: [String]
    func resolve(host: String) async throws -> [String] { addresses }
}
