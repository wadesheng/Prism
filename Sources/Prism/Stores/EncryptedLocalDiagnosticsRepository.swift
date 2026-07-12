import CryptoKit
import Darwin
import Foundation

@_silgen_name("flock")
private func prismLocalDiagnosticsFileLock(
    _ descriptor: Int32,
    _ operation: Int32
) -> Int32

enum EncryptedLocalDiagnosticsRepositoryError: Error, Equatable, Sendable {
    case unsupportedSchema(Int)
    case decryptionFailed
    case encryptionFailed
    case corruptState
    case stateTooLarge(maximumBytes: Int)
    case unsafeStorage
    case storage(operation: String, code: Int32)
}

protocol LocalDiagnosticsAtomicWriting: Sendable {
    func write(_ data: Data, to url: URL) throws
}

struct SystemLocalDiagnosticsAtomicWriter: LocalDiagnosticsAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(
            ".diagnostics-\(UUID().uuidString).tmp"
        )
        var descriptor = temporary.path.withCString {
            Darwin.open(
                $0,
                O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard descriptor >= 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "create temporary diagnostics",
                code: errno
            )
        }
        var temporaryExists = true
        defer {
            if descriptor >= 0 { Darwin.close(descriptor) }
            if temporaryExists {
                temporary.path.withCString { _ = Darwin.unlink($0) }
            }
        }
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var written = 0
            while written < bytes.count {
                let count = Darwin.write(
                    descriptor,
                    base.advanced(by: written),
                    bytes.count - written
                )
                if count > 0 {
                    written += count
                } else if count == -1, errno == EINTR {
                    continue
                } else {
                    throw EncryptedLocalDiagnosticsRepositoryError.storage(
                        operation: "write temporary diagnostics",
                        code: count == 0 ? EIO : errno
                    )
                }
            }
        }
        guard Darwin.fsync(descriptor) == 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "sync temporary diagnostics",
                code: errno
            )
        }
        guard Darwin.close(descriptor) == 0 else {
            descriptor = -1
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "close temporary diagnostics",
                code: errno
            )
        }
        descriptor = -1
        let renameResult = temporary.path.withCString { source in
            url.path.withCString { destination in
                Darwin.rename(source, destination)
            }
        }
        guard renameResult == 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "replace diagnostics",
                code: errno
            )
        }
        temporaryExists = false

        let directoryDescriptor = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_CLOEXEC)
        }
        guard directoryDescriptor >= 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "open diagnostics directory",
                code: errno
            )
        }
        defer { Darwin.close(directoryDescriptor) }
        guard Darwin.fsync(directoryDescriptor) == 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "sync diagnostics directory",
                code: errno
            )
        }
    }
}

