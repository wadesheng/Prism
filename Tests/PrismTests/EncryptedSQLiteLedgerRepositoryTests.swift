import Foundation
import SQLite3
import Testing
@testable import Prism

@Suite("EncryptedSQLiteLedgerRepositoryTests", .serialized)
struct EncryptedSQLiteLedgerRepositoryTests {
    @Test("First open installs and loads the initial encrypted snapshot")
    func firstOpenInitializesState() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Sensitive Asset Name")

        let repository = try await fixture.open(initialSnapshot: initial)

        #expect(try await repository.load() == initial)
        let bytes = try Data(contentsOf: fixture.databaseURL)
        #expect(!bytes.contains(Data("Sensitive Asset Name".utf8)))
    }

    @Test("Save persists across reopen")
    func saveAndReopen() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Initial")
        let next = try fixture.snapshot(revision: 1, name: "Private Holding")
        var repository: EncryptedSQLiteLedgerRepository? = try await fixture.open(initialSnapshot: initial)
        try await repository?.save(next, expectedRevision: 0)
        repository = nil

        let reopened = try await fixture.open(initialSnapshot: initial)

        #expect(try await reopened.load() == next)
        let bytes = try Data(contentsOf: fixture.databaseURL)
        #expect(!bytes.contains(Data("Private Holding".utf8)))
    }

    @Test("CAS rejects stale writers and revision jumps without changing state")
    func compareAndSwapValidation() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 2, name: "Current")
        let repository = try await fixture.open(initialSnapshot: initial)
        let stale = try fixture.snapshot(revision: 2, name: "Stale")
        let jump = try fixture.snapshot(revision: 4, name: "Jump")

        await #expect(throws: LedgerRepositoryError.staleRevision(current: 2, attempted: 1)) {
            try await repository.save(stale, expectedRevision: 1)
        }
        await #expect(throws: LedgerRepositoryError.invalidRevisionTransition(expected: 2, proposed: 4)) {
            try await repository.save(jump, expectedRevision: 2)
        }
        #expect(try await repository.load() == initial)
    }

    @Test("Wrong key and modified authentication tag fail closed")
    func authenticatedDecryptionFailsClosed() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Secret")
        _ = try await fixture.open(initialSnapshot: initial)

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.decryptionFailed) {
            _ = try await fixture.open(initialSnapshot: initial, key: Data(repeating: 9, count: 32))
        }

        try mutateDatabase(fixture.databaseURL, sql: "UPDATE ledger_state SET tag = zeroblob(length(tag)) WHERE id = 1")
        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.decryptionFailed) {
            _ = try await fixture.open(initialSnapshot: initial)
        }
    }

    @Test("Revision metadata mismatch fails authenticated decryption")
    func revisionMetadataMismatch() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Secret")
        _ = try await fixture.open(initialSnapshot: initial)
        try mutateDatabase(fixture.databaseURL, sql: "UPDATE ledger_state SET revision = 1 WHERE id = 1")

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.decryptionFailed) {
            _ = try await fixture.open(initialSnapshot: initial)
        }
    }

    @Test("Failed save rolls back and leaves the prior snapshot readable")
    func failedSaveRollsBack() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Original")
        let repository = try await fixture.open(initialSnapshot: initial, maximumCiphertextBytes: 2_048)
        let oversized = try fixture.snapshot(revision: 1, name: String(repeating: "x", count: 4_096))

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.stateTooLarge(maximumBytes: 2_048)) {
            try await repository.save(oversized, expectedRevision: 0)
        }
        #expect(try await repository.load() == initial)
    }

    @Test("Opening rejects an initial state above the configured ciphertext limit")
    func initialStateSizeLimit() async throws {
        let fixture = try Fixture()
        let oversized = try fixture.snapshot(revision: 0, name: String(repeating: "x", count: 4_096))

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.stateTooLarge(maximumBytes: 512)) {
            _ = try await fixture.open(initialSnapshot: oversized, maximumCiphertextBytes: 512)
        }
    }

    @Test("Unsupported schema versions fail without attempting migration")
    func unsupportedSchemaVersion() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Secret")
        _ = try await fixture.open(initialSnapshot: initial)
        try mutateDatabase(fixture.databaseURL, sql: "UPDATE ledger_metadata SET schema_version = 2 WHERE id = 1")

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.unsupportedSchema(2)) {
            _ = try await fixture.open(initialSnapshot: initial)
        }
    }

    @Test("Oversized stored ciphertext is rejected before decryption")
    func storedCiphertextSizeLimit() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Secret")
        _ = try await fixture.open(initialSnapshot: initial)
        try mutateDatabase(
            fixture.databaseURL,
            sql: "UPDATE ledger_state SET ciphertext = zeroblob(4096) WHERE id = 1"
        )

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.stateTooLarge(maximumBytes: 512)) {
            _ = try await fixture.open(
                initialSnapshot: initial,
                maximumCiphertextBytes: 512
            )
        }
    }
}

private struct Fixture {
    let directory: URL
    let databaseURL: URL
    let key = Data((0..<32).map(UInt8.init))

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appending(path: "PrismEncryptedLedgerTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        databaseURL = directory.appending(path: "ledger.sqlite3")
    }

    func snapshot(revision: Int, name: String) throws -> LedgerSnapshot {
        let asset = try Asset(
            id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)),
            name: name,
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        return try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset]),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_700_000_000)
            ),
            reportingCurrency: .cny,
            revision: revision,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(revision))
        )
    }

    func open(
        initialSnapshot: LedgerSnapshot,
        key: Data? = nil,
        maximumCiphertextBytes: Int = 64 * 1_024 * 1_024
    ) async throws -> EncryptedSQLiteLedgerRepository {
        try await EncryptedSQLiteLedgerRepository.open(
            databaseURL: databaseURL,
            keyProvider: FixedLedgerKeyProvider(key: key ?? self.key),
            initialSnapshot: initialSnapshot,
            maximumCiphertextBytes: maximumCiphertextBytes
        )
    }
}

private func mutateDatabase(_ url: URL, sql: String) throws {
    var database: OpaquePointer?
    guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
          let database else {
        throw EncryptedSQLiteLedgerRepositoryError.corruptState
    }
    defer { sqlite3_close_v2(database) }
    guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
        throw EncryptedSQLiteLedgerRepositoryError.corruptState
    }
}
