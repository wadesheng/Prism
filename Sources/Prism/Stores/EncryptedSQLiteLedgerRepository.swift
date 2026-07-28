import CryptoKit
import Darwin
import Foundation
import SQLite3

@_silgen_name("flock")
private func prismFileLock(_ descriptor: Int32, _ operation: Int32) -> Int32

public enum EncryptedSQLiteTransactionOriginalFailure: Equatable, Sendable {
    case database(code: Int32)
    case stateTooLarge
    case encryptionFailed
    case corruptState
    case other
}

public enum EncryptedSQLiteLedgerRepositoryError: Error, Equatable, Sendable {
    case database(operation: String, code: Int32)
    case unsupportedSchema(Int)
    case decryptionFailed
    case encryptionFailed
    case corruptState
    case stateTooLarge(maximumBytes: Int)
    case transactionRecoveryFailed(
        original: EncryptedSQLiteTransactionOriginalFailure,
        rollbackCode: Int32
    )
    case connectionUnavailable
    case storage(operation: String, code: Int32)
}

enum SQLiteConnectionOperation: Sendable {
    case begin
    case commit
    case rollback
    case execute
}

protocol ConnectionFaultInjecting: Sendable {
    func failureCode(for operation: SQLiteConnectionOperation) -> Int32?
}

protocol LedgerEncryptionFaultInjecting: Sendable {
    func beforeSeal() throws
}

enum LedgerFilePermissionTarget: Sendable, Equatable {
    case directory
    case database
    case wal
    case shm
}

protocol LedgerFilePermissionSetting: Sendable {
    func setOwnerOnlyPermissions(at path: String, target: LedgerFilePermissionTarget) throws
}

private struct SystemLedgerFilePermissionSetter: LedgerFilePermissionSetting {
    func setOwnerOnlyPermissions(at path: String, target: LedgerFilePermissionTarget) throws {
        let permissions = target == .directory ? 0o700 : 0o600
        try FileManager.default.setAttributes(
            [.posixPermissions: permissions],
            ofItemAtPath: path
        )
    }
}

