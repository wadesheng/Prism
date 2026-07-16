import CryptoKit
import Darwin
import Foundation

@_silgen_name("flock")
private func prismIntelligenceFileLock(_ descriptor: Int32, _ operation: Int32) -> Int32

public enum EncryptedIntelligenceRepositoryError: Error, Equatable, Sendable {
    case unsupportedSchema(Int)
    case decryptionFailed
    case encryptionFailed
    case corruptState
    case stateTooLarge(maximumBytes: Int)
    case storage(operation: String, code: Int32)
    case resetNotAllowed
}

protocol IntelligenceAtomicWriting: Sendable {
    func write(_ data: Data, to url: URL) throws
}

struct SystemIntelligenceAtomicWriter: IntelligenceAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".intelligence-\(UUID().uuidString).tmp")
        var descriptor = temporary.path.withCString {
            Darwin.open($0, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, S_IRUSR | S_IWUSR)
        }
        guard descriptor >= 0 else {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "create temporary intelligence cache", code: errno
            )
        }
        var temporaryExists = true
        defer {
            if descriptor >= 0 { Darwin.close(descriptor) }
            if temporaryExists { temporary.path.withCString { _ = Darwin.unlink($0) } }
        }
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var written = 0
            while written < bytes.count {
                let count = Darwin.write(descriptor, base.advanced(by: written), bytes.count - written)
                guard count > 0 else {
                    throw EncryptedIntelligenceRepositoryError.storage(
                        operation: "write temporary intelligence cache", code: errno
                    )
                }
                written += count
            }
        }
        guard Darwin.fsync(descriptor) == 0 else {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "sync temporary intelligence cache", code: errno
            )
        }
        guard Darwin.close(descriptor) == 0 else {
            descriptor = -1
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "close temporary intelligence cache", code: errno
            )
        }
        descriptor = -1
        let renameResult = temporary.path.withCString { source in
            url.path.withCString { destination in Darwin.rename(source, destination) }
        }
        guard renameResult == 0 else {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "replace intelligence cache", code: errno
            )
        }
        temporaryExists = false
        let directoryDescriptor = directory.path.withCString { Darwin.open($0, O_RDONLY | O_CLOEXEC) }
        guard directoryDescriptor >= 0 else {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "open intelligence cache directory", code: errno
            )
        }
        defer { Darwin.close(directoryDescriptor) }
        guard Darwin.fsync(directoryDescriptor) == 0 else {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "sync intelligence cache directory", code: errno
            )
        }
    }
}

