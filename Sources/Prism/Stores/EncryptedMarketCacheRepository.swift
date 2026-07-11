import CryptoKit
import Darwin
import Foundation

public enum EncryptedMarketCacheRepositoryError: Error, Equatable, Sendable {
    case unsupportedSchema(Int)
    case decryptionFailed
    case encryptionFailed
    case corruptState
    case stateTooLarge(maximumBytes: Int)
    case storage(operation: String, code: Int32)
    case resetNotAllowed
}

protocol MarketCacheAtomicWriting: Sendable {
    func write(_ data: Data, to url: URL) throws
}

struct SystemMarketCacheAtomicWriter: MarketCacheAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".market-cache-\(UUID().uuidString).tmp")
        var descriptor = temporary.path.withCString {
            Darwin.open($0, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, S_IRUSR | S_IWUSR)
        }
        guard descriptor >= 0 else {
            throw EncryptedMarketCacheRepositoryError.storage(operation: "create temporary cache", code: errno)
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
                let count = Darwin.write(
                    descriptor,
                    base.advanced(by: written),
                    bytes.count - written
                )
                guard count > 0 else {
                    throw EncryptedMarketCacheRepositoryError.storage(operation: "write temporary cache", code: errno)
                }
                written += count
            }
        }
        guard Darwin.fsync(descriptor) == 0 else {
            throw EncryptedMarketCacheRepositoryError.storage(operation: "sync temporary cache", code: errno)
        }
        guard Darwin.close(descriptor) == 0 else {
            descriptor = -1
            throw EncryptedMarketCacheRepositoryError.storage(operation: "close temporary cache", code: errno)
        }
        descriptor = -1
        let renameResult = temporary.path.withCString { source in
            url.path.withCString { destination in Darwin.rename(source, destination) }
        }
        guard renameResult == 0 else {
            throw EncryptedMarketCacheRepositoryError.storage(operation: "replace market cache", code: errno)
        }
        temporaryExists = false

        let directoryDescriptor = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_CLOEXEC)
        }
        guard directoryDescriptor >= 0 else {
            throw EncryptedMarketCacheRepositoryError.storage(operation: "open cache directory", code: errno)
        }
        defer { Darwin.close(directoryDescriptor) }
        guard Darwin.fsync(directoryDescriptor) == 0 else {
            throw EncryptedMarketCacheRepositoryError.storage(operation: "sync cache directory", code: errno)
        }
    }
}

