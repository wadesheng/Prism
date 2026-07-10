import CryptoKit
import Foundation
import SQLite3

public enum EncryptedSQLiteLedgerRepositoryError: Error, Equatable, Sendable {
    case database(operation: String, code: Int32)
    case unsupportedSchema(Int)
    case decryptionFailed
    case corruptState
    case stateTooLarge(maximumBytes: Int)
}

public actor EncryptedSQLiteLedgerRepository: LedgerRepository {
    private static let schemaVersion = 1
    private static let associatedDataMagic = Data("PrismEncryptedLedger".utf8)
    public static let defaultMaximumCiphertextBytes = 64 * 1_024 * 1_024

    private let connection: SQLiteConnection
    private let encryptionKey: SymmetricKey
    private let maximumCiphertextBytes: Int

    private init(connection: SQLiteConnection, key: Data, maximumCiphertextBytes: Int) {
        self.connection = connection
        encryptionKey = SymmetricKey(data: key)
        self.maximumCiphertextBytes = maximumCiphertextBytes
    }

    public static func open(
        databaseURL: URL,
        keyProvider: any LedgerKeyProvider,
        initialSnapshot: LedgerSnapshot,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes
    ) async throws -> EncryptedSQLiteLedgerRepository {
        guard maximumCiphertextBytes > 0 else {
            throw EncryptedSQLiteLedgerRepositoryError.stateTooLarge(
                maximumBytes: maximumCiphertextBytes
            )
        }
        let key = try keyProvider.key()
        guard key.count == 32 else { throw LedgerKeyProviderError.malformed }
        let parent = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent,
            withIntermediateDirectories: true,
            attributes: nil
        )
        let connection = try SQLiteConnection(databaseURL: databaseURL)
        let repository = EncryptedSQLiteLedgerRepository(
            connection: connection,
            key: key,
            maximumCiphertextBytes: maximumCiphertextBytes
        )
        try await repository.initialize(initialSnapshot: initialSnapshot)
        return repository
    }

    public func load() async throws -> LedgerSnapshot {
        let state = try readState(operation: "load state")
        return try decrypt(state)
    }

    public func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        try connection.execute("BEGIN IMMEDIATE", operation: "begin save")
        var committed = false
        defer {
            if !committed {
                try? connection.execute("ROLLBACK", operation: "rollback save")
            }
        }

        let current = try readCurrentRevision(operation: "read current revision")
        guard current == expectedRevision else {
            throw LedgerRepositoryError.staleRevision(
                current: current,
                attempted: expectedRevision
            )
        }
        let (nextRevision, overflow) = expectedRevision.addingReportingOverflow(1)
        guard !overflow, snapshot.revision == nextRevision else {
            throw LedgerRepositoryError.invalidRevisionTransition(
                expected: expectedRevision,
                proposed: snapshot.revision
            )
        }

        let encrypted = try encrypt(snapshot)
        let statement = try connection.prepare(
            """
            UPDATE ledger_state
            SET revision = ?, updated_at = ?, nonce = ?, ciphertext = ?, tag = ?
            WHERE id = 1 AND revision = ?
            """,
            operation: "prepare state update"
        )
        try statement.bind(Int64(snapshot.revision), at: 1, operation: "bind revision")
        try statement.bind(snapshot.updatedAt.timeIntervalSince1970, at: 2, operation: "bind updated date")
        try statement.bind(encrypted.nonce, at: 3, operation: "bind nonce")
        try statement.bind(encrypted.ciphertext, at: 4, operation: "bind ciphertext")
        try statement.bind(encrypted.tag, at: 5, operation: "bind tag")
        try statement.bind(Int64(expectedRevision), at: 6, operation: "bind expected revision")
        try statement.requireDone(operation: "update state")
        guard connection.changes == 1 else {
            let actual = try readCurrentRevision(operation: "read revision after conflict")
            throw LedgerRepositoryError.staleRevision(current: actual, attempted: expectedRevision)
        }
        try connection.execute("COMMIT", operation: "commit save")
        committed = true
    }

    private func initialize(initialSnapshot: LedgerSnapshot) throws {
        try connection.execute("PRAGMA journal_mode=WAL", operation: "enable WAL")
        try connection.execute("PRAGMA synchronous=FULL", operation: "enable full sync")
        try connection.execute("PRAGMA foreign_keys=ON", operation: "enable foreign keys")
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS ledger_metadata (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                schema_version INTEGER NOT NULL
            )
            """,
            operation: "create metadata schema"
        )
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS ledger_state (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                revision INTEGER NOT NULL CHECK (revision >= 0),
                updated_at REAL NOT NULL,
                nonce BLOB NOT NULL,
                ciphertext BLOB NOT NULL,
                tag BLOB NOT NULL
            )
            """,
            operation: "create ledger schema"
        )
        try connection.execute(
            "INSERT OR IGNORE INTO ledger_metadata (id, schema_version) VALUES (1, 1)",
            operation: "initialize metadata"
        )
        let version = try readSchemaVersion()
        guard version == Self.schemaVersion else {
            throw EncryptedSQLiteLedgerRepositoryError.unsupportedSchema(version)
        }

        if try stateExists() {
            _ = try decrypt(readState(operation: "validate existing state"))
        } else {
            try insertInitial(initialSnapshot)
        }
    }

    private func insertInitial(_ snapshot: LedgerSnapshot) throws {
        let encrypted = try encrypt(snapshot)
        try connection.execute("BEGIN IMMEDIATE", operation: "begin initialization")
        var committed = false
        defer {
            if !committed {
                try? connection.execute("ROLLBACK", operation: "rollback initialization")
            }
        }
        let statement = try connection.prepare(
            """
            INSERT INTO ledger_state (id, revision, updated_at, nonce, ciphertext, tag)
            VALUES (1, ?, ?, ?, ?, ?)
            """,
            operation: "prepare initial state"
        )
        try statement.bind(Int64(snapshot.revision), at: 1, operation: "bind initial revision")
        try statement.bind(snapshot.updatedAt.timeIntervalSince1970, at: 2, operation: "bind initial date")
        try statement.bind(encrypted.nonce, at: 3, operation: "bind initial nonce")
        try statement.bind(encrypted.ciphertext, at: 4, operation: "bind initial ciphertext")
        try statement.bind(encrypted.tag, at: 5, operation: "bind initial tag")
        try statement.requireDone(operation: "insert initial state")
        try connection.execute("COMMIT", operation: "commit initialization")
        committed = true
    }

    private func readSchemaVersion() throws -> Int {
        let statement = try connection.prepare(
            "SELECT schema_version FROM ledger_metadata WHERE id = 1",
            operation: "prepare schema version"
        )
        guard try statement.step(operation: "read schema version") == SQLITE_ROW else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        let value = statement.int64(at: 0)
        guard let version = Int(exactly: value) else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return version
    }

    private func stateExists() throws -> Bool {
        let statement = try connection.prepare(
            "SELECT 1 FROM ledger_state WHERE id = 1",
            operation: "prepare state existence"
        )
        let result = try statement.step(operation: "read state existence")
        guard result == SQLITE_ROW || result == SQLITE_DONE else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return result == SQLITE_ROW
    }

    private func readCurrentRevision(operation: String) throws -> Int {
        let statement = try connection.prepare(
            "SELECT revision FROM ledger_state WHERE id = 1",
            operation: "prepare current revision"
        )
        guard try statement.step(operation: operation) == SQLITE_ROW,
              let revision = Int(exactly: statement.int64(at: 0)) else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return revision
    }

    private func readState(operation: String) throws -> StoredState {
        let statement = try connection.prepare(
            "SELECT revision, updated_at, nonce, ciphertext, tag FROM ledger_state WHERE id = 1",
            operation: "prepare state read"
        )
        guard try statement.step(operation: operation) == SQLITE_ROW,
              let revision = Int(exactly: statement.int64(at: 0)) else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        let updatedAt = statement.double(at: 1)
        guard updatedAt.isFinite else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        guard try statement.byteCount(at: 2) == 12,
              try statement.byteCount(at: 4) == 16 else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        guard Int(try statement.byteCount(at: 3)) <= maximumCiphertextBytes else {
            throw EncryptedSQLiteLedgerRepositoryError.stateTooLarge(
                maximumBytes: maximumCiphertextBytes
            )
        }
        let nonce = try statement.data(at: 2)
        let ciphertext = try statement.data(at: 3)
        let tag = try statement.data(at: 4)
        return StoredState(
            revision: revision,
            updatedAt: updatedAt,
            nonce: nonce,
            ciphertext: ciphertext,
            tag: tag
        )
    }

    private func encrypt(_ snapshot: LedgerSnapshot) throws -> StoredCiphertext {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        let plaintext: Data
        do {
            plaintext = try encoder.encode(snapshot)
        } catch {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        guard plaintext.count <= maximumCiphertextBytes else {
            throw EncryptedSQLiteLedgerRepositoryError.stateTooLarge(
                maximumBytes: maximumCiphertextBytes
            )
        }
        do {
            let box = try AES.GCM.seal(
                plaintext,
                using: encryptionKey,
                authenticating: associatedData(revision: snapshot.revision)
            )
            return StoredCiphertext(
                nonce: Data(box.nonce),
                ciphertext: box.ciphertext,
                tag: box.tag
            )
        } catch {
            throw EncryptedSQLiteLedgerRepositoryError.decryptionFailed
        }
    }

    private func decrypt(_ state: StoredState) throws -> LedgerSnapshot {
        let plaintext: Data
        do {
            let nonce = try AES.GCM.Nonce(data: state.nonce)
            let box = try AES.GCM.SealedBox(
                nonce: nonce,
                ciphertext: state.ciphertext,
                tag: state.tag
            )
            plaintext = try AES.GCM.open(
                box,
                using: encryptionKey,
                authenticating: associatedData(revision: state.revision)
            )
        } catch {
            throw EncryptedSQLiteLedgerRepositoryError.decryptionFailed
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let snapshot: LedgerSnapshot
        do {
            snapshot = try decoder.decode(LedgerSnapshot.self, from: plaintext)
        } catch {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        guard snapshot.revision == state.revision,
              snapshot.updatedAt.timeIntervalSince1970 == state.updatedAt else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return snapshot
    }

    private func associatedData(revision: Int) -> Data {
        var data = Self.associatedDataMagic
        appendBigEndian(UInt64(Self.schemaVersion), to: &data)
        appendBigEndian(UInt64(bitPattern: Int64(revision)), to: &data)
        return data
    }

    private func appendBigEndian(_ value: UInt64, to data: inout Data) {
        for shift in stride(from: 56, through: 0, by: -8) {
            data.append(UInt8(truncatingIfNeeded: value >> UInt64(shift)))
        }
    }
}

private struct StoredCiphertext {
    let nonce: Data
    let ciphertext: Data
    let tag: Data
}

private struct StoredState {
    let revision: Int
    let updatedAt: Double
    let nonce: Data
    let ciphertext: Data
    let tag: Data
}

private final class SQLiteConnection: @unchecked Sendable {
    private var handle: OpaquePointer?

    init(databaseURL: URL) throws {
        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(databaseURL.path, &opened, flags, nil)
        guard result == SQLITE_OK, let opened else {
            if let opened { sqlite3_close_v2(opened) }
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: "open database",
                code: result
            )
        }
        handle = opened
        let timeoutResult = sqlite3_busy_timeout(opened, 5_000)
        guard timeoutResult == SQLITE_OK else {
            sqlite3_close_v2(opened)
            handle = nil
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: "configure busy timeout",
                code: timeoutResult
            )
        }
    }

    deinit {
        if let handle {
            sqlite3_close_v2(handle)
        }
    }

    var changes: Int32 {
        guard let handle else { return 0 }
        return sqlite3_changes(handle)
    }

    func execute(_ sql: String, operation: String) throws {
        guard let handle else {
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: operation,
                code: SQLITE_MISUSE
            )
        }
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        guard result == SQLITE_OK else {
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: operation,
                code: result
            )
        }
    }

    func prepare(_ sql: String, operation: String) throws -> SQLiteStatement {
        guard let handle else {
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: operation,
                code: SQLITE_MISUSE
            )
        }
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            if let statement { sqlite3_finalize(statement) }
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: operation,
                code: result
            )
        }
        return SQLiteStatement(handle: statement)
    }
}