public actor EncryptedSQLiteLedgerRepository: LedgerRepository {
    private static let schemaVersion = 2
    private static let associatedDataMagic = Data("PrismEncryptedLedger".utf8)
    public static let defaultMaximumCiphertextBytes = 64 * 1_024 * 1_024

    private let connection: SQLiteConnection
    private let encryptionKey: SymmetricKey
    private let maximumCiphertextBytes: Int
    private let encryptionFaultInjector: (any LedgerEncryptionFaultInjecting)?
    private let permissionSetter: any LedgerFilePermissionSetting

    private init(
        connection: SQLiteConnection,
        key: Data,
        maximumCiphertextBytes: Int,
        encryptionFaultInjector: (any LedgerEncryptionFaultInjecting)?,
        permissionSetter: any LedgerFilePermissionSetting
    ) {
        self.connection = connection
        encryptionKey = SymmetricKey(data: key)
        self.maximumCiphertextBytes = maximumCiphertextBytes
        self.encryptionFaultInjector = encryptionFaultInjector
        self.permissionSetter = permissionSetter
    }

    public static func open(
        databaseURL: URL,
        keyProvider: any LedgerKeyProvider,
        initialSnapshot: LedgerSnapshot,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes
    ) async throws -> EncryptedSQLiteLedgerRepository {
        try await make(
            databaseURL: databaseURL,
            keyProvider: keyProvider,
            initialSnapshot: initialSnapshot,
            maximumCiphertextBytes: maximumCiphertextBytes,
            connectionFaultInjector: nil,
            encryptionFaultInjector: nil,
            permissionSetter: SystemLedgerFilePermissionSetter()
        )
    }

    static func openForTesting(
        databaseURL: URL,
        keyProvider: any LedgerKeyProvider,
        initialSnapshot: LedgerSnapshot,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes,
        connectionFaultInjector: (any ConnectionFaultInjecting)? = nil,
        encryptionFaultInjector: (any LedgerEncryptionFaultInjecting)? = nil,
        permissionSetter: any LedgerFilePermissionSetting = SystemLedgerFilePermissionSetter()
    ) async throws -> EncryptedSQLiteLedgerRepository {
        try await make(
            databaseURL: databaseURL,
            keyProvider: keyProvider,
            initialSnapshot: initialSnapshot,
            maximumCiphertextBytes: maximumCiphertextBytes,
            connectionFaultInjector: connectionFaultInjector,
            encryptionFaultInjector: encryptionFaultInjector,
            permissionSetter: permissionSetter
        )
    }

    private static func make(
        databaseURL: URL,
        keyProvider: any LedgerKeyProvider,
        initialSnapshot: LedgerSnapshot,
        maximumCiphertextBytes: Int,
        connectionFaultInjector: (any ConnectionFaultInjecting)?,
        encryptionFaultInjector: (any LedgerEncryptionFaultInjecting)?,
        permissionSetter: any LedgerFilePermissionSetting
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
            attributes: [.posixPermissions: 0o700]
        )
        let connection = try SQLiteConnection(
            databaseURL: databaseURL,
            faultInjector: connectionFaultInjector
        )
        let repository = EncryptedSQLiteLedgerRepository(
            connection: connection,
            key: key,
            maximumCiphertextBytes: maximumCiphertextBytes,
            encryptionFaultInjector: encryptionFaultInjector,
            permissionSetter: permissionSetter
        )
        do {
            try await repository.initialize(initialSnapshot: initialSnapshot)
            return repository
        } catch {
            connection.invalidate()
            throw error
        }
    }

    public func load() async throws -> LedgerSnapshot {
        let state = try readState(operation: "load state")
        return try decrypt(state)
    }

    public func close() async {
        connection.invalidate()
    }

    func triggerDuplicateMetadataForTesting() throws {
        let statement = try connection.prepare(
            "INSERT INTO ledger_metadata (id, schema_version) VALUES (1, 2)",
            operation: "prepare test duplicate metadata"
        )
        try statement.requireDone(operation: "test duplicate metadata")
    }

    func storageConfigurationForTesting() throws -> SQLiteStorageConfiguration {
        SQLiteStorageConfiguration(
            journalMode: try connection.scalarText(
                "PRAGMA journal_mode",
                operation: "read journal mode"
            ),
            synchronous: try connection.scalarInt(
                "PRAGMA synchronous",
                operation: "read synchronous"
            ),
            foreignKeys: try connection.scalarInt(
                "PRAGMA foreign_keys",
                operation: "read foreign keys"
            )
        )
    }

    public func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        try enforceBasePermissions()
        try withImmediateTransaction {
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
            try statement.bind(snapshot.updatedAtMillisecondsSince1970, at: 2, operation: "bind updated date")
            try statement.bind(encrypted.nonce, at: 3, operation: "bind nonce")
            try statement.bind(encrypted.ciphertext, at: 4, operation: "bind ciphertext")
            try statement.bind(encrypted.tag, at: 5, operation: "bind tag")
            try statement.bind(Int64(expectedRevision), at: 6, operation: "bind expected revision")
            try statement.requireDone(operation: "update state")
            guard connection.changes == 1 else {
                let actual = try readCurrentRevision(operation: "read revision after conflict")
                throw LedgerRepositoryError.staleRevision(current: actual, attempted: expectedRevision)
            }
            try enforceSidecarPermissions()
        }
    }

    private func initialize(initialSnapshot: LedgerSnapshot) throws {
        _ = try inspectSchema()
        try enforceBasePermissions()
        let lock = try SQLiteAdvisoryFileLock(path: connection.databasePath + ".lock")
        try withExtendedLifetime(lock) {
            try initializeWhileLocked(initialSnapshot: initialSnapshot)
        }
    }

    private func initializeWhileLocked(initialSnapshot: LedgerSnapshot) throws {
        let schema = try inspectSchema()
        try enforceBasePermissions()
        try configureStorage()
        switch schema {
        case .current:
            try enforceSidecarPermissions()
        case .empty:
            try withImmediateTransaction {
                try createSchema()
                try insertInitialRow(initialSnapshot)
                try enforceSidecarPermissions()
            }
        }
    }

    private func inspectSchema() throws -> LedgerSchemaPreflight {
        try connection.execute(
            "BEGIN",
            operation: "begin schema inspection",
            connectionOperation: .begin
        )
        let schema: LedgerSchemaPreflight
        do {
            schema = try inspectSchemaSnapshot()
            try connection.execute(
                "COMMIT",
                operation: "commit schema inspection",
                connectionOperation: .commit
            )
        } catch {
            let originalError = error
            do {
                try connection.execute(
                    "ROLLBACK",
                    operation: "rollback schema inspection",
                    connectionOperation: .rollback
                )
            } catch {
                let rollbackCode = databaseCode(from: error)
                connection.invalidate()
                throw EncryptedSQLiteLedgerRepositoryError.transactionRecoveryFailed(
                    original: transactionFailure(from: originalError),
                    rollbackCode: rollbackCode
                )
            }
            throw originalError
        }
        return schema
    }

    private func inspectSchemaSnapshot() throws -> LedgerSchemaPreflight {
        let metadataExists = try tableExists("ledger_metadata")
        let stateTableExists = try tableExists("ledger_state")
        if metadataExists {
            try validateSchemaVersion()
            guard stateTableExists, try stateExists() else {
                throw EncryptedSQLiteLedgerRepositoryError.corruptState
            }
            _ = try decrypt(readState(operation: "validate existing state"))
            return .current
        }
        let allowedBootstrapTables: Set<String> = [
            LocalDatabaseValueStore.metadataTableName,
            LocalDatabaseValueStore.tableName,
        ]
        guard !stateTableExists,
              try userTableNames().isSubset(of: allowedBootstrapTables) else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return .empty
    }

    private func configureStorage() throws {
        try connection.execute("PRAGMA journal_mode=WAL", operation: "enable WAL")
        try connection.execute("PRAGMA synchronous=FULL", operation: "enable full sync")
        try connection.execute("PRAGMA foreign_keys=ON", operation: "enable foreign keys")
    }

    private func createSchema() throws {
        try connection.execute(
            """
            CREATE TABLE ledger_metadata (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                schema_version INTEGER NOT NULL
            )
            """,
            operation: "create metadata schema"
        )
        try connection.execute(
            """
            CREATE TABLE ledger_state (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                revision INTEGER NOT NULL CHECK (revision >= 0),
                updated_at INTEGER NOT NULL,
                nonce BLOB NOT NULL,
                ciphertext BLOB NOT NULL,
                tag BLOB NOT NULL
            )
            """,
            operation: "create ledger schema"
        )
        try connection.execute(
            "INSERT INTO ledger_metadata (id, schema_version) VALUES (1, 2)",
            operation: "initialize metadata"
        )
    }

    private func insertInitialRow(_ snapshot: LedgerSnapshot) throws {
        let encrypted = try encrypt(snapshot)
        let statement = try connection.prepare(
            """
            INSERT INTO ledger_state (id, revision, updated_at, nonce, ciphertext, tag)
            VALUES (1, ?, ?, ?, ?, ?)
            """,
            operation: "prepare initial state"
        )
        try statement.bind(Int64(snapshot.revision), at: 1, operation: "bind initial revision")
        try statement.bind(snapshot.updatedAtMillisecondsSince1970, at: 2, operation: "bind initial date")
        try statement.bind(encrypted.nonce, at: 3, operation: "bind initial nonce")
        try statement.bind(encrypted.ciphertext, at: 4, operation: "bind initial ciphertext")
        try statement.bind(encrypted.tag, at: 5, operation: "bind initial tag")
        try statement.requireDone(operation: "insert initial state")
    }

    private func validateSchemaVersion() throws {
        let version = try readSchemaVersion()
        guard version == Self.schemaVersion else {
            throw EncryptedSQLiteLedgerRepositoryError.unsupportedSchema(version)
        }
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

    private func tableExists(_ name: String) throws -> Bool {
        let statement = try connection.prepare(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
            operation: "prepare schema inspection"
        )
        try statement.bind(name, at: 1, operation: "bind schema name")
        return try statement.step(operation: "inspect schema") == SQLITE_ROW
    }

    private func userTableNames() throws -> Set<String> {
        let statement = try connection.prepare(
            """
            SELECT name
            FROM sqlite_master
            WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
            """,
            operation: "prepare table names"
        )
        var names: Set<String> = []
        while true {
            switch try statement.step(operation: "read table names") {
            case SQLITE_ROW:
                names.insert(try statement.text(at: 0))
            case SQLITE_DONE:
                return names
            default:
                throw EncryptedSQLiteLedgerRepositoryError.corruptState
            }
        }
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
        let updatedAtMilliseconds = statement.int64(at: 1)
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
            updatedAtMilliseconds: updatedAtMilliseconds,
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
            try encryptionFaultInjector?.beforeSeal()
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
            throw EncryptedSQLiteLedgerRepositoryError.encryptionFailed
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
              snapshot.updatedAtMillisecondsSince1970 == state.updatedAtMilliseconds else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return snapshot
    }

    private func withImmediateTransaction<T>(_ body: () throws -> T) throws -> T {
        try connection.execute(
            "BEGIN IMMEDIATE",
            operation: "begin transaction",
            connectionOperation: .begin
        )
        let result: T
        do {
            result = try body()
            try connection.execute(
                "COMMIT",
                operation: "commit transaction",
                connectionOperation: .commit
            )
        } catch {
            let originalError = error
            do {
                try connection.execute(
                    "ROLLBACK",
                    operation: "rollback transaction",
                    connectionOperation: .rollback
                )
            } catch {
                let rollbackCode = databaseCode(from: error)
                connection.invalidate()
                throw EncryptedSQLiteLedgerRepositoryError.transactionRecoveryFailed(
                    original: transactionFailure(from: originalError),
                    rollbackCode: rollbackCode
                )
            }
            throw originalError
        }
        return result
    }

    private func databaseCode(from error: Error) -> Int32 {
        if case .database(_, let code) = error as? EncryptedSQLiteLedgerRepositoryError {
            return code
        }
        return SQLITE_ERROR
    }

    private func transactionFailure(from error: Error) -> EncryptedSQLiteTransactionOriginalFailure {
        guard let repositoryError = error as? EncryptedSQLiteLedgerRepositoryError else {
            return .other
        }
        switch repositoryError {
        case .database(_, let code): return .database(code: code)
        case .stateTooLarge: return .stateTooLarge
        case .encryptionFailed: return .encryptionFailed
        case .corruptState, .decryptionFailed: return .corruptState
        default: return .other
        }
    }

    private func enforceBasePermissions() throws {
        let directoryPath = URL(fileURLWithPath: connection.databasePath)
            .deletingLastPathComponent().path
        try permissionSetter.setOwnerOnlyPermissions(
            at: directoryPath,
            target: .directory
        )
        try permissionSetter.setOwnerOnlyPermissions(
            at: connection.databasePath,
            target: .database
        )
    }

    private func enforceSidecarPermissions() throws {
        for (suffix, target) in [
            ("-wal", LedgerFilePermissionTarget.wal),
            ("-shm", LedgerFilePermissionTarget.shm)
        ] {
            let path = connection.databasePath + suffix
            if FileManager.default.fileExists(atPath: path) {
                try permissionSetter.setOwnerOnlyPermissions(at: path, target: target)
            }
        }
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

private enum LedgerSchemaPreflight {
    case empty
    case current
}

private final class SQLiteAdvisoryFileLock {
    private let descriptor: Int32

    init(path: String) throws {
        let opened = path.withCString { pointer in
            Darwin.open(pointer, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        }
        guard opened >= 0 else {
            throw EncryptedSQLiteLedgerRepositoryError.storage(
                operation: "open initialization lock",
                code: errno
            )
        }
        guard Darwin.fchmod(opened, S_IRUSR | S_IWUSR) == 0 else {
            let code = errno
            Darwin.close(opened)
            throw EncryptedSQLiteLedgerRepositoryError.storage(
                operation: "secure initialization lock",
                code: code
            )
        }
        while prismFileLock(opened, LOCK_EX) != 0 {
            guard errno == EINTR else {
                let code = errno
                Darwin.close(opened)
                throw EncryptedSQLiteLedgerRepositoryError.storage(
                    operation: "acquire initialization lock",
                    code: code
                )
            }
        }
        descriptor = opened
    }

    deinit {
        _ = prismFileLock(descriptor, LOCK_UN)
        Darwin.close(descriptor)
    }
}

private struct StoredCiphertext {
    let nonce: Data
    let ciphertext: Data
    let tag: Data
}

private struct StoredState {
    let revision: Int
    let updatedAtMilliseconds: Int64
    let nonce: Data
    let ciphertext: Data
    let tag: Data
}

struct SQLiteStorageConfiguration: Equatable, Sendable {
    let journalMode: String
    let synchronous: Int
    let foreignKeys: Int
}

private final class SQLiteConnection: @unchecked Sendable {
    private var handle: OpaquePointer?
    let databasePath: String
    private let faultInjector: (any ConnectionFaultInjecting)?

    init(databaseURL: URL, faultInjector: (any ConnectionFaultInjecting)?) throws {
        databasePath = databaseURL.path
        self.faultInjector = faultInjector
        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(databaseURL.path, &opened, flags, nil)
        guard result == SQLITE_OK, let opened else {
            let code = opened.map(sqlite3_extended_errcode) ?? result
            if let opened { sqlite3_close_v2(opened) }
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: "open database",
                code: code
            )
        }
        handle = opened
        let extendedResult = sqlite3_extended_result_codes(opened, 1)
        guard extendedResult == SQLITE_OK else {
            let extendedCode = sqlite3_extended_errcode(opened)
            let code = extendedCode == SQLITE_OK ? extendedResult : extendedCode
            sqlite3_close_v2(opened)
            handle = nil
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: "enable extended result codes",
                code: code
            )
        }
        let timeoutResult = sqlite3_busy_timeout(opened, 5_000)
        guard timeoutResult == SQLITE_OK else {
            let extendedCode = sqlite3_extended_errcode(opened)
            let code = extendedCode == SQLITE_OK ? timeoutResult : extendedCode
            sqlite3_close_v2(opened)
            handle = nil
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: "configure busy timeout",
                code: code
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

    func invalidate() {
        if let handle {
            sqlite3_close_v2(handle)
            self.handle = nil
        }
    }

    func execute(
        _ sql: String,
        operation: String,
        connectionOperation: SQLiteConnectionOperation = .execute
    ) throws {
        guard let handle else {
            throw EncryptedSQLiteLedgerRepositoryError.connectionUnavailable
        }
        if let code = faultInjector?.failureCode(for: connectionOperation) {
            throw EncryptedSQLiteLedgerRepositoryError.database(operation: operation, code: code)
        }
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        guard result == SQLITE_OK else {
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: operation,
                code: sqlite3_extended_errcode(handle)
            )
        }
    }

    func prepare(_ sql: String, operation: String) throws -> SQLiteStatement {
        guard let handle else {
            throw EncryptedSQLiteLedgerRepositoryError.connectionUnavailable
        }
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            let code = sqlite3_extended_errcode(handle)
            if let statement { sqlite3_finalize(statement) }
            throw EncryptedSQLiteLedgerRepositoryError.database(
                operation: operation,
                code: code
            )
        }
        return SQLiteStatement(handle: statement)
    }

    func scalarText(_ sql: String, operation: String) throws -> String {
        let statement = try prepare(sql, operation: "prepare \(operation)")
        guard try statement.step(operation: operation) == SQLITE_ROW else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return try statement.text(at: 0)
    }

    func scalarInt(_ sql: String, operation: String) throws -> Int {
        let statement = try prepare(sql, operation: "prepare \(operation)")
        guard try statement.step(operation: operation) == SQLITE_ROW,
              let value = Int(exactly: statement.int64(at: 0)) else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return value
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

    func bind(_ value: String, at index: Int32, operation: String) throws {
        let result = value.withCString { pointer in
            sqlite3_bind_text(handle, index, pointer, -1, Self.transient)
        }
        try require(result, operation: operation)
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
                code: extendedErrorCode()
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

    func text(at index: Int32) throws -> String {
        guard sqlite3_column_type(handle, index) == SQLITE_TEXT,
              let pointer = sqlite3_column_text(handle, index) else {
            throw EncryptedSQLiteLedgerRepositoryError.corruptState
        }
        return String(cString: pointer)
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
                code: extendedErrorCode()
            )
        }
    }

    private func extendedErrorCode() -> Int32 {
        guard let database = sqlite3_db_handle(handle) else { return SQLITE_ERROR }
        return sqlite3_extended_errcode(database)
    }
}
