import Foundation
import SQLite3
import Testing
@testable import Prism

private let sqliteConstraintPrimaryKey: Int32 = SQLITE_CONSTRAINT | (6 << 8)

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

    @Test("Legacy schema version one fails closed without migration")
    func legacySchemaVersionFailsClosed() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Secret")
        _ = try await fixture.open(initialSnapshot: initial)
        try mutateDatabase(fixture.databaseURL, sql: "UPDATE ledger_metadata SET schema_version = 1 WHERE id = 1")

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.unsupportedSchema(1)) {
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

    @Test("updated_at is stored as an integer millisecond and randomized dates survive save and reopen")
    func randomizedMillisecondDatesPersist() async throws {
        let fixture = try Fixture()
        var generator = SeededGenerator(state: 0xC0FFEE)
        var current = try fixture.snapshot(revision: 0, name: "Seed", updatedAt: Date())
        var repository: EncryptedSQLiteLedgerRepository? = try await fixture.open(initialSnapshot: current)

        for revision in 1...1_000 {
            let seconds = 1_600_000_000 + Double(generator.next() % 400_000_000)
            let fraction = Double(generator.next() % 1_000_000) / 1_000_000
            current = try fixture.snapshot(
                revision: revision,
                name: "Asset \(revision)",
                updatedAt: Date(timeIntervalSince1970: seconds + fraction)
            )
            try await repository?.save(current, expectedRevision: revision - 1)
            repository = nil
            repository = try await fixture.open(initialSnapshot: current)
            #expect(try await repository?.load() == current)
        }

        #expect(try scalarText(fixture.databaseURL, sql: "SELECT typeof(updated_at) FROM ledger_state WHERE id = 1") == "integer")
    }

    @Test("Concurrent first opens serialize schema creation and load the same state")
    func concurrentFirstOpenSameSnapshot() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Winner")

        async let first = fixture.open(initialSnapshot: initial)
        async let second = fixture.open(initialSnapshot: initial)
        let repositories = try await (first, second)

        #expect(try await repositories.0.load() == initial)
        #expect(try await repositories.1.load() == initial)
    }

    @Test("Concurrent first opens with different initial states both observe the transaction winner")
    func concurrentFirstOpenDifferentSnapshots() async throws {
        for iteration in 0..<50 {
            let fixture = try Fixture()
            let alpha = try fixture.snapshot(revision: 0, name: "Alpha-\(iteration)")
            let beta = try fixture.snapshot(revision: 0, name: "Beta-\(iteration)")

            async let first = fixture.open(initialSnapshot: alpha)
            async let second = fixture.open(initialSnapshot: beta)
            let repositories = try await (first, second)
            let firstLoaded = try await repositories.0.load()
            let secondLoaded = try await repositories.1.load()

            #expect(firstLoaded == secondLoaded)
            #expect(firstLoaded == alpha || firstLoaded == beta)
            let lockURL = URL(fileURLWithPath: fixture.databaseURL.path + ".lock")
            #expect(try permissions(lockURL) == 0o600)
            let lockBytes = try Data(contentsOf: lockURL)
            #expect(lockBytes.isEmpty)
            #expect(!lockBytes.contains(Data("Alpha-\(iteration)".utf8)))
            #expect(!lockBytes.contains(Data("Beta-\(iteration)".utf8)))
        }
    }

    @Test("A metadata-only database is corrupt and is not repaired")
    func metadataOnlyDatabaseFailsClosed() async throws {
        let fixture = try Fixture()
        try mutateDatabase(
            fixture.databaseURL,
            sql: "CREATE TABLE ledger_metadata (id INTEGER PRIMARY KEY, schema_version INTEGER NOT NULL); INSERT INTO ledger_metadata VALUES (1, 2)"
        )

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.corruptState) {
            _ = try await fixture.open(initialSnapshot: fixture.snapshot(revision: 0, name: "Ignored"))
        }
        #expect(try !tableExists(fixture.databaseURL, name: "ledger_state"))
    }

    @Test("An unknown metadata version is rejected before creating other schema")
    func unknownSchemaDoesNotMutateDatabase() async throws {
        let fixture = try Fixture()
        try mutateDatabase(
            fixture.databaseURL,
            sql: "CREATE TABLE ledger_metadata (id INTEGER PRIMARY KEY, schema_version INTEGER NOT NULL); INSERT INTO ledger_metadata VALUES (1, 99)"
        )

        let before = try databaseReadOnlySnapshot(fixture.databaseURL)
        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.unsupportedSchema(99)) {
            _ = try await fixture.open(initialSnapshot: fixture.snapshot(revision: 0, name: "Ignored"))
        }
        let after = try databaseReadOnlySnapshot(fixture.databaseURL)
        #expect(after == before)
        #expect(!FileManager.default.fileExists(atPath: fixture.databaseURL.path + "-wal"))
        #expect(!FileManager.default.fileExists(atPath: fixture.databaseURL.path + "-shm"))
        #expect(!FileManager.default.fileExists(atPath: fixture.databaseURL.path + ".lock"))
        #expect(try !tableExists(fixture.databaseURL, name: "ledger_state"))
    }

    @Test("Legacy schema preflight does not change journal mode or database content")
    func legacySchemaPreflightIsReadOnly() async throws {
        let fixture = try Fixture()
        try mutateDatabase(
            fixture.databaseURL,
            sql: "CREATE TABLE ledger_metadata (id INTEGER PRIMARY KEY, schema_version INTEGER NOT NULL); INSERT INTO ledger_metadata VALUES (1, 1)"
        )
        let before = try databaseReadOnlySnapshot(fixture.databaseURL)

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.unsupportedSchema(1)) {
            _ = try await fixture.open(initialSnapshot: fixture.snapshot(revision: 0, name: "Ignored"))
        }

        #expect(try databaseReadOnlySnapshot(fixture.databaseURL) == before)
        #expect(!FileManager.default.fileExists(atPath: fixture.databaseURL.path + "-wal"))
        #expect(!FileManager.default.fileExists(atPath: fixture.databaseURL.path + "-shm"))
        #expect(!FileManager.default.fileExists(atPath: fixture.databaseURL.path + ".lock"))
    }

    @Test("Commit and rollback failure invalidates the connection")
    func failedTransactionRecoveryInvalidatesConnection() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Initial")
        let faults = TestConnectionFaultInjector()
        let repository = try await EncryptedSQLiteLedgerRepository.openForTesting(
            databaseURL: fixture.databaseURL,
            keyProvider: FixedLedgerKeyProvider(key: fixture.key),
            initialSnapshot: initial,
            connectionFaultInjector: faults
        )
        faults.arm(commitCode: SQLITE_IOERR, rollbackCode: SQLITE_FULL)
        let next = try fixture.snapshot(revision: 1, name: "Next")

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.transactionRecoveryFailed(original: .database(code: SQLITE_IOERR), rollbackCode: SQLITE_FULL)) {
            try await repository.save(next, expectedRevision: 0)
        }
        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.connectionUnavailable) {
            _ = try await repository.load()
        }
    }

    @Test("Seal failures are reported as encryption failures")
    func sealFailureMapping() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Initial")

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.encryptionFailed) {
            _ = try await EncryptedSQLiteLedgerRepository.openForTesting(
                databaseURL: fixture.databaseURL,
                keyProvider: FixedLedgerKeyProvider(key: fixture.key),
                initialSnapshot: initial,
                encryptionFaultInjector: AlwaysFailEncryptionInjector()
            )
        }
    }

    @Test("Ledger files use owner-only permissions and no sidecar contains plaintext")
    func filePermissionsAndSidecarPlaintext() async throws {
        let fixture = try Fixture()
        let sensitiveName = "Sidecar Secret Holding"
        let initial = try fixture.snapshot(revision: 0, name: sensitiveName)
        let repository = try await fixture.open(initialSnapshot: initial)
        let next = try fixture.snapshot(revision: 1, name: sensitiveName)
        try await repository.save(next, expectedRevision: 0)

        #expect(try permissions(fixture.directory) == 0o700)
        for url in [
            fixture.databaseURL,
            URL(fileURLWithPath: fixture.databaseURL.path + "-wal"),
            URL(fileURLWithPath: fixture.databaseURL.path + "-shm")
        ] where FileManager.default.fileExists(atPath: url.path) {
            #expect(try permissions(url) == 0o600)
            #expect(!(try Data(contentsOf: url).contains(Data(sensitiveName.utf8))))
        }
    }

    @Test("A WAL permission failure rolls back save and keeps the repository reusable")
    @MainActor
    func savePermissionFailureRollsBack() async throws {
        let fixture = try Fixture()
        let permissions = TestLedgerPermissionSetter()
        let initial = try fixture.snapshot(revision: 0, name: "Initial")
        let repository = try await EncryptedSQLiteLedgerRepository.openForTesting(
            databaseURL: fixture.databaseURL,
            keyProvider: FixedLedgerKeyProvider(key: fixture.key),
            initialSnapshot: initial,
            permissionSetter: permissions
        )
        let store = AppStore(repository: repository)
        await store.load()
        permissions.failNext(target: .wal)
        let asset = try Asset(
            id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2)),
            name: "Not committed",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )

        await store.addAsset(asset)

        #expect(store.snapshot == initial)
        #expect(store.lastError == .repository(.saveFailed))
        #expect(try await repository.load() == initial)

        await store.addAsset(asset)

        #expect(store.snapshot?.revision == 1)
        #expect(store.lastError == nil)
        #expect(try await repository.load().revision == 1)
    }

    @Test("An initial WAL permission failure rolls back schema and state")
    func initializationPermissionFailureRollsBack() async throws {
        let fixture = try Fixture()
        let permissions = TestLedgerPermissionSetter()
        permissions.failNext(target: .wal)

        await #expect(throws: TestPermissionFailure.denied) {
            _ = try await EncryptedSQLiteLedgerRepository.openForTesting(
                databaseURL: fixture.databaseURL,
                keyProvider: FixedLedgerKeyProvider(key: fixture.key),
                initialSnapshot: fixture.snapshot(revision: 0, name: "Initial"),
                permissionSetter: permissions
            )
        }
        #expect(try !tableExists(fixture.databaseURL, name: "ledger_state"))
        #expect(try !tableExists(fixture.databaseURL, name: "ledger_metadata"))
    }

    @Test("SQLite step errors preserve the enabled extended result code")
    func sqliteStepUsesExtendedErrorCode() async throws {
        let fixture = try Fixture()
        let repository = try await fixture.open(
            initialSnapshot: fixture.snapshot(revision: 0, name: "Initial")
        )

        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.database(
            operation: "test duplicate metadata",
            code: sqliteConstraintPrimaryKey
        )) {
            try await repository.triggerDuplicateMetadataForTesting()
        }
    }

    @Test("State-too-large survives rollback failure and invalidates the connection")
    func stateTooLargeRecoverySemantics() async throws {
        let fixture = try Fixture()
        let faults = TestConnectionFaultInjector()
        let repository = try await EncryptedSQLiteLedgerRepository.openForTesting(
            databaseURL: fixture.databaseURL,
            keyProvider: FixedLedgerKeyProvider(key: fixture.key),
            initialSnapshot: fixture.snapshot(revision: 0, name: "Initial"),
            maximumCiphertextBytes: 2_048,
            connectionFaultInjector: faults
        )
        faults.arm(rollbackCode: SQLITE_IOERR)
        let oversized = try fixture.snapshot(revision: 1, name: String(repeating: "x", count: 4_096))

        let expected = EncryptedSQLiteLedgerRepositoryError.transactionRecoveryFailed(
            original: .stateTooLarge,
            rollbackCode: SQLITE_IOERR
        )
        await #expect(throws: expected) {
            try await repository.save(oversized, expectedRevision: 0)
        }
        #expect(AppBootstrap.classify(expected) == .dataTooLarge)
        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.connectionUnavailable) {
            _ = try await repository.load()
        }
    }

    @Test("Encryption failure survives rollback failure and invalidates the connection")
    func encryptionRecoverySemantics() async throws {
        let fixture = try Fixture()
        let faults = TestConnectionFaultInjector()
        let encryption = TestEncryptionFaultInjector()
        let repository = try await EncryptedSQLiteLedgerRepository.openForTesting(
            databaseURL: fixture.databaseURL,
            keyProvider: FixedLedgerKeyProvider(key: fixture.key),
            initialSnapshot: fixture.snapshot(revision: 0, name: "Initial"),
            connectionFaultInjector: faults,
            encryptionFaultInjector: encryption
        )
        encryption.arm()
        faults.arm(rollbackCode: SQLITE_IOERR)
        let next = try fixture.snapshot(revision: 1, name: "Next")

        let expected = EncryptedSQLiteLedgerRepositoryError.transactionRecoveryFailed(
            original: .encryptionFailed,
            rollbackCode: SQLITE_IOERR
        )
        await #expect(throws: expected) {
            try await repository.save(next, expectedRevision: 0)
        }
        #expect(AppBootstrap.classify(expected) == .encryptionUnavailable)
        await #expect(throws: EncryptedSQLiteLedgerRepositoryError.connectionUnavailable) {
            _ = try await repository.load()
        }
    }

    @Test("Existing schema configures WAL full synchronization and foreign keys after validation")
    func existingSchemaStorageConfiguration() async throws {
        let fixture = try Fixture()
        let initial = try fixture.snapshot(revision: 0, name: "Initial")
        _ = try await fixture.open(initialSnapshot: initial)
        let reopened = try await fixture.open(initialSnapshot: initial)

        let configuration = try await reopened.storageConfigurationForTesting()

        #expect(configuration.journalMode == "wal")
        #expect(configuration.synchronous == 2)
        #expect(configuration.foreignKeys == 1)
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

    func snapshot(revision: Int, name: String, updatedAt: Date? = nil) throws -> LedgerSnapshot {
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
            updatedAt: updatedAt ?? Date(timeIntervalSince1970: 1_700_000_000 + Double(revision))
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

private struct SeededGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1
        return state
    }
}