actor EncryptedLocalDiagnosticsRepository: LocalDiagnosticsKeyRotatingRepository {
    static let defaultMaximumCiphertextBytes = 256 * 1_024
    private static let schemaVersion = 1
    private static let magic = Data("PrismDiagnostics".utf8)

    private let fileURL: URL
    private let encryptionKey: SymmetricKey
    private let maximumCiphertextBytes: Int
    private let writer: any LocalDiagnosticsAtomicWriting
    private var storageGeneration: Data
    private var cacheInitialized = false
    private var cachedHistory: LocalDiagnosticsHistory?
    private var cachedCiphertextDigest: Data?

    private init(
        fileURL: URL,
        key: Data,
        storageGeneration: Data,
        maximumCiphertextBytes: Int,
        writer: any LocalDiagnosticsAtomicWriting
    ) {
        self.fileURL = fileURL
        encryptionKey = SymmetricKey(data: key)
        self.storageGeneration = storageGeneration
        self.maximumCiphertextBytes = maximumCiphertextBytes
        self.writer = writer
    }

    static func open(
        fileURL: URL,
        keyManager: any LocalDiagnosticsKeyManaging,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes
    ) async throws -> EncryptedLocalDiagnosticsRepository {
        try make(
            fileURL: fileURL,
            keyManager: keyManager,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: SystemLocalDiagnosticsAtomicWriter()
        )
    }

    static func openForTesting(
        fileURL: URL,
        keyManager: any LocalDiagnosticsKeyManaging,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes,
        writer: any LocalDiagnosticsAtomicWriting
    ) throws -> EncryptedLocalDiagnosticsRepository {
        try make(
            fileURL: fileURL,
            keyManager: keyManager,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: writer
        )
    }

    static func discardUnrecoverableStorage(
        fileURL: URL,
        deleteKey: @Sendable () throws -> Void
    ) async throws {
        try secureStorageLocation(fileURL: fileURL)
        let lock = try LocalDiagnosticsAdvisoryFileLock(path: fileURL.path + ".lock")
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
        do {
            try deleteKey()
            _ = try lock.rotateGeneration()
        } catch {
            _ = try? lock.rotateGeneration()
            throw error
        }
        withExtendedLifetime(lock) {}
    }

    private static func make(
        fileURL: URL,
        keyManager: any LocalDiagnosticsKeyManaging,
        maximumCiphertextBytes: Int,
        writer: any LocalDiagnosticsAtomicWriting
    ) throws -> EncryptedLocalDiagnosticsRepository {
        guard maximumCiphertextBytes > 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.stateTooLarge(
                maximumBytes: maximumCiphertextBytes
            )
        }
        try secureStorageLocation(fileURL: fileURL)
        let lock = try LocalDiagnosticsAdvisoryFileLock(
            path: fileURL.path + ".lock"
        )
        let key = try keyManager.key()
        guard key.count == 32 else {
            throw LocalDiagnosticsKeyProviderError.malformed
        }
        let generation = try lock.generation()
        let repository = EncryptedLocalDiagnosticsRepository(
            fileURL: fileURL,
            key: key,
            storageGeneration: generation,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: writer
        )
        withExtendedLifetime(lock) {}
        return repository
    }

    private static func secureStorageLocation(fileURL: URL) throws {
        let directory = fileURL.deletingLastPathComponent()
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
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "secure diagnostics directory",
                code: errno
            )
        }
        var directoryStatus = stat()
        guard lstat(directory.path, &directoryStatus) == 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "inspect diagnostics directory",
                code: errno
            )
        }
        guard directoryStatus.st_mode & S_IFMT == S_IFDIR,
              directoryStatus.st_uid == getuid(),
              directoryStatus.st_mode & 0o777 == 0o700 else {
            throw EncryptedLocalDiagnosticsRepositoryError.unsafeStorage
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        var status = stat()
        guard lstat(fileURL.path, &status) == 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "inspect diagnostics file",
                code: errno
            )
        }
        guard status.st_mode & S_IFMT == S_IFREG,
              status.st_uid == getuid() else {
            throw EncryptedLocalDiagnosticsRepositoryError.unsafeStorage
        }
        do {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: fileURL.path
            )
        } catch {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "secure diagnostics file",
                code: errno
            )
        }
    }

    func load() async throws -> LocalDiagnosticsHistory? {
        try loadFromDisk()
    }

    func save(
        _ history: LocalDiagnosticsHistory,
        expectedRevision: Int?
    ) async throws {
        let lock = try LocalDiagnosticsAdvisoryFileLock(path: fileURL.path + ".lock")
        guard try lock.generation() == storageGeneration else {
            throw LocalDiagnosticsRepositoryError.staleGeneration
        }
        try saveWhileLocked(history, expectedRevision: expectedRevision)
        withExtendedLifetime(lock) {}
    }

    func clear() async throws {
        let lock = try LocalDiagnosticsAdvisoryFileLock(path: fileURL.path + ".lock")
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            cacheInitialized = true
            cachedHistory = nil
            cachedCiphertextDigest = nil
            storageGeneration = try lock.rotateGeneration()
        } catch {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "clear diagnostics",
                code: errno
            )
        }
        withExtendedLifetime(lock) {}
    }

    func clearAndDeleteKey(
        _ deleteKey: @Sendable () throws -> Void
    ) async throws {
        let lock = try LocalDiagnosticsAdvisoryFileLock(path: fileURL.path + ".lock")
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            try deleteKey()
            storageGeneration = try lock.rotateGeneration()
            cacheInitialized = true
            cachedHistory = nil
            cachedCiphertextDigest = nil
        } catch {
            _ = try? lock.rotateGeneration()
            throw error
        }
        withExtendedLifetime(lock) {}
    }

    private func saveWhileLocked(
        _ history: LocalDiagnosticsHistory,
        expectedRevision: Int?
    ) throws {
        let current = try loadFromDisk()
        guard current?.revision == expectedRevision else {
            throw LocalDiagnosticsRepositoryError.staleRevision(
                current: current?.revision,
                attempted: expectedRevision
            )
        }
        let proposedRevision: Int
        if let expectedRevision {
            let (next, overflow) = expectedRevision.addingReportingOverflow(1)
            guard !overflow else {
                throw LocalDiagnosticsRepositoryError.invalidRevisionTransition(
                    expected: expectedRevision,
                    proposed: history.revision
                )
            }
            proposedRevision = next
        } else {
            proposedRevision = 0
        }
        guard history.revision == proposedRevision else {
            throw LocalDiagnosticsRepositoryError.invalidRevisionTransition(
                expected: expectedRevision,
                proposed: history.revision
            )
        }

        let ciphertext = try encrypt(history)
        let expectedDigest = Data(SHA256.hash(data: ciphertext))
        try writer.write(ciphertext, to: fileURL)
        guard let persisted = try readCiphertextFromDisk(),
              Data(SHA256.hash(data: persisted)) == expectedDigest else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "verify diagnostics write",
                code: EIO
            )
        }
        cacheInitialized = true
        cachedHistory = history
        cachedCiphertextDigest = expectedDigest
    }

    private func loadFromDisk() throws -> LocalDiagnosticsHistory? {
        guard let ciphertext = try readCiphertextFromDisk() else {
            cacheInitialized = true
            cachedHistory = nil
            cachedCiphertextDigest = nil
            return nil
        }
        let digest = Data(SHA256.hash(data: ciphertext))
        if cacheInitialized, digest == cachedCiphertextDigest {
            return cachedHistory
        }
        let history = try decrypt(ciphertext)
        cacheInitialized = true
        cachedHistory = history
        cachedCiphertextDigest = digest
        return history
    }

    private func readCiphertextFromDisk() throws -> Data? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        var status = stat()
        guard lstat(fileURL.path, &status) == 0 else {
            if errno == ENOENT { return nil }
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "inspect diagnostics",
                code: errno
            )
        }
        guard status.st_mode & S_IFMT == S_IFREG,
              status.st_uid == getuid() else {
            throw EncryptedLocalDiagnosticsRepositoryError.unsafeStorage
        }
        guard status.st_size >= 0,
              status.st_size <= maximumCiphertextBytes else {
            throw EncryptedLocalDiagnosticsRepositoryError.stateTooLarge(
                maximumBytes: maximumCiphertextBytes
            )
        }
        do {
            let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            guard data.count <= maximumCiphertextBytes else {
                throw EncryptedLocalDiagnosticsRepositoryError.stateTooLarge(
                    maximumBytes: maximumCiphertextBytes
                )
            }
            return data
        } catch let error as EncryptedLocalDiagnosticsRepositoryError {
            throw error
        } catch {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "read diagnostics",
                code: errno
            )
        }
    }

    private func encrypt(_ history: LocalDiagnosticsHistory) throws -> Data {
        let plaintext: Data
        do {
            plaintext = try JSONEncoder().encode(history)
        } catch {
            throw EncryptedLocalDiagnosticsRepositoryError.corruptState
        }
        do {
            let authenticatedHeader = Self.header(for: Self.schemaVersion)
            let sealed = try ChaChaPoly.seal(
                plaintext,
                using: encryptionKey,
                authenticating: authenticatedHeader
            )
            let ciphertext = authenticatedHeader + sealed.combined
            guard ciphertext.count <= maximumCiphertextBytes else {
                throw EncryptedLocalDiagnosticsRepositoryError.stateTooLarge(
                    maximumBytes: maximumCiphertextBytes
                )
            }
            return ciphertext
        } catch let error as EncryptedLocalDiagnosticsRepositoryError {
            throw error
        } catch {
            throw EncryptedLocalDiagnosticsRepositoryError.encryptionFailed
        }
    }

    private func decrypt(_ data: Data) throws -> LocalDiagnosticsHistory {
        guard data.count > Self.header.count,
              data.prefix(Self.magic.count) == Self.magic else {
            throw EncryptedLocalDiagnosticsRepositoryError.corruptState
        }
        let versionStart = Self.magic.count
        let version = data[versionStart..<(versionStart + 4)].reduce(0) {
            ($0 << 8) | Int($1)
        }
        guard version == Self.schemaVersion else {
            throw EncryptedLocalDiagnosticsRepositoryError.unsupportedSchema(version)
        }
        let authenticatedHeader = Self.header(for: version)
        let plaintext: Data
        do {
            let box = try ChaChaPoly.SealedBox(
                combined: data.dropFirst(authenticatedHeader.count)
            )
            plaintext = try ChaChaPoly.open(
                box,
                using: encryptionKey,
                authenticating: authenticatedHeader
            )
        } catch {
            throw EncryptedLocalDiagnosticsRepositoryError.decryptionFailed
        }
        do {
            return try JSONDecoder().decode(LocalDiagnosticsHistory.self, from: plaintext)
        } catch {
            throw EncryptedLocalDiagnosticsRepositoryError.corruptState
        }
    }

    private static var header: Data {
        header(for: schemaVersion)
    }

    private static func header(for version: Int) -> Data {
        magic + Data([
            UInt8((version >> 24) & 0xff),
            UInt8((version >> 16) & 0xff),
            UInt8((version >> 8) & 0xff),
            UInt8(version & 0xff),
        ])
    }
}

