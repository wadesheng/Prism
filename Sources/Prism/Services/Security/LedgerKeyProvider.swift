import Foundation

public enum LedgerKeyProviderError: Error, Equatable, Sendable {
    case missing
    case malformed
    case keychainLocked
    case accessDenied
    case osStatus(Int32)
    case randomGenerationFailed(Int32)
}

public protocol LedgerKeyProvider: Sendable {
    func key() throws -> Data
}

public struct FixedLedgerKeyProvider: LedgerKeyProvider {
    private let value: Data

    public init(key: Data) {
        value = key
    }

    public func key() throws -> Data {
        guard value.count == 32 else { throw LedgerKeyProviderError.malformed }
        return value
    }
}

public struct InMemoryLedgerKeyProvider: LedgerKeyProvider {
    private let provider: FixedLedgerKeyProvider

    public init(key: Data) {
        provider = FixedLedgerKeyProvider(key: key)
    }

    public func key() throws -> Data {
        try provider.key()
    }
}
