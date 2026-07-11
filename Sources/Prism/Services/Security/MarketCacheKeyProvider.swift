import Foundation

public enum MarketCacheKeyProviderError: Error, Equatable, Sendable {
    case missing
    case malformed
    case keychainLocked
    case accessDenied
    case osStatus(Int32)
    case randomGenerationFailed(Int32)
}

public protocol MarketCacheKeyProvider: Sendable {
    func key() throws -> Data
}

public struct FixedMarketCacheKeyProvider: MarketCacheKeyProvider {
    private let value: Data

    public init(key: Data) { value = key }

    public func key() throws -> Data {
        guard value.count == 32 else { throw MarketCacheKeyProviderError.malformed }
        return value
    }
}

public struct KeychainMarketCacheKeyProvider: MarketCacheKeyProvider {
    public static let defaultService = "com.wadesheng.Prism.market-cache-key"
    public static let defaultAccount = "primary"

    private let provider: KeychainLedgerKeyProvider

    public init(
        service: String = Self.defaultService,
        account: String = Self.defaultAccount,
        createIfMissing: Bool = true
    ) {
        provider = KeychainLedgerKeyProvider(
            service: service,
            account: account,
            createIfMissing: createIfMissing
        )
    }

    init(
        service: String = Self.defaultService,
        account: String = Self.defaultAccount,
        client: any LedgerKeychainClient,
        randomBytes: @escaping @Sendable (Int) throws -> Data,
        createIfMissing: Bool = true
    ) {
        provider = KeychainLedgerKeyProvider(
            service: service,
            account: account,
            client: client,
            randomBytes: randomBytes,
            createIfMissing: createIfMissing
        )
    }

    public func key() throws -> Data {
        do {
            return try provider.key()
        } catch let error as LedgerKeyProviderError {
            throw Self.map(error)
        }
    }

    private static func map(_ error: LedgerKeyProviderError) -> MarketCacheKeyProviderError {
        switch error {
        case .missing: .missing
        case .malformed: .malformed
        case .keychainLocked: .keychainLocked
        case .accessDenied: .accessDenied
        case .osStatus(let status): .osStatus(status)
        case .randomGenerationFailed(let status): .randomGenerationFailed(status)
        }
    }
}
