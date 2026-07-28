import Darwin
import CryptoKit
import Foundation
import SQLite3

enum LocalDatabaseValueStoreError: Error, Equatable, Sendable {
    case invalidIdentifier
    case valueTooLarge
    case corruptValue
    case cryptographyUnavailable
    case unsafeStorage
    case storage(operation: String, code: Int32)
}

struct LocalDatabaseValueStore: Sendable {
    static let metadataTableName = "prism_local_vault_metadata"
    static let tableName = "prism_local_vault_entries"
    static let maximumValueBytes = 64 * 1_024
    fileprivate static let maximumSealedValueBytes = maximumValueBytes + 64
    fileprivate static let schemaVersion = 1
    private static let keyDerivationSalt = Data("PrismLocalVault/v1".utf8)

    let databaseURL: URL

    func value(namespace: String, name: String) throws -> Data? {
        try Self.validate(namespace)
        try Self.validate(name)
        return try withConnection { connection, rootKey in
            let statement = try connection.prepare(
                """
                SELECT sealed_value
                FROM \(Self.tableName)
                WHERE namespace = ? AND name = ?
                """,
                operation: "prepare local value read"
            )
            try statement.bind(namespace, at: 1, operation: "bind local value namespace")
            try statement.bind(name, at: 2, operation: "bind local value name")
            switch try statement.step(operation: "read local value") {
            case SQLITE_ROW:
                let count = try statement.byteCount(at: 0)
                guard count <= Self.maximumSealedValueBytes else {
                    throw LocalDatabaseValueStoreError.valueTooLarge
                }
                return try Self.open(
                    statement.data(at: 0),
                    rootKey: rootKey,
                    namespace: namespace,
                    name: name
                )
            case SQLITE_DONE:
                return nil
            default:
                throw LocalDatabaseValueStoreError.storage(
                    operation: "read local value",
                    code: SQLITE_ERROR
                )
            }
        }
    }

    func insertIfAbsent(
        _ value: Data,
        namespace: String,
        name: String
    ) throws -> Bool {
        try Self.validate(namespace)
        try Self.validate(name)
        try Self.validate(value)
        return try withConnection { connection, rootKey in
            let sealedValue = try Self.seal(
                value,
                rootKey: rootKey,
                namespace: namespace,
                name: name
            )
            let statement = try connection.prepare(
                """
                INSERT INTO \(Self.tableName) (namespace, name, sealed_value, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(namespace, name) DO NOTHING
                """,
                operation: "prepare local value insertion"
            )
            try statement.bind(namespace, at: 1, operation: "bind local value namespace")
            try statement.bind(name, at: 2, operation: "bind local value name")
            try statement.bind(sealedValue, at: 3, operation: "bind local value")
            try statement.bind(
                Self.currentMilliseconds(),
                at: 4,
                operation: "bind local value timestamp"
            )
            try statement.requireDone(operation: "insert local value")
            return connection.changes == 1
        }
    }

    func upsert(
        _ value: Data,
        namespace: String,
        name: String
    ) throws {
        try Self.validate(namespace)
        try Self.validate(name)
        try Self.validate(value)
        try withConnection { connection, rootKey in
            let sealedValue = try Self.seal(
                value,
                rootKey: rootKey,
                namespace: namespace,
                name: name
            )
            let statement = try connection.prepare(
                """
                INSERT INTO \(Self.tableName) (namespace, name, sealed_value, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(namespace, name) DO UPDATE SET
                    sealed_value = excluded.sealed_value,
                    updated_at = excluded.updated_at
                """,
                operation: "prepare local value upsert"
            )
            try statement.bind(namespace, at: 1, operation: "bind local value namespace")
            try statement.bind(name, at: 2, operation: "bind local value name")
            try statement.bind(sealedValue, at: 3, operation: "bind local value")
            try statement.bind(
                Self.currentMilliseconds(),
                at: 4,
                operation: "bind local value timestamp"
            )
            try statement.requireDone(operation: "upsert local value")
        }
    }

    func delete(namespace: String, name: String) throws {
        try Self.validate(namespace)
        try Self.validate(name)
        try withConnection { connection, _ in
            do {
                let statement = try connection.prepare(
                    """
                    DELETE FROM \(Self.tableName)
                    WHERE namespace = ? AND name = ?
                    """,
                    operation: "prepare local value deletion"
                )
                try statement.bind(namespace, at: 1, operation: "bind local value namespace")
                try statement.bind(name, at: 2, operation: "bind local value name")
                try statement.requireDone(operation: "delete local value")
            }
            try connection.truncateWALAfterSensitiveDeletion()
        }
    }

