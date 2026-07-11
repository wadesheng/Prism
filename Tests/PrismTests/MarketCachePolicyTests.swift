import Foundation
import Testing
@testable import Prism

@Suite("Market cache freshness policy")
struct MarketCachePolicyTests {
    private let now = Date(timeIntervalSince1970: 1_767_312_000)

    @Test("Fresh cached data avoids a provider request at the exact TTL boundary")
    func freshCache() async throws {
        let cached = try makeQuote(retrievedAt: now.addingTimeInterval(-3_600))
        let calls = PolicyCallCounter()
        let policy = try MarketCachePolicy<MarketQuote>(ttlSeconds: 3_600)

        let result = await policy.resolve(cached: cached, now: now) {
            await calls.record()
            throw ProviderError.timeout
        }

        #expect(result == .fresh(cached, age: 3_600))
        #expect(await calls.value == 0)
    }

    @Test("Provider failure returns explicit stale cache with exact age")
    func staleFallback() async throws {
        let cached = try makeQuote(retrievedAt: now.addingTimeInterval(-30 * 3_600))
        let policy = try MarketCachePolicy<MarketQuote>(ttlSeconds: 24 * 3_600)

        let result = await policy.resolve(cached: cached, now: now) {
            throw ProviderError.timeout
        }

        #expect(result == .stale(cached, age: 30 * 3_600, failure: .timeout))
    }

    @Test("Successful refresh replaces an expired cached value")
    func successfulRefresh() async throws {
        let cached = try makeQuote(retrievedAt: now.addingTimeInterval(-30 * 3_600))
        let refreshed = try makeQuote(retrievedAt: now)
        let policy = try MarketCachePolicy<MarketQuote>(ttlSeconds: 24 * 3_600)

        let result = await policy.resolve(cached: cached, now: now) { refreshed }

        #expect(result == .refreshed(refreshed))
    }

    @Test("No cache and future cache remain explicitly unavailable")
    func unavailableStates() async throws {
        let policy = try MarketCachePolicy<MarketQuote>(ttlSeconds: 3_600)
        let missing = await policy.resolve(cached: nil, now: now) {
            throw ProviderError.transportUnavailable
        }
        #expect(missing == .unavailable(failure: .transportUnavailable))

        let future = try makeQuote(retrievedAt: now.addingTimeInterval(1))
        let futureResult = await policy.resolve(cached: future, now: now) {
            throw ProviderError.timeout
        }
        #expect(futureResult == .unavailable(failure: .timeout))
    }

    @Test("Policy rejects zero and provider TTLs beyond 36 hours")
    func ttlValidation() {
        #expect(throws: MarketCachePolicyError.invalidTTL) {
            try MarketCachePolicy<MarketQuote>(ttlSeconds: 0)
        }
        #expect(throws: MarketCachePolicyError.invalidTTL) {
            try MarketCachePolicy<MarketQuote>(
                ttlSeconds: ProviderDescriptor.maximumTTLSeconds + 1
            )
        }
    }

    private func makeQuote(retrievedAt: Date) throws -> MarketQuote {
        let marketTime = min(retrievedAt, now)
        let provenance = try ExternalDataProvenance(
            providerID: "fake-provider",
            sourceName: "Fake Provider",
            sourceURL: URL(string: "https://example.com/data")!,
            retrievedAt: retrievedAt,
            marketTime: marketTime,
            isDelayed: false,
            delaySeconds: nil,
            licenseID: "commercial-test",
            permittedUse: .commercialDisplay,
            termsURL: URL(string: "https://example.com/terms")!
        )
        return try MarketQuote(
            instrument: InstrumentIdentifier(venue: .nasdaq, symbol: "AAPL"),
            price: Money(210, currency: .usd),
            marketTime: marketTime,
            provenance: provenance
        )
    }
}

private actor PolicyCallCounter {
    private(set) var value = 0
    func record() { value += 1 }
}
