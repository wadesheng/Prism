import Foundation
import SQLite3
import Testing
@testable import Prism

@Suite("Local SQLite vault")
struct LocalDatabaseValueStoreTests {
    @Test("Values round-trip while names and namespaces remain isolated")
    func valueCRUDAndIsolation() throws {
        let root = sqliteVaultTestRoot("value-crud")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalDatabaseValueStore(
            databaseURL: root.appending(path: "prism.sqlite3")
        )
        let first = Data("first-value".utf8)
        let replacement = Data("replacement-value".utf8)
        let isolated = Data("isolated-value".utf8)

        #expect(try store.value(namespace: "credentials", name: "provider") == nil)
        #expect(try store.insertIfAbsent(
            first,
            namespace: "credentials",
            name: "provider"
        ))
        #expect(!(try store.insertIfAbsent(
            replacement,
            namespace: "credentials",
            name: "provider"
        )))
        #expect(
            try store.value(namespace: "credentials", name: "provider") == first
        )

        try store.upsert(
            replacement,
            namespace: "credentials",
            name: "provider"
        )
        try store.upsert(
            isolated,
            namespace: "storage-keys",
            name: "provider"
        )
        #expect(
            try store.value(namespace: "credentials", name: "provider")
                == replacement
        )
        #expect(
            try store.value(namespace: "storage-keys", name: "provider")
                == isolated
        )

        try store.delete(namespace: "credentials", name: "provider")
        #expect(try store.value(namespace: "credentials", name: "provider") == nil)
        #expect(
            try store.value(namespace: "storage-keys", name: "provider")
                == isolated
        )
    }

    @Test("Stored values are sealed in the database and its sidecars")
    func sealedValueHasNoSearchablePlaintext() throws {
        let root = sqliteVaultTestRoot("sealed-value")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let store = LocalDatabaseValueStore(databaseURL: databaseURL)
        let secret = Data(
            "prism-plaintext-marker-7a488c26-9bd5-4ca5-b622-853cb7971269".utf8
        )

        try store.upsert(
            secret,
            namespace: "provider-api-keys",
            name: "twelve-data"
        )
        #expect(
            try store.value(namespace: "provider-api-keys", name: "twelve-data")
                == secret
        )

        for artifact in sqliteVaultArtifacts(databaseURL: databaseURL) {
            let bytes = try Data(contentsOf: artifact)
            #expect(
                bytes.range(of: secret) == nil,
                "Secret appeared in \(artifact.lastPathComponent)"
            )
        }
    }

    @Test("Deleting a value scrubs its sealed bytes from SQLite and truncates WAL")
    func deletionScrubsStoredCiphertext() throws {
        let root = sqliteVaultTestRoot("secure-deletion")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let store = LocalDatabaseValueStore(databaseURL: databaseURL)

        try store.upsert(
            Data("credential-to-remove".utf8),
            namespace: "provider-api-keys",
            name: "twelve-data"
        )
        let sealedValue = try sqliteVaultFirstSealedValue(at: databaseURL)
        #expect(!sealedValue.isEmpty)

        try store.delete(namespace: "provider-api-keys", name: "twelve-data")

        for artifact in sqliteVaultArtifacts(databaseURL: databaseURL) {
            let bytes = try Data(contentsOf: artifact)
            #expect(
                bytes.range(of: sealedValue) == nil,
                "Deleted ciphertext remained in \(artifact.lastPathComponent)"
            )
        }
    }

    @Test("Missing vault root fails closed when encrypted values remain")
    func missingRootWithStoredValuesFailsClosed() throws {
        let root = sqliteVaultTestRoot("missing-root")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let store = LocalDatabaseValueStore(databaseURL: databaseURL)

        try store.upsert(
            Data("value-that-needs-the-original-root".utf8),
            namespace: "credentials",
            name: "provider"
        )
        try sqliteVaultExecute(
            "DELETE FROM \(LocalDatabaseValueStore.metadataTableName)",
            at: databaseURL
        )

        #expect(throws: LocalDatabaseValueStoreError.corruptValue) {
            try store.value(namespace: "credentials", name: "provider")
        }
    }

    @Test("Vault storage is owner-only")
    func ownerOnlyPermissions() throws {
        let root = sqliteVaultTestRoot("permissions")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let store = LocalDatabaseValueStore(databaseURL: databaseURL)

        try store.upsert(
            Data("secret".utf8),
            namespace: "credentials",
            name: "provider"
        )

        #expect(posixPermissions(root) == 0o700)
        for artifact in sqliteVaultArtifacts(databaseURL: databaseURL) {
            #expect(
                posixPermissions(artifact) == 0o600,
                "\(artifact.lastPathComponent) was not owner-only"
            )
        }
    }

    @Test("Empty values, oversized values, and unsafe identifiers are rejected")
    func validation() {
        let root = sqliteVaultTestRoot("validation")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalDatabaseValueStore(
            databaseURL: root.appending(path: "prism.sqlite3")
        )

        #expect(throws: LocalDatabaseValueStoreError.invalidIdentifier) {
            try store.upsert(Data("value".utf8), namespace: "", name: "name")
        }
        #expect(throws: LocalDatabaseValueStoreError.invalidIdentifier) {
            try store.upsert(
                Data("value".utf8),
                namespace: "valid",
                name: "contains space"
            )
        }
        #expect(throws: LocalDatabaseValueStoreError.valueTooLarge) {
            try store.upsert(Data(), namespace: "valid", name: "name")
        }
        #expect(throws: LocalDatabaseValueStoreError.valueTooLarge) {
            try store.upsert(
                Data(repeating: 0x41, count: LocalDatabaseValueStore.maximumValueBytes + 1),
                namespace: "valid",
                name: "name"
            )
        }
    }

    @Test("Ledger key is generated once and persists in the vault")
    func ledgerKeyPersists() throws {
        let root = sqliteVaultTestRoot("ledger-key")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let expected = Data(repeating: 0x31, count: 32)

        let first = LocalDatabaseLedgerKeyProvider(
            databaseURL: databaseURL,
            randomBytes: { expected }
        )
        #expect(try first.key() == expected)

        let reopened = LocalDatabaseLedgerKeyProvider(
            databaseURL: databaseURL,
            createIfMissing: false,
            randomBytes: { Data(repeating: 0x99, count: 32) }
        )
        #expect(try reopened.key() == expected)
    }

    @Test("Ledger key honors missing and malformed creation failures")
    func ledgerKeyCreationFailures() {
        let root = sqliteVaultTestRoot("ledger-key-errors")
        defer { try? FileManager.default.removeItem(at: root) }

        let missing = LocalDatabaseLedgerKeyProvider(
            databaseURL: root.appending(path: "missing.sqlite3"),
            createIfMissing: false
        )
        #expect(throws: LedgerKeyProviderError.missing) { try missing.key() }

        let malformed = LocalDatabaseLedgerKeyProvider(
            databaseURL: root.appending(path: "malformed.sqlite3"),
            randomBytes: { Data(repeating: 0x01, count: 31) }
        )
        #expect(throws: LedgerKeyProviderError.malformed) { try malformed.key() }
    }

    @Test("Owner-only legacy ledger key migrates into SQLite and is removed")
    func migratesLegacyLedgerKey() throws {
        let root = sqliteVaultTestRoot("ledger-key-migration")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let legacyURL = root.appending(path: "DevelopmentKeys/ledger.key")
        let expected = Data(repeating: 0x42, count: 32)
        try writeLegacyVaultKey(expected, to: legacyURL)

        let provider = LocalDatabaseLedgerKeyProvider(
            databaseURL: databaseURL,
            legacyFileURL: legacyURL,
            createIfMissing: false
        )

        #expect(try provider.key() == expected)
        #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
        #expect(
            try LocalDatabaseLedgerKeyProvider(
                databaseURL: databaseURL,
                createIfMissing: false
            ).key() == expected
        )
    }

    @Test("Conflicting legacy ledger key is reported and retained")
    func conflictingLegacyLedgerKey() throws {
        let root = sqliteVaultTestRoot("ledger-key-conflict")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let legacyURL = root.appending(path: "DevelopmentKeys/ledger.key")
        let stored = Data(repeating: 0x51, count: 32)
        let legacy = Data(repeating: 0x52, count: 32)

        #expect(
            try LocalDatabaseLedgerKeyProvider(
                databaseURL: databaseURL,
                randomBytes: { stored }
            ).key() == stored
        )
        try writeLegacyVaultKey(legacy, to: legacyURL)

        let provider = LocalDatabaseLedgerKeyProvider(
            databaseURL: databaseURL,
            legacyFileURL: legacyURL,
            createIfMissing: false
        )
        #expect(throws: LedgerKeyProviderError.migrationConflict) {
            try provider.key()
        }
        #expect(try Data(contentsOf: legacyURL) == legacy)
    }
}