    static func containsTable(
        _ tableName: String,
        at databaseURL: URL
    ) throws -> Bool {
        try validate(tableName)
        guard FileManager.default.fileExists(atPath: databaseURL.path) else {
            return false
        }
        let connection = try LocalDatabaseValueConnection(
            databaseURL: databaseURL,
            readOnly: true
        )
        let statement = try connection.prepare(
            """
            SELECT 1
            FROM sqlite_master
            WHERE type = 'table' AND name = ?
            """,
            operation: "prepare local database schema inspection"
        )
        try statement.bind(tableName, at: 1, operation: "bind local database table name")
        return try statement.step(operation: "inspect local database schema") == SQLITE_ROW
    }

    private func withConnection<T>(
        _ operation: (LocalDatabaseValueConnection, Data) throws -> T
    ) throws -> T {
        let connection = try LocalDatabaseValueConnection(
            databaseURL: databaseURL,
            readOnly: false
        )
        try connection.configure()
        try connection.createSchema()
        let rootKey = try connection.loadOrCreateRootKey()
        let result = try operation(connection, rootKey)
        try connection.enforceOwnerOnlyPermissions()
        return result
    }

    private static func validate(_ identifier: String) throws {
        guard (1...256).contains(identifier.utf8.count),
              identifier.unicodeScalars.allSatisfy({
                  $0.isASCII
                      && (CharacterSet.alphanumerics.contains($0)
                          || $0 == "."
                          || $0 == "-"
                          || $0 == "_")
              }) else {
            throw LocalDatabaseValueStoreError.invalidIdentifier
        }
    }

    private static func validate(_ value: Data) throws {
        guard !value.isEmpty, value.count <= maximumValueBytes else {
            throw LocalDatabaseValueStoreError.valueTooLarge
        }
    }

    private static func currentMilliseconds() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1_000)
    }

    private static func seal(
        _ value: Data,
        rootKey: Data,
        namespace: String,
        name: String
    ) throws -> Data {
        do {
            let key = derivedKey(
                rootKey: rootKey,
                namespace: namespace,
                name: name
            )
            let box = try ChaChaPoly.seal(
                value,
                using: key,
                authenticating: associatedData(namespace: namespace, name: name)
            )
            return box.combined
        } catch {
            throw LocalDatabaseValueStoreError.cryptographyUnavailable
        }
    }

    private static func open(
        _ sealedValue: Data,
        rootKey: Data,
        namespace: String,
        name: String
    ) throws -> Data {
        do {
            let key = derivedKey(
                rootKey: rootKey,
                namespace: namespace,
                name: name
            )
            let box = try ChaChaPoly.SealedBox(combined: sealedValue)
            let value = try ChaChaPoly.open(
                box,
                using: key,
                authenticating: associatedData(namespace: namespace, name: name)
            )
            try validate(value)
            return value
        } catch let error as LocalDatabaseValueStoreError {
            throw error
        } catch {
            throw LocalDatabaseValueStoreError.corruptValue
        }
    }

    private static func derivedKey(
        rootKey: Data,
        namespace: String,
        name: String
    ) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: rootKey),
            salt: keyDerivationSalt,
            info: associatedData(namespace: namespace, name: name),
            outputByteCount: 32
        )
    }

    private static func associatedData(namespace: String, name: String) -> Data {
        var data = Data("PrismLocalVaultEntry/v1".utf8)
        data.append(0)
        data.append(contentsOf: namespace.utf8)
        data.append(0)
        data.append(contentsOf: name.utf8)
        return data
    }
}

private final class LocalDatabaseValueConnection {
    private var handle: OpaquePointer?
    private let databaseURL: URL

