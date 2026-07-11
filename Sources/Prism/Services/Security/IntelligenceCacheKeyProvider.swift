import Foundation

public enum IntelligenceCacheKeyProviderError: Error, Equatable, Sendable {
    case missing
    case malformed
    case keychainLocked
    case accessDenied
    case osStatus(Int32)
    case randomGenerationFailed(Int32)
}

public protocol IntelligenceCacheKeyProvider: Sendable {
    func key() throws -> Data
}

public struct FixedIntelligenceCacheKeyProvider: IntelligenceCacheKeyProvider {
    private let value: Data

    public init(key: Data) { value = key }

    public func key() throws -> Data {
        guard value.count == 32 else { throw IntelligenceCacheKeyProviderError.malformed }
        return value
    }
}

public struct KeychainIntelligenceCacheKeyProvider: IntelligenceCacheKeyProvider {
    public static let defaultService = "com.wadesheng.Prism.intelligence-cache-key"
    public static let defaultAccount = "primary"

    private let provider: KeychainLedgerKeyProvider

    public init(
        service: String = Self.defaultService,
        account: String = Self.defaultAccount,
        createIfMissing: Bool = true
    ) {
        provider = KeychainLedgerKeyProvider(
            service: service, account: account, createIfMissing: createIfMissing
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
        do { return try provider.key() }
        catch let error as LedgerKeyProviderError {
            switch error {
            case .missing: throw IntelligenceCacheKeyProviderError.missing
            case .malformed: throw IntelligenceCacheKeyProviderError.malformed
            case .keychainLocked: throw IntelligenceCacheKeyProviderError.keychainLocked
            case .accessDenied: throw IntelligenceCacheKeyProviderError.accessDenied
            case .osStatus(let status): throw IntelligenceCacheKeyProviderError.osStatus(status)
            case .randomGenerationFailed(let status):
                throw IntelligenceCacheKeyProviderError.randomGenerationFailed(status)
            }
        }
    }
}
