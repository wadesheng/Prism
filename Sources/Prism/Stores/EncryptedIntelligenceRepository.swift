import CryptoKit
import Darwin
import Foundation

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
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            if let size = (attributes[.size] as? NSNumber)?.intValue,
               size > maximumCiphertextBytes + Self.header.count {
                throw EncryptedIntelligenceRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
            }
            let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            guard data.count <= maximumCiphertextBytes + Self.header.count else {
                throw EncryptedIntelligenceRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
            }
            return try decrypt(data)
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
        let current = try await load()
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
        try writer.write(try encrypt(state), to: fileURL)
        surfacedCorruption = false
    }

    public func resetAfterCorruption() async throws {
        guard surfacedCorruption else { throw EncryptedIntelligenceRepositoryError.resetNotAllowed }
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            surfacedCorruption = false
        } catch {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "remove corrupt intelligence cache", code: errno
            )
        }
    }

    public func clear() async throws {
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            surfacedCorruption = false
        } catch {
            throw EncryptedIntelligenceRepositoryError.storage(
                operation: "clear intelligence cache", code: errno
            )
        }
    }

    private func encrypt(_ state: IntelligenceState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let plaintext: Data
        do { plaintext = try encoder.encode(state) }
        catch { throw EncryptedIntelligenceRepositoryError.corruptState }
        do {
            let sealed = try ChaChaPoly.seal(
                plaintext, using: encryptionKey, authenticating: Self.header
            )
            guard sealed.combined.count <= maximumCiphertextBytes else {
                throw EncryptedIntelligenceRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
            }
            return Self.header + sealed.combined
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
        let plaintext: Data
        do {
            let box = try ChaChaPoly.SealedBox(combined: data.dropFirst(Self.header.count))
            plaintext = try ChaChaPoly.open(box, using: encryptionKey, authenticating: Self.header)
        } catch { throw EncryptedIntelligenceRepositoryError.decryptionFailed }
        do { return try JSONDecoder().decode(IntelligenceState.self, from: plaintext) }
        catch { throw EncryptedIntelligenceRepositoryError.corruptState }
    }

    private static var header: Data {
        magic + Data([0, 0, 0, UInt8(schemaVersion)])
    }
}
