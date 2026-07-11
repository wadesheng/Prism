import Foundation

public protocol ProvenancedMarketData: Equatable, Sendable {
    var provenance: ExternalDataProvenance { get }
}

extension MarketQuote: ProvenancedMarketData {}
extension ExternalFXRate: ProvenancedMarketData {}

public enum MarketCachePolicyError: Error, Equatable, Sendable {
    case invalidTTL
}

public enum MarketCacheResolution<Value: ProvenancedMarketData>: Equatable, Sendable {
    case fresh(Value, age: TimeInterval)
    case refreshed(Value)
    case stale(Value, age: TimeInterval, failure: ProviderError)
    case unavailable(failure: ProviderError)
}

public struct MarketCachePolicy<Value: ProvenancedMarketData>: Sendable {
    public let ttlSeconds: Int

    public init(ttlSeconds: Int) throws {
        guard (1...ProviderDescriptor.maximumTTLSeconds).contains(ttlSeconds) else {
            throw MarketCachePolicyError.invalidTTL
        }
        self.ttlSeconds = ttlSeconds
    }

    public func resolve(
        cached: Value?,
        now: Date,
        fetch: @escaping @Sendable () async throws -> Value
    ) async -> MarketCacheResolution<Value> {
        guard BusinessDateValidator.isSupportedUTCInstant(now) else {
            return .unavailable(failure: .malformedResponse)
        }
        let cachedAge = cached.map { now.timeIntervalSince($0.provenance.retrievedAt) }
        if let cached, let cachedAge,
           cachedAge >= 0,
           cachedAge <= TimeInterval(ttlSeconds) {
            return .fresh(cached, age: cachedAge)
        }

        do {
            let refreshed = try await fetch()
            let age = now.timeIntervalSince(refreshed.provenance.retrievedAt)
            guard age >= 0, age <= TimeInterval(ttlSeconds) else {
                return fallback(
                    cached: cached,
                    cachedAge: cachedAge,
                    failure: .malformedResponse
                )
            }
            return .refreshed(refreshed)
        } catch {
            return fallback(
                cached: cached,
                cachedAge: cachedAge,
                failure: normalized(error)
            )
        }
    }

    private func fallback(
        cached: Value?,
        cachedAge: TimeInterval?,
        failure: ProviderError
    ) -> MarketCacheResolution<Value> {
        if let cached, let cachedAge, cachedAge >= 0 {
            return .stale(cached, age: cachedAge, failure: failure)
        }
        return .unavailable(failure: failure)
    }

    private func normalized(_ error: any Error) -> ProviderError {
        if Task.isCancelled || error is CancellationError { return .cancelled }
        if let providerError = error as? ProviderError { return providerError }
        if let urlError = error as? URLError, urlError.code == .timedOut { return .timeout }
        return .malformedResponse
    }
}
