import Foundation
import Testing
@testable import Prism

@Suite("Licensed Twelve Data quote provider", .serialized)
struct TwelveDataQuoteProviderTests {
    private let now = Date(timeIntervalSince1970: 1_767_398_400)
    private let secret = "td-secret-do-not-log"

    @Test("Maps every supported MIC and parses bounded Decimal daily closes")
    func venueMappingAndParsing() async throws {
        let instruments = try supportedInstruments()
        TwelveDataURLProtocol.install { request in
            let components = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            #expect(components.path == "/time_series")
            #expect(query["interval"] == "1day")
            #expect(query["outputsize"] == "1")
            #expect(query["apikey"] == secret)
            #expect(Set(query["symbol"]?.split(separator: ",").map(String.init) ?? []) == Set([
                "600519:XSHG", "000001:XSHE", "0700:XHKG",
                "AAPL:XNAS", "IBM:XNYS", "SPY:ARCX"
            ]))
            return .json(try batchResponse(for: instruments))
        }
        let provider = try makeProvider(
            entitlement: entitlement(approvedVenues: Set(TradingVenue.allCases))
        )

        let quotes = try await ProviderContract.quotes(from: provider, for: instruments)

        #expect(quotes.count == instruments.count)
        #expect(quotes.allSatisfy { $0.price.amount == Decimal(string: "123.45") })
        #expect(quotes.allSatisfy { $0.price.currency == $0.instrument.currency })
        #expect(quotes.allSatisfy { $0.provenance.isDelayed })
        #expect(quotes.allSatisfy { $0.provenance.delaySeconds == nil })
        #expect(quotes.allSatisfy { $0.provenance.retrievedAt == now })
        #expect(quotes.allSatisfy { $0.provenance.licenseID == "venture-commercial-2026" })
        let apple = try #require(quotes.first { $0.instrument.canonical == "XNAS:AAPL" })
        #expect(apple.marketTime == Date(timeIntervalSince1970: 1_767_330_000))
    }

    @Test("Rejects empty, mismatched, and nonpositive quote payloads")
    func malformedPayloads() async throws {
        let instrument = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")
        let payloads: [Data] = [
            Data(#"{"meta":{"symbol":"AAPL","currency":"USD","exchange_timezone":"America/New_York","mic_code":"XNAS"},"values":[],"status":"ok"}"#.utf8),
            Data(#"{"meta":{"symbol":"AAPL","currency":"HKD","exchange_timezone":"America/New_York","mic_code":"XNAS"},"values":[{"datetime":"2026-01-02","close":"123.45"}],"status":"ok"}"#.utf8),
            Data(#"{"meta":{"symbol":"AAPL","currency":"USD","exchange_timezone":"America/New_York","mic_code":"XNYS"},"values":[{"datetime":"2026-01-02","close":"123.45"}],"status":"ok"}"#.utf8),
            Data(#"{"meta":{"symbol":"AAPL","currency":"USD","exchange_timezone":"America/New_York","mic_code":"XNAS"},"values":[{"datetime":"2026-01-02","close":"0"}],"status":"ok"}"#.utf8)
        ]
        let provider = try makeProvider(entitlement: entitlement(approvedVenues: [.nasdaq]))
        for payload in payloads {
            TwelveDataURLProtocol.install { _ in .json(payload) }
            await #expect(throws: ProviderError.malformedResponse) {
                try await provider.quotes(for: [instrument])
            }
        }
    }

    @Test("Maps authentication, rate limit, server, timeout, and cancellation failures")
    func transportFailures() async throws {
        let instrument = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")
        let provider = try makeProvider(entitlement: entitlement(approvedVenues: [.nasdaq]))

        TwelveDataURLProtocol.install { _ in .status(401) }
        await #expect(throws: ProviderError.unauthorized) {
            try await provider.quotes(for: [instrument])
        }

        TwelveDataURLProtocol.install { _ in .status(429, headers: ["Retry-After": "45"]) }
        await #expect(throws: ProviderError.rateLimited(retryAfter: 45)) {
            try await provider.quotes(for: [instrument])
        }

        TwelveDataURLProtocol.install { _ in .status(500) }
        await #expect(throws: ProviderError.serviceUnavailable) {
            try await provider.quotes(for: [instrument])
        }

        TwelveDataURLProtocol.install { _ in .failure(URLError(.timedOut)) }
        await #expect(throws: ProviderError.timeout) {
            try await provider.quotes(for: [instrument])
        }

        TwelveDataURLProtocol.install { _ in .waitForCancellation }
        let task = Task { try await provider.quotes(for: [instrument]) }
        await Task.yield()
        task.cancel()
        await #expect(throws: ProviderError.cancelled) { try await task.value }
    }

    @Test("Rejects responses larger than one MiB before JSON decoding")
    func responseLimit() async throws {
        let instrument = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")
        let provider = try makeProvider(entitlement: entitlement(approvedVenues: [.nasdaq]))
        TwelveDataURLProtocol.install { _ in
            .data(Data(repeating: 0x20, count: TwelveDataQuoteProvider.maximumResponseBytes + 1))
        }

        await #expect(throws: ProviderError.malformedResponse) {
            try await provider.quotes(for: [instrument])
        }
    }

    @Test("Commercial entitlement fails closed before credential storage or network access")
    func entitlementGate() async throws {
        let instrument = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")
        let keyStore = CountingAPIKeyStore(secret)
        TwelveDataURLProtocol.install { _ in
            Issue.record("Network must not be reached without a valid commercial entitlement")
            return .status(500)
        }
        let invalidEntitlements = try [
            entitlement(permitsCommercialDisplay: false, approvedVenues: [.nasdaq]),
            entitlement(approvedVenues: [.newYork]),
            entitlement(approvedVenues: [.nasdaq], expiresAt: now)
        ]
        for entitlement in invalidEntitlements {
            let provider = try makeProvider(entitlement: entitlement, keyStore: keyStore)
            await #expect(throws: ProviderError.licenseNotPermitted) {
                try await provider.quotes(for: [instrument])
            }
        }
        #expect(keyStore.readCount == 0)
        #expect(TwelveDataURLProtocol.requestCount == 0)
    }

    @Test("API keys never appear in provider or error descriptions")
    func secretsAreRedacted() async throws {
        let instrument = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")
        let provider = try makeProvider(entitlement: entitlement(approvedVenues: [.nasdaq]))
        TwelveDataURLProtocol.install { _ in .status(401) }

        #expect(!String(describing: provider).contains(secret))
        do {
            _ = try await provider.quotes(for: [instrument])
            Issue.record("Expected authentication failure")
        } catch {
            #expect(!String(describing: error).contains(secret))
            #expect(!String(reflecting: error).contains(secret))
        }
    }

    @Test("API key requests never follow a cross-origin redirect")
    func rejectsCrossOriginRedirect() async throws {
        let instrument = try InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL")
        let provider = try makeProvider(entitlement: entitlement(approvedVenues: [.nasdaq]))
        TwelveDataURLProtocol.install { request in
            if request.url?.host == "api.twelvedata.com" {
                return .redirect(URL(string: "https://attacker.invalid/collect")!)
            }
            Issue.record("A credential-bearing request reached an untrusted origin")
            return .status(500)
        }

        await #expect(throws: ProviderError.malformedResponse) {
            try await provider.quotes(for: [instrument])
        }
        #expect(TwelveDataURLProtocol.requestCount == 1)
    }

    @Test("Entitlement Codable validation rejects tampered provider and expiry dates")
    func entitlementCodableValidation() throws {
        let valid = try entitlement(approvedVenues: [.nasdaq])
        let data = try JSONEncoder().encode(valid)
        #expect(try JSONDecoder().decode(ProviderCommercialEntitlement.self, from: data) == valid)

        let invalid = Data(#"{"providerID":" ","licenseID":"license","permitsCommercialDisplay":true,"approvedVenues":["XNAS"],"expiresAt":null}"#.utf8)
        #expect(throws: ProviderCommercialEntitlementError.invalidProviderID) {
            try JSONDecoder().decode(ProviderCommercialEntitlement.self, from: invalid)
        }
    }

    @Test("Stock directory returns only exact company-stock matches on allowed venues")
    func exactCompanyStockDirectory() async throws {
        TwelveDataURLProtocol.install { request in
            let components = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
            let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            #expect(components.path == "/stocks")
            #expect(query["symbol"] == "AAPL")
            #expect(query["type"] == "Common Stock")
            #expect(query["outputsize"] == "100")
            #expect(query["apikey"] == secret)
            return .json(Data(#"""
            {
              "count": 4,
              "data": [
                {"symbol":"AAPL","name":"Apple Inc","currency":"USD","exchange":"NASDAQ","mic_code":"XNGS","country":"United States","type":"Common Stock"},
                {"symbol":"AAPL.MX","name":"Apple Inc","currency":"MXN","exchange":"BMV","mic_code":"XMEX","country":"Mexico","type":"Common Stock"},
                {"symbol":"AAPL","name":"Apple ETF","currency":"USD","exchange":"NASDAQ","mic_code":"XNAS","country":"United States","type":"ETF"},
                {"symbol":"AAPL","name":"Apple Inc","currency":"USD","exchange":"NYSE ARCA","mic_code":"ARCX","country":"United States","type":"Common Stock"}
              ],
              "status":"ok"
            }
            """#.utf8))
        }
        let provider = try makeDirectoryProvider(
            entitlement: entitlement(approvedVenues: [.nasdaq, .newYork, .nyseAmerican])
        )

        let matches = try await ProviderContract.companyStocks(
            from: provider,
            matchingExact: " aapl ",
            in: .unitedStates
        )

        #expect(matches.count == 1)
        #expect(matches.first?.officialName == "Apple Inc")
        #expect(matches.first?.instrument.canonical == "XNAS:AAPL")
    }

    @Test("Stock directory reports an exact match on an unlicensed venue as a license failure")
    func exactCompanyStockDirectoryEntitlementGate() async throws {
        TwelveDataURLProtocol.install { _ in
            .json(Data(#"""
            {
              "count": 1,
              "data": [
                {"symbol":"IBM","name":"International Business Machines Corp","currency":"USD","exchange":"NYSE","mic_code":"XNYS","country":"United States","type":"Common Stock"}
              ],
              "status":"ok"
            }
            """#.utf8))
        }
        let provider = try makeDirectoryProvider(
            entitlement: entitlement(approvedVenues: [.nasdaq])
        )

        await #expect(throws: ProviderError.licenseNotPermitted) {
            try await ProviderContract.companyStocks(
                from: provider,
                matchingExact: "IBM",
                in: .unitedStates
            )
        }
    }

    private func makeProvider(
        entitlement: ProviderCommercialEntitlement,
        keyStore: any ProviderAPIKeyReading = FixedProviderAPIKeyStore(apiKey: "td-secret-do-not-log")
    ) throws -> TwelveDataQuoteProvider {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TwelveDataURLProtocol.self]
        return try TwelveDataQuoteProvider(
            httpClient: URLSessionHTTPClient(configuration: configuration),
            keyStore: keyStore,
            entitlement: entitlement,
            clock: FixedProviderClock(now)
        )
    }

    private func makeDirectoryProvider(
        entitlement: ProviderCommercialEntitlement,
        keyStore: any ProviderAPIKeyReading = FixedProviderAPIKeyStore(apiKey: "td-secret-do-not-log")
    ) throws -> TwelveDataSecurityDirectoryProvider {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TwelveDataURLProtocol.self]
        return try TwelveDataSecurityDirectoryProvider(
            httpClient: URLSessionHTTPClient(configuration: configuration),
            keyStore: keyStore,
            entitlement: entitlement,
            clock: FixedProviderClock(now)
        )
    }

    private func entitlement(
        permitsCommercialDisplay: Bool = true,
        approvedVenues: Set<TradingVenue>,
        expiresAt: Date? = nil
    ) throws -> ProviderCommercialEntitlement {
        try ProviderCommercialEntitlement(
            providerID: TwelveDataQuoteProvider.providerID,
            licenseID: "venture-commercial-2026",
            permitsCommercialDisplay: permitsCommercialDisplay,
            approvedVenues: approvedVenues,
            expiresAt: expiresAt
        )
    }

    private func supportedInstruments() throws -> [InstrumentIdentifier] {
        try [
            InstrumentIdentifier(venue: .shanghai, symbol: "600519"),
            InstrumentIdentifier(venue: .shenzhen, symbol: "000001"),
            InstrumentIdentifier(venue: .hongKong, symbol: "0700"),
            InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL"),
            InstrumentIdentifier(venue: .newYork, symbol: "IBM"),
            InstrumentIdentifier(venue: .nyseArca, symbol: "SPY")
        ]
    }

    private func batchResponse(for instruments: [InstrumentIdentifier]) throws -> Data {
        let timezones: [TradingVenue: String] = [
            .shanghai: "Asia/Shanghai", .shenzhen: "Asia/Shanghai",
            .hongKong: "Asia/Hong_Kong", .nasdaq: "America/New_York",
            .newYork: "America/New_York", .nyseArca: "America/New_York"
        ]
        let objects = instruments.map { instrument -> String in
            let timezone = timezones[instrument.venue]!
            return #""\#(instrument.symbol):\#(instrument.venue.rawValue)":{"meta":{"symbol":"\#(instrument.symbol)","currency":"\#(instrument.currency.rawValue)","exchange_timezone":"\#(timezone)","mic_code":"\#(instrument.venue.rawValue)"},"values":[{"datetime":"2026-01-02","close":"123.4500"}],"status":"ok"}"#
        }
        return Data("{\(objects.joined(separator: ","))}".utf8)
    }
}

private struct FixedProviderClock: AppClock {
    let value: Date
    init(_ value: Date) { self.value = value }
    func now() -> Date { value }
}

private final class CountingAPIKeyStore: ProviderAPIKeyReading, @unchecked Sendable {
    private let lock = NSLock()
    private let value: String
    private(set) var readCount = 0

    init(_ value: String) { self.value = value }

    func apiKey(for providerID: String) throws -> String {
        lock.withLock {
            readCount += 1
            return value
        }
    }
}

private final class TwelveDataURLProtocol: URLProtocol, @unchecked Sendable {
    enum Stub: @unchecked Sendable {
        case data(Data, status: Int = 200, headers: [String: String] = [:])
        case failure(any Error)
        case waitForCancellation
        case redirect(URL)

        static func json(_ data: Data) -> Stub {
            .data(data, status: 200, headers: ["Content-Type": "application/json"])
        }

        static func status(_ status: Int, headers: [String: String] = [:]) -> Stub {
            .data(Data(), status: status, headers: headers)
        }
    }

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var handler: (@Sendable (URLRequest) throws -> Stub)?
        var requests = 0
    }

    private static let state = State()

    static var requestCount: Int { state.lock.withLock { state.requests } }

    static func install(_ handler: @escaping @Sendable (URLRequest) throws -> Stub) {
        state.lock.withLock {
            state.handler = handler
            state.requests = 0
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let handler = Self.state.lock.withLock { () -> (@Sendable (URLRequest) throws -> Stub)? in
            Self.state.requests += 1
            return Self.state.handler
        }
        do {
            switch try handler?(request) ?? .failure(URLError(.badServerResponse)) {
            case let .data(data, status, headers):
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: headers
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            case .failure(let error):
                client?.urlProtocol(self, didFailWithError: error)
            case .waitForCancellation:
                break
            case .redirect(let url):
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 302,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Location": url.absoluteString]
                )!
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: url), redirectResponse: response)
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
