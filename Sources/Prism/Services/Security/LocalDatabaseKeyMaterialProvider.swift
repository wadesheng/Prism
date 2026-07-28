import CryptoKit
import Darwin
import Foundation

enum LocalDatabaseKeyMaterialError: Error, Equatable, Sendable {
    case missing
    case malformed
    case migrationConflict
    case unsafeStorage
    case storage(Int32)
    case cryptographyUnavailable
}

struct LocalDatabaseKeyMaterialProvider: Sendable {
    static let namespace = "storage-keys"

    private let store: LocalDatabaseValueStore
    private let name: String
    private let legacyFileURL: URL?
    private let createIfMissing: Bool
    private let randomBytes: @Sendable () -> Data

    init(
        databaseURL: URL,
        name: String,
        legacyFileURL: URL? = nil,
        createIfMissing: Bool = true,
        randomBytes: @escaping @Sendable () -> Data = {
            SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        }
    ) {
        store = LocalDatabaseValueStore(databaseURL: databaseURL)
        self.name = name
        self.legacyFileURL = legacyFileURL
        self.createIfMissing = createIfMissing
        self.randomBytes = randomBytes
    }

    func key() throws -> Data {
        do {
            if let stored = try store.value(namespace: Self.namespace, name: name) {
                let key = try validated(stored)
                try removeLegacyFileIfMatching(key)
                return key
            }

            if let legacy = try readLegacyKeyIfPresent() {
                _ = try store.insertIfAbsent(
                    legacy,
                    namespace: Self.namespace,
                    name: name
                )
                guard let stored = try store.value(
                    namespace: Self.namespace,
                    name: name
                ) else {
                    throw LocalDatabaseKeyMaterialError.missing
                }
                let migrated = try validated(stored)
                guard migrated == legacy else {
                    throw LocalDatabaseKeyMaterialError.migrationConflict
                }
                try removeLegacyFileIfMatching(migrated)
                return migrated
            }

            guard createIfMissing else {
                throw LocalDatabaseKeyMaterialError.missing
            }
            let generated = try validated(randomBytes())
            _ = try store.insertIfAbsent(
                generated,
                namespace: Self.namespace,
                name: name
            )
            guard let stored = try store.value(
                namespace: Self.namespace,
                name: name
            ) else {
                throw LocalDatabaseKeyMaterialError.missing
            }
            return try validated(stored)
        } catch let error as LocalDatabaseKeyMaterialError {
            throw error
        } catch let error as DevelopmentFileKeyProviderError {
            throw Self.map(error)
        } catch let error as LocalDatabaseValueStoreError {
            throw Self.map(error)
        }
    }

    func deleteKey() throws {
        do {
            try removeLegacyFile()
            try store.delete(namespace: Self.namespace, name: name)
        } catch let error as LocalDatabaseKeyMaterialError {
            throw error
        } catch let error as LocalDatabaseValueStoreError {
            throw Self.map(error)
        }
    }

    private func readLegacyKeyIfPresent() throws -> Data? {
        guard let legacyFileURL,
              FileManager.default.fileExists(atPath: legacyFileURL.path) else {
            return nil
        }
        return try DevelopmentFileKeyProvider(
            fileURL: legacyFileURL,
            createIfMissing: false
        ).key()
    }

    private func removeLegacyFileIfMatching(_ expected: Data) throws {
        guard let legacy = try readLegacyKeyIfPresent() else { return }
        guard legacy == expected else {
            throw LocalDatabaseKeyMaterialError.migrationConflict
        }
        try removeLegacyFile()
    }

    private func removeLegacyFile() throws {
        guard let legacyFileURL else { return }
        var status = stat()
        guard lstat(legacyFileURL.path, &status) == 0 else {
            if errno == ENOENT { return }
            throw LocalDatabaseKeyMaterialError.storage(errno)
        }
        guard status.st_mode & S_IFMT == S_IFREG,
              status.st_uid == getuid() else {
            throw LocalDatabaseKeyMaterialError.unsafeStorage
        }
        guard unlink(legacyFileURL.path) == 0 else {
            if errno == ENOENT { return }
            throw LocalDatabaseKeyMaterialError.storage(errno)
        }

        let keyDirectory = legacyFileURL.deletingLastPathComponent()
        if rmdir(keyDirectory.path) != 0,
           errno != ENOENT,
           errno != ENOTEMPTY {
            throw LocalDatabaseKeyMaterialError.storage(errno)
        }
    }

    private func validated(_ key: Data) throws -> Data {
        guard key.count == 32 else {
            throw LocalDatabaseKeyMaterialError.malformed
        }
        return key
    }

    private static func map(
        _ error: DevelopmentFileKeyProviderError
    ) -> LocalDatabaseKeyMaterialError {
        switch error {
        case .missing: .missing
        case .malformed: .malformed
        case .insecurePermissions, .unsafeFile: .unsafeStorage
        case .storage(let code): .storage(code)
        case .randomGenerationFailed: .cryptographyUnavailable
        }
    }

    private static func map(
        _ error: LocalDatabaseValueStoreError
    ) -> LocalDatabaseKeyMaterialError {
        switch error {
        case .invalidIdentifier, .valueTooLarge, .corruptValue:
            .malformed
        case .cryptographyUnavailable:
            .cryptographyUnavailable
        case .unsafeStorage:
            .unsafeStorage
        case .storage(_, let code):
            .storage(code)
        }
    }
}