private final class LocalDiagnosticsAdvisoryFileLock {
    private let descriptor: Int32

    init(path: String) throws {
        let opened = path.withCString {
            Darwin.open(
                $0,
                O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard opened >= 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "open diagnostics lock",
                code: errno
            )
        }
        var status = stat()
        guard Darwin.fstat(opened, &status) == 0,
              status.st_mode & S_IFMT == S_IFREG,
              status.st_uid == getuid() else {
            let code = errno
            Darwin.close(opened)
            throw code == 0
                ? EncryptedLocalDiagnosticsRepositoryError.unsafeStorage
                : EncryptedLocalDiagnosticsRepositoryError.storage(
                    operation: "inspect diagnostics lock",
                    code: code
                )
        }
        guard Darwin.fchmod(opened, S_IRUSR | S_IWUSR) == 0 else {
            let code = errno
            Darwin.close(opened)
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "secure diagnostics lock",
                code: code
            )
        }
        guard prismLocalDiagnosticsFileLock(opened, LOCK_EX) == 0 else {
            let code = errno
            Darwin.close(opened)
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "lock diagnostics",
                code: code
            )
        }
        descriptor = opened
    }

    func generation() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 37)
        let count = Darwin.pread(descriptor, &bytes, bytes.count, 0)
        guard count >= 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "read diagnostics generation",
                code: errno
            )
        }
        if count == 0 { return try rotateGeneration() }
        guard count == 36 else {
            throw EncryptedLocalDiagnosticsRepositoryError.unsafeStorage
        }
        let data = Data(bytes.prefix(36))
        guard let text = String(data: data, encoding: .utf8), UUID(uuidString: text) != nil else {
            throw EncryptedLocalDiagnosticsRepositoryError.unsafeStorage
        }
        return data
    }

    @discardableResult
    func rotateGeneration() throws -> Data {
        let data = Data(UUID().uuidString.utf8)
        guard Darwin.ftruncate(descriptor, 0) == 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "truncate diagnostics generation",
                code: errno
            )
        }
        let written = data.withUnsafeBytes { bytes in
            Darwin.pwrite(descriptor, bytes.baseAddress, bytes.count, 0)
        }
        guard written == data.count, Darwin.fsync(descriptor) == 0 else {
            throw EncryptedLocalDiagnosticsRepositoryError.storage(
                operation: "write diagnostics generation",
                code: errno == 0 ? EIO : errno
            )
        }
        return data
    }

    deinit {
        _ = prismLocalDiagnosticsFileLock(descriptor, LOCK_UN)
        Darwin.close(descriptor)
    }
}
