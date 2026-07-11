import Foundation
import Testing
@testable import Prism

@Suite("ECB informational reference FX provider", .serialized)
struct ECBReferenceFXProviderTests {
    private let now = Date(timeIntervalSince1970: 1_783_728_000)

    @Test("Derives CNY, HKD, and USD crosses from EUR observations")
    func crossRates() async throws {
        ECBURLProtocol.install { request in
            #expect(request.url?.absoluteString == "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")
            return .xml(Self.fixture)
        }
        let provider = try makeProvider()
        let usdCNY = try CurrencyPair(base: .usd, quote: .cny)
        let cnyHKD = try CurrencyPair(base: .cny, quote: .hkd)

        let rates = try await ProviderContract.rates(
            from: provider,
            for: [usdCNY, cnyHKD]
        )

        #expect(rates.count == 2)
        let first = try #require(rates.first { $0.base == .usd && $0.quote == .cny })
        #expect(first.rate == Decimal(string: "6.5"))
        #expect(first.usage == .referenceInformational)
        #expect(first.marketTime == Date(timeIntervalSince1970: 1_783_641_600))
        #expect(first.provenance.sourceName == "European Central Bank reference rates")
        #expect(first.provenance.isDelayed)
        #expect(first.sourceObservations == [
            try ExternalFXSourceObservation(currency: .usd, unitsPerEUR: 1.2),
            try ExternalFXSourceObservation(currency: .cny, unitsPerEUR: 7.8)
        ])

        let second = try #require(rates.first { $0.base == .cny && $0.quote == .hkd })
        #expect(second.rate == Decimal(string: "1.2"))
    }

    @Test("A Friday publication remains valid during the weekend")
    func weekendPublication() async throws {
        ECBURLProtocol.install { _ in .xml(Self.fixture) }
        let provider = try makeProvider()
        let rate = try #require(
            try await provider.rates(for: [CurrencyPair(base: .hkd, quote: .usd)]).first
        )

        #expect(rate.marketTime < now)
        #expect(rate.provenance.retrievedAt == now)
    }

    @Test("Rejects malformed XML, duplicate currencies, missing observations, and invalid rates")
    func malformedPayloads() async throws {
        let provider = try makeProvider()
        let pair = try CurrencyPair(base: .usd, quote: .cny)
        let payloads = [
            Data("<not-closed>".utf8),
            Data(Self.fixture.replacingOccurrences(
                of: "<Cube currency='HKD' rate='9.36'/>",
                with: "<Cube currency='USD' rate='1.3'/>"
            ).utf8),
            Data(Self.fixture.replacingOccurrences(
                of: "<Cube currency='CNY' rate='7.8'/>",
                with: ""
            ).utf8),
            Data(Self.fixture.replacingOccurrences(of: "rate='7.8'", with: "rate='0'").utf8)
        ]
        for payload in payloads {
            ECBURLProtocol.install { _ in .xml(payload) }
            await #expect(throws: ProviderError.malformedResponse) {
                try await provider.rates(for: [pair])
            }
        }
    }

    @Test("Maps timeout, cancellation, HTTP failures, and response limits")
    func transportAndLimits() async throws {
        let provider = try makeProvider()
        let pair = try CurrencyPair(base: .usd, quote: .cny)

        ECBURLProtocol.install { _ in .failure(URLError(.timedOut)) }
        await #expect(throws: ProviderError.timeout) {
            try await provider.rates(for: [pair])
        }

        ECBURLProtocol.install { _ in .status(500) }
        await #expect(throws: ProviderError.serviceUnavailable) {
            try await provider.rates(for: [pair])
        }

        ECBURLProtocol.install { _ in
            .data(Data(repeating: 0x20, count: ECBReferenceFXProvider.maximumResponseBytes + 1))
        }
        await #expect(throws: ProviderError.malformedResponse) {
            try await provider.rates(for: [pair])
        }

        ECBURLProtocol.install { _ in .waitForCancellation }
        let task = Task { try await provider.rates(for: [pair]) }
        await Task.yield()
        task.cancel()
        await #expect(throws: ProviderError.cancelled) { try await task.value }
    }

    private func makeProvider() throws -> ECBReferenceFXProvider {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ECBURLProtocol.self]
        return try ECBReferenceFXProvider(
            httpClient: URLSessionHTTPClient(configuration: configuration),
            clock: ECBFixedClock(now)
        )
    }

    private static let fixture = """
    <?xml version='1.0' encoding='UTF-8'?>
    <gesmes:Envelope xmlns:gesmes='http://www.gesmes.org/xml/2002-08-01' xmlns='http://www.ecb.int/vocabulary/2002-08-01/eurofxref'>
      <Cube>
        <Cube time='2026-07-10'>
          <Cube currency='USD' rate='1.2'/>
          <Cube currency='CNY' rate='7.8'/>
          <Cube currency='HKD' rate='9.36'/>
        </Cube>
      </Cube>
    </gesmes:Envelope>
    """
}

private struct ECBFixedClock: AppClock {
    let value: Date
    init(_ value: Date) { self.value = value }
    func now() -> Date { value }
}

private final class ECBURLProtocol: URLProtocol, @unchecked Sendable {
    enum Stub: @unchecked Sendable {
        case data(Data, status: Int = 200, headers: [String: String] = [:])
        case failure(any Error)
        case waitForCancellation

        static func xml(_ value: String) -> Stub { xml(Data(value.utf8)) }
        static func xml(_ value: Data) -> Stub {
            .data(value, status: 200, headers: ["Content-Type": "application/xml"])
        }
        static func status(_ value: Int) -> Stub { .data(Data(), status: value) }
    }

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var handler: (@Sendable (URLRequest) throws -> Stub)?
    }
    private static let state = State()

    static func install(_ handler: @escaping @Sendable (URLRequest) throws -> Stub) {
        state.lock.withLock { state.handler = handler }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let handler = Self.state.lock.withLock { Self.state.handler }
        do {
            switch try handler?(request) ?? .failure(URLError(.badServerResponse)) {
            case let .data(data, status, headers):
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: status,
                    httpVersion: "HTTP/1.1", headerFields: headers
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            case .failure(let error):
                client?.urlProtocol(self, didFailWithError: error)
            case .waitForCancellation:
                break
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