func sqliteVaultTestRoot(_ prefix: String) -> URL {
    FileManager.default.temporaryDirectory
        .appending(
            path: "\(prefix)-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
}

func sqliteVaultArtifacts(databaseURL: URL) -> [URL] {
    [
        databaseURL,
        URL(fileURLWithPath: databaseURL.path + "-wal"),
        URL(fileURLWithPath: databaseURL.path + "-shm"),
    ].filter { FileManager.default.fileExists(atPath: $0.path) }
}

func writeLegacyVaultKey(_ key: Data, to url: URL) throws {
    let directory = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
    )
    try FileManager.default.setAttributes(
        [.posixPermissions: 0o700],
        ofItemAtPath: directory.path
    )
    try key.write(to: url, options: .atomic)
    try FileManager.default.setAttributes(
        [.posixPermissions: 0o600],
        ofItemAtPath: url.path
    )
}

private func sqliteVaultExecute(_ sql: String, at databaseURL: URL) throws {
    var connection: OpaquePointer?
    let openResult = sqlite3_open_v2(
        databaseURL.path,
        &connection,
        SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
        nil
    )
    guard openResult == SQLITE_OK, let connection else {
        if let connection { sqlite3_close_v2(connection) }
        throw NSError(domain: "LocalDatabaseValueStoreTests", code: Int(openResult))
    }
    defer { sqlite3_close_v2(connection) }
    let result = sqlite3_exec(connection, sql, nil, nil, nil)
    guard result == SQLITE_OK else {
        throw NSError(
            domain: "LocalDatabaseValueStoreTests",
            code: Int(sqlite3_extended_errcode(connection))
        )
    }
}