private final class TestConnectionFaultInjector: ConnectionFaultInjecting, @unchecked Sendable {
    private let lock = NSLock()
    private var commitCode: Int32?
    private var rollbackCode: Int32?

    func arm(commitCode: Int32? = nil, rollbackCode: Int32) {
        lock.withLock {
            self.commitCode = commitCode
            self.rollbackCode = rollbackCode
        }
    }

    func failureCode(for operation: SQLiteConnectionOperation) -> Int32? {
        lock.withLock {
            switch operation {
            case .commit:
                defer { commitCode = nil }
                return commitCode
            case .rollback:
                defer { rollbackCode = nil }
                return rollbackCode
            default:
                return nil
            }
        }
    }
}

private final class TestEncryptionFaultInjector: LedgerEncryptionFaultInjecting, @unchecked Sendable {
    private let lock = NSLock()
    private var isArmed = false

    func arm() { lock.withLock { isArmed = true } }

    func beforeSeal() throws {
        try lock.withLock {
            if isArmed {
                isArmed = false
                throw TestPermissionFailure.denied
            }
        }
    }
}

private struct AlwaysFailEncryptionInjector: LedgerEncryptionFaultInjecting {
    func beforeSeal() throws { throw Failure.expected }
    private enum Failure: Error { case expected }
}

