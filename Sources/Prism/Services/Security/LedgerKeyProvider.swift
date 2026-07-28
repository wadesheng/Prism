import Foundation

public enum LedgerKeyProviderError: Error, Equatable, Sendable {
    case missing
    case malformed
    case migrationConflict
    case unsafeStorage
    case storage(Int32)
    case cryptographyUnavailable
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

public struct LocalDatabaseLedgerKeyProvider: LedgerKeyProvider {
    private let provider: LocalDatabaseKeyMaterialProvider

    public init(
        databaseURL: URL,
        legacyFileURL: URL? = nil,
        createIfMissing: Bool = true
    ) {
        provider = LocalDatabaseKeyMaterialProvider(
            databaseURL: databaseURL,
            name: "ledger",
            legacyFileURL: legacyFileURL,
            createIfMissing: createIfMissing
        )
    }

    init(
        databaseURL: URL,
        legacyFileURL: URL? = nil,
        createIfMissing: Bool = true,
        randomBytes: @escaping @Sendable () -> Data
    ) {
        provider = LocalDatabaseKeyMaterialProvider(
            databaseURL: databaseURL,
            name: "ledger",
            legacyFileURL: legacyFileURL,
            createIfMissing: createIfMissing,
            randomBytes: randomBytes
        )
    }

    public func key() throws -> Data {
        do {
            return try provider.key()
        } catch let error as LocalDatabaseKeyMaterialError {
            throw Self.map(error)
        }
    }

    private static func map(
        _ error: LocalDatabaseKeyMaterialError
    ) -> LedgerKeyProviderError {
        switch error {
        case .missing: .missing
        case .malformed: .malformed
        case .migrationConflict: .migrationConflict
        case .unsafeStorage: .unsafeStorage
        case .storage(let code): .storage(code)
        case .cryptographyUnavailable: .cryptographyUnavailable
        }
    }
}
