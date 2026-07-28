import Foundation
import Testing
@testable import Prism

@Suite("Advisor report SQLite key provider")
struct AdvisorReportKeyProviderTests {
    @Test("Advisor report key is generated once and persists in the vault")
    func generatedKeyPersists() throws {
        let root = temporaryRoot("advisor-report-db-key")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let expected = Data(repeating: 0x71, count: 32)
        let provider = LocalDatabaseAdvisorReportKeyProvider(
            databaseURL: databaseURL,
            randomBytes: { expected }
        )

        #expect(try provider.key() == expected)
        #expect(
            try LocalDatabaseAdvisorReportKeyProvider(
                databaseURL: databaseURL,
                createIfMissing: false
            ).key() == expected
        )
    }

    @Test("Advisor report and ledger keys are isolated in one database")
    func keyIsolation() throws {
        let root = temporaryRoot("advisor-report-key-isolation")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let reportKey = Data(repeating: 0x72, count: 32)
        let ledgerKey = Data(repeating: 0x73, count: 32)

        #expect(
            try LocalDatabaseAdvisorReportKeyProvider(
                databaseURL: databaseURL,
                randomBytes: { reportKey }
            ).key() == reportKey
        )
        #expect(
            try LocalDatabaseLedgerKeyProvider(
                databaseURL: databaseURL,
                randomBytes: { ledgerKey }
            ).key() == ledgerKey
        )
        #expect(
            try LocalDatabaseAdvisorReportKeyProvider(
                databaseURL: databaseURL,
                createIfMissing: false
            ).key() == reportKey
        )
    }

    @Test("Missing and malformed values map to advisor-specific failures")
    func typedErrors() {
        let root = temporaryRoot("advisor-report-key-errors")
        defer { try? FileManager.default.removeItem(at: root) }

        let missing = LocalDatabaseAdvisorReportKeyProvider(
            databaseURL: root.appending(path: "missing.sqlite3"),
            createIfMissing: false
        )
        #expect(throws: AdvisorReportKeyProviderError.missing) {
            try missing.key()
        }

        let malformed = LocalDatabaseAdvisorReportKeyProvider(
            databaseURL: root.appending(path: "malformed.sqlite3"),
            randomBytes: { Data(repeating: 0x01, count: 31) }
        )
        #expect(throws: AdvisorReportKeyProviderError.malformed) {
            try malformed.key()
        }
    }

    @Test("Legacy advisor report key migrates into the main database")
    func legacyMigration() throws {
        let root = temporaryRoot("advisor-report-key-migration")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let legacyURL = root.appending(
            path: "DevelopmentKeys/advisor-report.key"
        )
        let expected = Data(repeating: 0x74, count: 32)
        try writeLegacyVaultKey(expected, to: legacyURL)

        let provider = LocalDatabaseAdvisorReportKeyProvider(
            databaseURL: databaseURL,
            legacyFileURL: legacyURL,
            createIfMissing: false
        )

        #expect(try provider.key() == expected)
        #expect(!FileManager.default.fileExists(atPath: legacyURL.path))
        #expect(posixPermissions(databaseURL) == 0o600)
        #expect(posixPermissions(root) == 0o700)
    }
}

func temporaryRoot(_ prefix: String) -> URL {
    FileManager.default.temporaryDirectory
        .appending(path: "\(prefix)-\(UUID().uuidString)", directoryHint: .isDirectory)
}

func posixPermissions(_ url: URL) -> Int {
    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes?[.posixPermissions] as? NSNumber)?.intValue ?? -1
}