public actor EncryptedMarketCacheRepository: MarketCacheRepository {
    public static let defaultMaximumCiphertextBytes = 32 * 1_024 * 1_024
    private static let schemaVersion = 1
    private static let magic = Data("PrismMarketCache".utf8)

    private let fileURL: URL
    private let encryptionKey: SymmetricKey
    private let maximumCiphertextBytes: Int
    private let writer: any MarketCacheAtomicWriting
    private var surfacedCorruption = false

    private init(
        fileURL: URL,
        key: Data,
        maximumCiphertextBytes: Int,
        writer: any MarketCacheAtomicWriting
    ) {
        self.fileURL = fileURL
        encryptionKey = SymmetricKey(data: key)
        self.maximumCiphertextBytes = maximumCiphertextBytes
        self.writer = writer
    }

    public static func open(
        fileURL: URL,
        keyProvider: any MarketCacheKeyProvider,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes
    ) async throws -> EncryptedMarketCacheRepository {
        try make(
            fileURL: fileURL,
            keyProvider: keyProvider,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: SystemMarketCacheAtomicWriter()
        )
    }

    static func openForTesting(
        fileURL: URL,
        keyProvider: any MarketCacheKeyProvider,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes,
        writer: any MarketCacheAtomicWriting
    ) throws -> EncryptedMarketCacheRepository {
        try make(
            fileURL: fileURL,
            keyProvider: keyProvider,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: writer
        )
    }

    private static func make(
        fileURL: URL,
        keyProvider: any MarketCacheKeyProvider,
        maximumCiphertextBytes: Int,
        writer: any MarketCacheAtomicWriting
    ) throws -> EncryptedMarketCacheRepository {
        guard maximumCiphertextBytes > 0 else {
            throw EncryptedMarketCacheRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
        }
        let key = try keyProvider.key()
        guard key.count == 32 else { throw MarketCacheKeyProviderError.malformed }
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
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o600],
                    ofItemAtPath: fileURL.path
                )
            }
        } catch {
            throw EncryptedMarketCacheRepositoryError.storage(operation: "secure cache location", code: errno)
        }
        return EncryptedMarketCacheRepository(
            fileURL: fileURL,
            key: key,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: writer
        )
    }

    public func load() async throws -> MarketCacheSnapshot? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            if let size = (attributes[.size] as? NSNumber)?.intValue,
               size > maximumCiphertextBytes + Self.header.count {
                throw EncryptedMarketCacheRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
            }
            let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
            guard data.count <= maximumCiphertextBytes + Self.header.count else {
                throw EncryptedMarketCacheRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
            }
            return try decrypt(data)
        } catch let error as EncryptedMarketCacheRepositoryError {
            if error == .decryptionFailed || error == .corruptState {
                surfacedCorruption = true
            }
            throw error
        } catch {
            throw EncryptedMarketCacheRepositoryError.storage(operation: "read market cache", code: errno)
        }
    }

    public func save(_ snapshot: MarketCacheSnapshot, expectedRevision: Int?) async throws {
        let current = try await load()
        guard current?.revision == expectedRevision else {
            throw MarketCacheRepositoryError.staleRevision(
                current: current?.revision,
                attempted: expectedRevision
            )
        }
        let proposedRevision: Int
        if let expectedRevision {
            let (next, overflow) = expectedRevision.addingReportingOverflow(1)
            guard !overflow else {
                throw MarketCacheRepositoryError.invalidRevisionTransition(
                    expected: expectedRevision,
                    proposed: snapshot.revision
                )
            }
            proposedRevision = next
        } else {
            proposedRevision = 0
        }
        guard snapshot.revision == proposedRevision else {
            throw MarketCacheRepositoryError.invalidRevisionTransition(
                expected: expectedRevision,
                proposed: snapshot.revision
            )
        }

        let encrypted = try encrypt(snapshot)
        try writer.write(encrypted, to: fileURL)
        surfacedCorruption = false
    }

    public func resetAfterCorruption() async throws {
        guard surfacedCorruption else {
            throw EncryptedMarketCacheRepositoryError.resetNotAllowed
        }
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            surfacedCorruption = false
        } catch {
            throw EncryptedMarketCacheRepositoryError.storage(operation: "remove corrupt cache", code: errno)
        }
    }

    private func encrypt(_ snapshot: MarketCacheSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let plaintext: Data
        do {
            plaintext = try encoder.encode(snapshot)
        } catch {
            throw EncryptedMarketCacheRepositoryError.corruptState
        }
        do {
            let sealed = try ChaChaPoly.seal(
                plaintext,
                using: encryptionKey,
                authenticating: Self.header
            )
            guard sealed.combined.count <= maximumCiphertextBytes else {
                throw EncryptedMarketCacheRepositoryError.stateTooLarge(maximumBytes: maximumCiphertextBytes)
            }
            return Self.header + sealed.combined
        } catch let error as EncryptedMarketCacheRepositoryError {
            throw error
        } catch {
            throw EncryptedMarketCacheRepositoryError.encryptionFailed
        }
    }

    private func decrypt(_ data: Data) throws -> MarketCacheSnapshot {
        guard data.count > Self.header.count,
              data.prefix(Self.magic.count) == Self.magic else {
            throw EncryptedMarketCacheRepositoryError.corruptState
        }
        let versionStart = Self.magic.count
        let encodedVersion = data[versionStart..<(versionStart + 4)].reduce(0) {
            ($0 << 8) | Int($1)
        }
        guard encodedVersion == Self.schemaVersion else {
            throw EncryptedMarketCacheRepositoryError.unsupportedSchema(encodedVersion)
        }
        let combined = data.dropFirst(Self.header.count)
        let plaintext: Data
        do {
            let box = try ChaChaPoly.SealedBox(combined: combined)
            plaintext = try ChaChaPoly.open(
                box,
                using: encryptionKey,
                authenticating: Self.header
            )
        } catch {
            throw EncryptedMarketCacheRepositoryError.decryptionFailed
        }
        do {
            return try JSONDecoder().decode(MarketCacheSnapshot.self, from: plaintext)
        } catch {
            throw EncryptedMarketCacheRepositoryError.corruptState
        }
    }

    private static var header: Data {
        magic + Data([0, 0, 0, UInt8(schemaVersion)])
    }
}