private final class SQLiteStatement {
    private let handle: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(handle: OpaquePointer) {
        self.handle = handle
    }

    deinit {
        sqlite3_finalize(handle)
    }

    func bind(_ value: Int64, at index: Int32, operation: String) throws {
        try require(sqlite3_bind_int64(handle, index, value), operation: operation)
    }

    func bind(_ value: Double, at index: Int32, operation: String) throws {
        try require(sqlite3_bind_double(handle, index, value), operation: operation)
    }

    func bind(_ value: Data, at index: Int32, operation: String) throws {
        guard value.count <= Int(Int32.max) else {
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: operation,
                code: SQLITE_TOOBIG
            )
        }
        let result = value.withUnsafeBytes { buffer in
            sqlite3_bind_blob(
                handle,
                index,
                buffer.baseAddress,
                Int32(value.count),
                Self.transient
            )
        }
        try require(result, operation: operation)
    }

    func step(operation: String) throws -> Int32 {
        let result = sqlite3_step(handle)
        guard result == SQLITE_ROW || result == SQLITE_DONE else {
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: operation,
                code: result
            )
        }
        return result
    }

    func requireDone(operation: String) throws {
        guard try step(operation: operation) == SQLITE_DONE else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
    }

    func int64(at index: Int32) -> Int64 {
        sqlite3_column_int64(handle, index)
    }

    func double(at index: Int32) -> Double {
        sqlite3_column_double(handle, index)
    }

    func data(at index: Int32) throws -> Data {
        let count = try byteCount(at: index)
        guard count > 0 else { return Data() }
        guard let bytes = sqlite3_column_blob(handle, index) else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return Data(bytes: bytes, count: Int(count))
    }

    func byteCount(at index: Int32) throws -> Int32 {
        guard sqlite3_column_type(handle, index) == SQLITE_BLOB else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        let count = sqlite3_column_bytes(handle, index)
        guard count >= 0 else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return count
    }

    private func require(_ result: Int32, operation: String) throws {
        guard result == SQLITE_OK else {
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: operation,
                code: result
            )
        }
    }
}