    init(databaseURL: URL, readOnly: Bool) throws {
        self.databaseURL = databaseURL.standardizedFileURL
        if !readOnly {
            try Self.prepareStorage(for: self.databaseURL)
        } else {
            try Self.validateExistingDatabase(at: self.databaseURL)
        }

        var opened: OpaquePointer?
        let flags = readOnly
            ? SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
            : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(self.databaseURL.path, &opened, flags, nil)
        guard result == SQLITE_OK, let opened else {
            let code = opened.map(sqlite3_extended_errcode) ?? result
            if let opened { sqlite3_close_v2(opened) }
            throw LocalDatabaseValueStoreError.storage(
                operation: "open local database",
                code: code
            )
        }
        handle = opened
        guard sqlite3_extended_result_codes(opened, 1) == SQLITE_OK,
              sqlite3_busy_timeout(opened, 5_000) == SQLITE_OK else {
            let code = sqlite3_extended_errcode(opened)
            sqlite3_close_v2(opened)
            handle = nil
            throw LocalDatabaseValueStoreError.storage(
                operation: "configure local database",
                code: code
            )
        }
        if !readOnly {
            do {
                try enforceOwnerOnlyPermissions()
            } catch {
                sqlite3_close_v2(opened)
                handle = nil
                throw error
            }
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

    func configure() throws {
        try execute("PRAGMA journal_mode=WAL", operation: "enable local database WAL")
        try execute("PRAGMA synchronous=FULL", operation: "enable local database full sync")
        try execute("PRAGMA foreign_keys=ON", operation: "enable local database foreign keys")
        try execute(
            "PRAGMA secure_delete=ON",
            operation: "enable secure local value deletion"
        )
    }

    func createSchema() throws {
        try execute(
            """
            CREATE TABLE IF NOT EXISTS \(LocalDatabaseValueStore.metadataTableName) (
                id INTEGER PRIMARY KEY CHECK(id = 1),
                schema_version INTEGER NOT NULL,
                root_key BLOB NOT NULL CHECK(length(root_key) = 32)
            )
            """,
            operation: "create local vault metadata schema"
        )
        try execute(
            """
            CREATE TABLE IF NOT EXISTS \(LocalDatabaseValueStore.tableName) (
                namespace TEXT NOT NULL,
                name TEXT NOT NULL,
                sealed_value BLOB NOT NULL,
                updated_at INTEGER NOT NULL,
                PRIMARY KEY(namespace, name),
                CHECK(length(namespace) BETWEEN 1 AND 256),
                CHECK(length(name) BETWEEN 1 AND 256),
                CHECK(length(sealed_value) BETWEEN 1 AND \(LocalDatabaseValueStore.maximumSealedValueBytes))
            ) WITHOUT ROWID
            """,
            operation: "create local value schema"
        )
    }

    func loadOrCreateRootKey() throws -> Data {
        if let existing = try readRootKey() {
            return existing
        }
        guard try !hasStoredValues() else {
            throw LocalDatabaseValueStoreError.corruptValue
        }
        let generated = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let statement = try prepare(
            """
            INSERT INTO \(LocalDatabaseValueStore.metadataTableName)
                (id, schema_version, root_key)
            VALUES (1, ?, ?)
            ON CONFLICT(id) DO NOTHING
            """,
            operation: "prepare local vault root creation"
        )
        try statement.bind(
            Int64(LocalDatabaseValueStore.schemaVersion),
            at: 1,
            operation: "bind local vault schema version"
        )
        try statement.bind(generated, at: 2, operation: "bind local vault root")
        try statement.requireDone(operation: "create local vault root")
        guard let stored = try readRootKey() else {
            throw LocalDatabaseValueStoreError.corruptValue
        }
        return stored
    }

    func truncateWALAfterSensitiveDeletion() throws {
        guard let handle else {
            throw LocalDatabaseValueStoreError.storage(
                operation: "truncate local database WAL",
                code: SQLITE_MISUSE
            )
        }
        var logFrameCount: Int32 = 0
        var checkpointedFrameCount: Int32 = 0
        let result = sqlite3_wal_checkpoint_v2(
            handle,
            nil,
            SQLITE_CHECKPOINT_TRUNCATE,
            &logFrameCount,
            &checkpointedFrameCount
        )
        guard result == SQLITE_OK else {
            throw LocalDatabaseValueStoreError.storage(
                operation: "truncate local database WAL",
                code: sqlite3_extended_errcode(handle)
            )
        }
    }

    func enforceOwnerOnlyPermissions() throws {
        do {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: databaseURL.deletingLastPathComponent().path
            )
            for path in [
                databaseURL.path,
                databaseURL.path + "-wal",
                databaseURL.path + "-shm",
            ] where FileManager.default.fileExists(atPath: path) {
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o600],
                    ofItemAtPath: path
                )
            }
        } catch {
            throw LocalDatabaseValueStoreError.storage(
                operation: "secure local database files",
                code: Int32(clamping: (error as NSError).code)
            )
        }
    }

    func execute(_ sql: String, operation: String) throws {
        guard let handle else {
            throw LocalDatabaseValueStoreError.storage(
                operation: operation,
                code: SQLITE_MISUSE
            )
        }
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        guard result == SQLITE_OK else {
            throw LocalDatabaseValueStoreError.storage(
                operation: operation,
                code: sqlite3_extended_errcode(handle)
            )
        }
    }

    func prepare(
        _ sql: String,
        operation: String
    ) throws -> LocalDatabaseValueStatement {
        guard let handle else {
            throw LocalDatabaseValueStoreError.storage(
                operation: operation,
                code: SQLITE_MISUSE
            )
        }
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else {
            if let statement { sqlite3_finalize(statement) }
            throw LocalDatabaseValueStoreError.storage(
                operation: operation,
                code: sqlite3_extended_errcode(handle)
            )
        }
        return LocalDatabaseValueStatement(
            handle: statement,
            connection: self
        )
    }

    private func readRootKey() throws -> Data? {
        let statement = try prepare(
            """
            SELECT schema_version, root_key
            FROM \(LocalDatabaseValueStore.metadataTableName)
            WHERE id = 1
            """,
            operation: "prepare local vault root read"
        )
        switch try statement.step(operation: "read local vault root") {
        case SQLITE_DONE:
            return nil
        case SQLITE_ROW:
            guard statement.int64(at: 0) == LocalDatabaseValueStore.schemaVersion,
                  try statement.byteCount(at: 1) == 32 else {
                throw LocalDatabaseValueStoreError.corruptValue
            }
            return try statement.data(at: 1)
        default:
            throw LocalDatabaseValueStoreError.corruptValue
        }
    }

    private func hasStoredValues() throws -> Bool {
        let statement = try prepare(
            """
            SELECT 1
            FROM \(LocalDatabaseValueStore.tableName)
            LIMIT 1
            """,
            operation: "prepare local vault value check"
        )
        return try statement.step(operation: "check local vault values") == SQLITE_ROW
    }

    private static func prepareStorage(for databaseURL: URL) throws {
        let directory = databaseURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directory.path
            )
        } catch {
            throw LocalDatabaseValueStoreError.storage(
                operation: "prepare local database directory",
                code: errno
            )
        }
        try validateDirectory(at: directory)
        if FileManager.default.fileExists(atPath: databaseURL.path) {
            try validateExistingDatabase(at: databaseURL)
        }
    }

    private static func validateDirectory(at directoryURL: URL) throws {
        var status = stat()
        guard lstat(directoryURL.path, &status) == 0,
              status.st_mode & S_IFMT == S_IFDIR,
              status.st_uid == getuid() else {
            throw LocalDatabaseValueStoreError.unsafeStorage
        }
    }

    private static func validateExistingDatabase(at databaseURL: URL) throws {
        var status = stat()
        guard lstat(databaseURL.path, &status) == 0,
              status.st_mode & S_IFMT == S_IFREG,
              status.st_uid == getuid() else {
            throw LocalDatabaseValueStoreError.unsafeStorage
        }
    }
}

