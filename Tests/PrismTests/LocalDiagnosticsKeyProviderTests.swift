import Foundation
import Testing
@testable import Prism

@Suite("Local diagnostics SQLite key")
struct LocalDiagnosticsKeyProviderTests {
    private let generated = Data(repeating: 0x4d, count: 32)

    @Test("Diagnostics key persists and deletion is exact and idempotent")
    func persistenceAndDeletion() throws {
        let root = sqliteVaultTestRoot("diagnostics-key-crud")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let diagnostics = LocalDatabaseDiagnosticsKeyManager(
            databaseURL: databaseURL,
            randomBytes: { generated }
        )
        let ledgerKey = Data(repeating: 0x5e, count: 32)
        let ledger = LocalDatabaseLedgerKeyProvider(
            databaseURL: databaseURL,
            randomBytes: { ledgerKey }
        )

        #expect(try diagnostics.key() == generated)
        #expect(try ledger.key() == ledgerKey)
        #expect(
            try LocalDatabaseDiagnosticsKeyManager(
                databaseURL: databaseURL,
                createIfMissing: false
            ).key() == generated
        )

        try diagnostics.deleteKey()
        try diagnostics.deleteKey()
        #expect(try ledger.key() == ledgerKey)
        #expect(throws: LocalDiagnosticsKeyProviderError.missing) {
            try LocalDatabaseDiagnosticsKeyManager(
                databaseURL: databaseURL,
                createIfMissing: false
            ).key()
        }
    }

    @Test("Deleting diagnostics key allows explicit rotation")
    func rotation() throws {
        let root = sqliteVaultTestRoot("diagnostics-key-rotation")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let first = Data(repeating: 0x61, count: 32)
        let second = Data(repeating: 0x62, count: 32)
        let initial = LocalDatabaseDiagnosticsKeyManager(
            databaseURL: databaseURL,
            randomBytes: { first }
        )
        #expect(try initial.key() == first)
        try initial.deleteKey()

        let replacement = LocalDatabaseDiagnosticsKeyManager(
            databaseURL: databaseURL,
            randomBytes: { second }
        )
        #expect(try replacement.key() == second)
    }

    @Test("Missing and malformed values map to diagnostics-specific failures")
    func typedErrors() {
        let root = sqliteVaultTestRoot("diagnostics-key-errors")
        defer { try? FileManager.default.removeItem(at: root) }

        let missing = LocalDatabaseDiagnosticsKeyManager(
            databaseURL: root.appending(path: "missing.sqlite3"),
            createIfMissing: false
        )
        #expect(throws: LocalDiagnosticsKeyProviderError.missing) {
            try missing.key()
        }

        let malformed = LocalDatabaseDiagnosticsKeyManager(
            databaseURL: root.appending(path: "malformed.sqlite3"),
            randomBytes: { Data(repeating: 0x01, count: 31) }
        )
        #expect(throws: LocalDiagnosticsKeyProviderError.malformed) {
            try malformed.key()
        }
    }

    @Test("Legacy diagnostics key migrates and delete removes both locations")
    func legacyMigrationAndDeletion() throws {
        let root = sqliteVaultTestRoot("diagnostics-key-migration")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let legacyURL = root.appending(path: "DevelopmentKeys/diagnostics.key")
        try writeLegacyVaultKey(generated, to: legacyURL)
        let manager = LocalDatabaseDiagnosticsKeyManager(
            databaseURL: databaseURL,
            legacyFileURL: legacyURL,
            createIfMissing: false
        )

        #expect(try manager.key() == generated)
        #expect(!FileManager.default.fileExists(atPath: legacyURL.path))

        try writeLegacyVaultKey(generated, to: legacyURL)
        try manager.deleteKey()
        #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
        #expect(throws: LocalDiagnosticsKeyProviderError.missing) {
            try LocalDatabaseDiagnosticsKeyManager(
                databaseURL: databaseURL,
                createIfMissing: false
            ).key()
        }
    }

    @Test("A legacy cleanup failure cannot delete or later revive the database key")
    func failedLegacyCleanupPreservesDatabaseKey() throws {
        let root = sqliteVaultTestRoot("diagnostics-key-delete-failure")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let legacyURL = root.appending(path: "DevelopmentKeys/diagnostics.key")
        let initial = LocalDatabaseDiagnosticsKeyManager(
            databaseURL: databaseURL,
            randomBytes: { generated }
        )
        #expect(try initial.key() == generated)
        try FileManager.default.createDirectory(
            at: legacyURL,
            withIntermediateDirectories: true
        )

        let deleting = LocalDatabaseDiagnosticsKeyManager(
            databaseURL: databaseURL,
            legacyFileURL: legacyURL,
            createIfMissing: false
        )
        #expect(throws: LocalDiagnosticsKeyProviderError.unsafeStorage) {
            try deleting.deleteKey()
        }
        #expect(
            try LocalDatabaseDiagnosticsKeyManager(
                databaseURL: databaseURL,
                createIfMissing: false
            ).key() == generated
        )
    }
}
