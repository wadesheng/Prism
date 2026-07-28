import Foundation

public enum IntelligenceCacheKeyProviderError: Error, Equatable, Sendable {
    case missing
    case malformed
    case migrationConflict
    case unsafeStorage
    case storage(Int32)
    case cryptographyUnavailable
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

public struct LocalDatabaseIntelligenceCacheKeyProvider: IntelligenceCacheKeyProvider {
    private let provider: LocalDatabaseKeyMaterialProvider

    public init(
        databaseURL: URL,
        legacyFileURL: URL? = nil,
        createIfMissing: Bool = true
    ) {
        provider = LocalDatabaseKeyMaterialProvider(
            databaseURL: databaseURL,
            name: "intelligence-cache",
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
            name: "intelligence-cache",
            legacyFileURL: legacyFileURL,
            createIfMissing: createIfMissing,
            randomBytes: randomBytes
        )
    }

    public func key() throws -> Data {
        do { return try provider.key() }
        catch let error as LocalDatabaseKeyMaterialError {
            switch error {
            case .missing: throw IntelligenceCacheKeyProviderError.missing
            case .malformed: throw IntelligenceCacheKeyProviderError.malformed
            case .migrationConflict:
                throw IntelligenceCacheKeyProviderError.migrationConflict
            case .unsafeStorage:
                throw IntelligenceCacheKeyProviderError.unsafeStorage
            case .storage(let code):
                throw IntelligenceCacheKeyProviderError.storage(code)
            case .cryptographyUnavailable:
                throw IntelligenceCacheKeyProviderError.cryptographyUnavailable
            }
        }
    }
}