private final class LocalDatabaseValueStatement {
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private let handle: OpaquePointer
    private let connection: LocalDatabaseValueConnection

    init(
        handle: OpaquePointer,
        connection: LocalDatabaseValueConnection
    ) {
        self.handle = handle
        self.connection = connection
    }

    deinit {
        sqlite3_finalize(handle)
    }

    func bind(_ value: Int64, at index: Int32, operation: String) throws {
        try require(sqlite3_bind_int64(handle, index, value), operation: operation)
    }

    func bind(_ value: String, at index: Int32, operation: String) throws {
        let result = value.withCString {
            sqlite3_bind_text(handle, index, $0, -1, Self.transient)
        }
        try require(result, operation: operation)
    }

    func bind(_ value: Data, at index: Int32, operation: String) throws {
        let result = value.withUnsafeBytes {
            sqlite3_bind_blob(
                handle,
                index,
                $0.baseAddress,
                Int32(value.count),
                Self.transient
            )
        }
        try require(result, operation: operation)
    }

    func step(operation: String) throws -> Int32 {
        let result = sqlite3_step(handle)
        guard result == SQLITE_ROW || result == SQLITE_DONE else {
            throw LocalDatabaseValueStoreError.storage(
                operation: operation,
                code: extendedErrorCode()
            )
        }
        return result
    }

    func requireDone(operation: String) throws {
        guard try step(operation: operation) == SQLITE_DONE else {
            throw LocalDatabaseValueStoreError.storage(
                operation: operation,
                code: SQLITE_CORRUPT
            )
        }
    }

    func data(at index: Int32) throws -> Data {
        let count = try byteCount(at: index)
        guard count > 0 else { return Data() }
        guard let bytes = sqlite3_column_blob(handle, index) else {
            throw LocalDatabaseValueStoreError.storage(
                operation: "read local database value",
                code: SQLITE_CORRUPT
            )
        }
        return Data(bytes: bytes, count: Int(count))
    }

    func int64(at index: Int32) -> Int64 {
        sqlite3_column_int64(handle, index)
    }

    func byteCount(at index: Int32) throws -> Int {
        guard sqlite3_column_type(handle, index) == SQLITE_BLOB else {
            throw LocalDatabaseValueStoreError.storage(
                operation: "read local database value size",
                code: SQLITE_MISMATCH
            )
        }
        return Int(sqlite3_column_bytes(handle, index))
    }

    private func require(_ result: Int32, operation: String) throws {
        guard result == SQLITE_OK else {
            throw LocalDatabaseValueStoreError.storage(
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
