import Foundation

enum LocalDiagnosticsKeyProviderError: Error, Equatable, Sendable {
    case missing
    case malformed
    case migrationConflict
    case unsafeStorage
    case storage(Int32)
    case cryptographyUnavailable
}

protocol LocalDiagnosticsKeyManaging: Sendable {
    func key() throws -> Data
    func deleteKey() throws
}

struct FixedLocalDiagnosticsKeyManager: LocalDiagnosticsKeyManaging {
    private let value: Data

    init(key: Data) { value = key }

    func key() throws -> Data {
        guard value.count == 32 else {
            throw LocalDiagnosticsKeyProviderError.malformed
        }
        return value
    }

    func deleteKey() throws {}
}

struct LocalDatabaseDiagnosticsKeyManager: LocalDiagnosticsKeyManaging {
    private let provider: LocalDatabaseKeyMaterialProvider

    init(
        databaseURL: URL,
        legacyFileURL: URL? = nil,
        createIfMissing: Bool = true
    ) {
        provider = LocalDatabaseKeyMaterialProvider(
            databaseURL: databaseURL,
            name: "diagnostics",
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
            name: "diagnostics",
            legacyFileURL: legacyFileURL,
            createIfMissing: createIfMissing,
            randomBytes: randomBytes
        )
    }

    func key() throws -> Data {
        do {
            return try provider.key()
        } catch let error as LocalDatabaseKeyMaterialError {
            throw Self.map(error)
        }
    }

    func deleteKey() throws {
        do {
            try provider.deleteKey()
        } catch let error as LocalDatabaseKeyMaterialError {
            throw Self.map(error)
        }
    }

    private static func map(
        _ error: LocalDatabaseKeyMaterialError
    ) -> LocalDiagnosticsKeyProviderError {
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