public actor EncryptedIntelligenceRepository: IntelligenceRepository {
    public static let defaultMaximumCiphertextBytes = 32 * 1_024 * 1_024
    private static let schemaVersion = 1
    private static let magic = Data("PrismIntelligence".utf8)

    private let fileURL: URL
    private let encryptionKey: SymmetricKey
    private let maximumCiphertextBytes: Int
    private let writer: any IntelligenceAtomicWriting
    private var surfacedCorruption = false
    private var cacheInitialized = false
    private var cachedState: IntelligenceState?
    private var cachedCiphertextDigest: Data?

    private init(
        fileURL: URL,
        key: Data,
        maximumCiphertextBytes: Int,
        writer: any IntelligenceAtomicWriting
    ) {
        self.fileURL = fileURL
        encryptionKey = SymmetricKey(data: key)
        self.maximumCiphertextBytes = maximumCiphertextBytes
        self.writer = writer
    }

    public static func open(
        fileURL: URL,
        keyProvider: any IntelligenceCacheKeyProvider,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes
    ) async throws -> EncryptedIntelligenceRepository {
        try make(
            fileURL: fileURL,
            keyProvider: keyProvider,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: SystemIntelligenceAtomicWriter()
        )
    }

    static func openForTesting(
        fileURL: URL,
        keyProvider: any IntelligenceCacheKeyProvider,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes,
        writer: any IntelligenceAtomicWriting
    ) throws -> EncryptedIntelligenceRepository {
        try make(
            fileURL: fileURL,
            keyProvider: keyProvider,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: writer
        )
    }

    private static func make(
        fileURL: URL,
        keyProvider: any IntelligenceCacheKeyProvider,
        maximumCiphertextBytes: Int,
        writer: any IntelligenceAtomicWriting
    ) throws -> EncryptedIntelligenceRepository {
        guard maximumCiphertextBytes > 0 else {
            throw EncryptedIntelligenceRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
        }
        let key = try keyProvider.key()
        guard key.count == 32 else { throw IntelligenceCacheKeyProviderError.malformed }
        let directory = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            }
        } catch {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "secure intelligence cache location", code: errno
            )
        }
        return EncryptedIntelligenceRepository(
            fileURL: fileURL,
            key: key,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: writer
        )
    }

    public func load() async throws -> IntelligenceState? {
        try loadFromDisk()
    }

    private func loadFromDisk() throws -> IntelligenceState? {
        do {
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                cacheInitialized = true
                cachedState = nil
                cachedCiphertextDigest = nil
                return nil
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            if let size = (attributes[.size] as? NSNumber)?.intValue,
               size > maximumCiphertextBytes + Self.header.count {
                throw EncryptedIntelligenceRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
            }
            let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            guard data.count <= maximumCiphertextBytes + Self.header.count else {
                throw EncryptedIntelligenceRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
            }
            let ciphertextDigest = Data(SHA256.hash(data: data))
            if cacheInitialized, ciphertextDigest == cachedCiphertextDigest {
                return cachedState
            }
            let state = try decrypt(data)
            cacheInitialized = true
            cachedState = state
            cachedCiphertextDigest = ciphertextDigest
            return state
        } catch let error as EncryptedIntelligenceRepositoryError {
            if error == .decryptionFailed || error == .corruptState { surfacedCorruption = true }
            throw error
        } catch {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "read intelligence cache", code: errno
            )
        }
    }

    public func save(_ state: IntelligenceState, expectedRevision: Int?) async throws {
        let lock = try IntelligenceAdvisoryFileLock(path: fileURL.path + ".lock")
        try withExtendedLifetime(lock) {
            try saveWhileLocked(state, expectedRevision: expectedRevision)
        }
    }

    private func saveWhileLocked(_ state: IntelligenceState, expectedRevision: Int?) throws {
        let current = try loadFromDisk()
        guard current?.revision == expectedRevision else {
            throw IntelligenceRepositoryError.staleRevision(
                current: current?.revision, attempted: expectedRevision
            )
        }
        let proposed: Int
        if let expectedRevision {
            let (next, overflow) = expectedRevision.addingReportingOverflow(1)
            guard !overflow else {
                throw IntelligenceRepositoryError.invalidRevisionTransition(
                    expected: expectedRevision, proposed: state.revision
                )
            }
            proposed = next
        } else { proposed = 0 }
        guard state.revision == proposed else {
            throw IntelligenceRepositoryError.invalidRevisionTransition(
                expected: expectedRevision, proposed: state.revision
            )
        }
        let ciphertext = try encrypt(state)
        try writer.write(ciphertext, to: fileURL)
        surfacedCorruption = false
        cacheInitialized = true
        cachedState = state
        cachedCiphertextDigest = Data(SHA256.hash(data: ciphertext))
    }

    public func resetAfterCorruption() async throws {
        guard surfacedCorruption else { throw EncryptedIntelligenceRepositoryError.resetNotAllowed }
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            surfacedCorruption = false
            cacheInitialized = true
            cachedState = nil
            cachedCiphertextDigest = nil
        } catch {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "remove corrupt intelligence cache", code: errno
            )
        }
    }

    public func clear() async throws {
        let lock = try IntelligenceAdvisoryFileLock(path: fileURL.path + ".lock")
        try withExtendedLifetime(lock) {
            try clearWhileLocked()
        }
    }

    private func clearWhileLocked() throws {
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            surfacedCorruption = false
            cacheInitialized = true
            cachedState = nil
            cachedCiphertextDigest = nil
        } catch {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "clear intelligence cache", code: errno
            )
        }
    }

    private func encrypt(_ state: IntelligenceState) throws -> Data {
        let encoder = JSONEncoder()
        let plaintext: Data
        do { plaintext = try encoder.encode(state) }
        catch { throw EncryptedIntelligenceRepositoryError.corruptState }
        do {
            let sealed = try ChaChaPoly.seal(
                plaintext,
                using: encryptionKey,
                authenticating: Self.header(for: Self.schemaVersion)
            )
            guard sealed.combined.count <= maximumCiphertextBytes else {
                throw EncryptedIntelligenceRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
            }
            return Self.header(for: Self.schemaVersion) + sealed.combined
        } catch let error as EncryptedIntelligenceRepositoryError { throw error }
        catch { throw EncryptedIntelligenceRepositoryError.encryptionFailed }
    }

    private func decrypt(_ data: Data) throws -> IntelligenceState {
        guard data.count > Self.header.count,
              data.prefix(Self.magic.count) == Self.magic else {
            throw EncryptedIntelligenceRepositoryError.corruptState
        }
        let versionStart = Self.magic.count
        let version = data[versionStart..<(versionStart + 4)].reduce(0) { ($0 << 8) | Int($1) }
        guard version == Self.schemaVersion else {
            throw EncryptedIntelligenceRepositoryError.unsupportedSchema(version)
        }
        let authenticatedHeader = Self.header(for: version)
        let plaintext: Data
        do {
            let box = try ChaChaPoly.SealedBox(combined: data.dropFirst(authenticatedHeader.count))
            plaintext = try ChaChaPoly.open(
                box,
                using: encryptionKey,
                authenticating: authenticatedHeader
            )
        } catch { throw EncryptedIntelligenceRepositoryError.decryptionFailed }
        do {
            return try JSONDecoder().decode(IntelligenceState.self, from: plaintext)
        }
        catch { throw EncryptedIntelligenceRepositoryError.corruptState }
    }

    private static var header: Data {
        header(for: schemaVersion)
    }

    private static func header(for version: Int) -> Data {
        magic + Data([
            UInt8((version >> 24) & 0xff),
            UInt8((version >> 16) & 0xff),
            UInt8((version >> 8) & 0xff),
            UInt8(version & 0xff)
        ])
    }
}

private final class IntelligenceAdvisoryFileLock {
    private let descriptor: Int32

    init(path: String) throws {
        let opened = path.withCString { pointer in
            Darwin.open(pointer, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        }
        guard opened >= 0 else {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "open intelligence cache lock", code: errno
            )
        }
        guard Darwin.fchmod(opened, S_IRUSR | S_IWUSR) == 0 else {
            let code = errno
            Darwin.close(opened)
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "secure intelligence cache lock", code: code
            )
        }
        while prismIntelligenceFileLock(opened, LOCK_EX) != 0 {
            guard errno == EINTR else {
                let code = errno
                Darwin.close(opened)
                throw EncryptedIntelligenceRepositoryError.storage(
                    operation: "acquire intelligence cache lock", code: code
                )
            }
        }
        descriptor = opened
    }

    deinit {
        _ = prismIntelligenceFileLock(descriptor, LOCK_UN)
        Darwin.close(descriptor)
    }
}