private enum TestPermissionFailure: Error, Equatable, Sendable {
    case denied
}

private final class TestLedgerPermissionSetter: LedgerFilePermissionSetting, @unchecked Sendable {
    private let lock = NSLock()
    private var failingTarget: LedgerFilePermissionTarget?

    func failNext(target: LedgerFilePermissionTarget) {
        lock.withLock { failingTarget = target }
    }

    func setOwnerOnlyPermissions(at path: String, target: LedgerFilePermissionTarget) throws {
        try lock.withLock {
            if failingTarget == target {
                failingTarget = nil
                throw TestPermissionFailure.denied
            }
            try FileManager.default.setAttributes(
                [.posixPermissions: target == .directory ? 0o700 : 0o600],
                ofItemAtPath: path
            )
        }
    }
}

private func mutateDatabase(_ url: URL, sql: String) throws {
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    var database: OpaquePointer?
    guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
          let database else {
        throw EncryptedSQLiteLedgerRepositoryError.corruptState
    }
    defer { sqlite3_close_v2(database) }
    guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
        throw EncryptedSQLiteLedgerRepositoryError.corruptState
    }
}

private func tableExists(_ url: URL, name: String) throws -> Bool {
    try scalarText(
        url,
        sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name = '\(name)'"
    ) == name
}

private func scalarText(_ url: URL, sql: String) throws -> String? {
    var database: OpaquePointer?
    guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
          let database else { throw EncryptedSQLiteLedgerRepositoryError.corruptState }
    defer { sqlite3_close_v2(database) }
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
          let statement else { throw EncryptedSQLiteLedgerRepositoryError.corruptState }
    defer { sqlite3_finalize(statement) }
    guard sqlite3_step(statement) == SQLITE_ROW,
          let text = sqlite3_column_text(statement, 0) else { return nil }
    return String(cString: text)
}

private func permissions(_ url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

private struct DatabaseReadOnlySnapshot: Equatable {
    let bytes: Data
    let journalMode: String?
    let metadataVersion: String?
}

private func databaseReadOnlySnapshot(_ url: URL) throws -> DatabaseReadOnlySnapshot {
    DatabaseReadOnlySnapshot(
        bytes: try Data(contentsOf: url),
        journalMode: try scalarText(url, sql: "PRAGMA journal_mode"),
        metadataVersion: try scalarText(url, sql: "SELECT CAST(schema_version AS TEXT) FROM ledger_metadata WHERE id = 1")
    )
}