private func sqliteVaultFirstSealedValue(at databaseURL: URL) throws -> Data {
    var connection: OpaquePointer?
    let openResult = sqlite3_open_v2(
        databaseURL.path,
        &connection,
        SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX,
        nil
    )
    guard openResult == SQLITE_OK, let connection else {
        if let connection { sqlite3_close_v2(connection) }
        throw NSError(domain: "LocalDatabaseValueStoreTests", code: Int(openResult))
    }
    defer { sqlite3_close_v2(connection) }

    var statement: OpaquePointer?
    let prepareResult = sqlite3_prepare_v2(
        connection,
        """
        SELECT sealed_value
        FROM \(LocalDatabaseValueStore.tableName)
        LIMIT 1
        """,
        -1,
        &statement,
        nil
    )
    guard prepareResult == SQLITE_OK, let statement else {
        if let statement { sqlite3_finalize(statement) }
        throw NSError(
            domain: "LocalDatabaseValueStoreTests",
            code: Int(sqlite3_extended_errcode(connection))
        )
    }
    defer { sqlite3_finalize(statement) }
    guard sqlite3_step(statement) == SQLITE_ROW else {
        throw NSError(domain: "LocalDatabaseValueStoreTests", code: Int(SQLITE_NOTFOUND))
    }
    let count = Int(sqlite3_column_bytes(statement, 0))
    guard count > 0, let bytes = sqlite3_column_blob(statement, 0) else {
        throw NSError(domain: "LocalDatabaseValueStoreTests", code: Int(SQLITE_CORRUPT))
    }
    return Data(bytes: bytes, count: count)
}
