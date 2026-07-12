import CryptoKit
import Darwin
import Foundation

@_silgen_name("flock")
private func prismAdvisorReportFileLock(_ descriptor: Int32, _ operation: Int32) -> Int32

public enum EncryptedLatestAdvisorReportRepositoryError: Error, Equatable, Sendable {
    case unsupportedSchema(Int)
    case decryptionFailed
    case encryptionFailed
    case corruptState
    case stateTooLarge(maximumBytes: Int)
    case insecurePermissions
    case unsafeStorage
    case conflict
    case writeVerificationFailed
    case lockTimeout
    case uncertainState
    case replayDetected
    case storage(operation: String, code: Int32)
}

struct AdvisorReportLockPolicy: Sendable {
    static let standard = AdvisorReportLockPolicy(maximumAttempts: 500, retryMicroseconds: 10_000)
    let maximumAttempts: Int
    let retryMicroseconds: useconds_t
    init(maximumAttempts: Int, retryMicroseconds: useconds_t) {
        self.maximumAttempts = max(1, maximumAttempts)
        self.retryMicroseconds = retryMicroseconds
    }
}

private struct EncryptedAdvisorReportPayload: Codable, Equatable, Sendable {
    let generation: Int
    let report: StoredLatestAdvisorReport?

    init(generation: Int, report: StoredLatestAdvisorReport?) throws {
        guard generation > 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.corruptState
        }
        self.generation = generation
        self.report = report
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case generation, report }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(generation, forKey: .generation)
        if let report {
            try values.encode(report, forKey: .report)
        } else {
            try values.encodeNil(forKey: .report)
        }
    }

    init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: AdvisorReportPayloadCodingKey.self)
        guard Set(keys.allKeys.map(\.stringValue)) == Set(CodingKeys.allCases.map(\.rawValue)) else {
            throw EncryptedLatestAdvisorReportRepositoryError.corruptState
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            generation: values.decode(Int.self, forKey: .generation),
            report: values.decodeIfPresent(StoredLatestAdvisorReport.self, forKey: .report)
        )
    }
}

private struct AdvisorReportPayloadCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?
    init?(stringValue: String) { self.stringValue = stringValue; intValue = nil }
    init?(intValue: Int) { stringValue = String(intValue); self.intValue = intValue }
}

private struct AdvisorReportRepositoryToken: Equatable, Sendable {
    let generation: Int
    let ciphertextDigest: Data?

    static let missing = AdvisorReportRepositoryToken(generation: 0, ciphertextDigest: nil)
}

private struct AuthenticatedAdvisorReportState: Sendable {
    let payload: EncryptedAdvisorReportPayload?
    let token: AdvisorReportRepositoryToken
    let ciphertext: Data?
}

protocol AdvisorReportAtomicWriting: Sendable {
    func write(_ data: Data, to url: URL) throws
}

struct SystemAdvisorReportAtomicWriter: AdvisorReportAtomicWriting {
    func write(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appending(
            path: ".advisor-report-\(UUID().uuidString).tmp"
        )
        var descriptor = temporary.path.withCString {
            Darwin.open(
                $0,
                O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard descriptor >= 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "create temporary advisor report",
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
        guard Darwin.fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "secure temporary advisor report",
                code: errno
            )
        }
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(
                    descriptor,
                    base.advanced(by: offset),
                    bytes.count - offset
                )
                if count > 0 {
                    offset += count
                } else if count == 0 {
                    throw EncryptedLatestAdvisorReportRepositoryError.storage(
                        operation: "write temporary advisor report",
                        code: EIO
                    )
                } else if errno != EINTR {
                    throw EncryptedLatestAdvisorReportRepositoryError.storage(
                        operation: "write temporary advisor report",
                        code: errno
                    )
                }
            }
        }
        guard Darwin.fsync(descriptor) == 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "sync temporary advisor report",
                code: errno
            )
        }
        guard Darwin.close(descriptor) == 0 else {
            descriptor = -1
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "close temporary advisor report",
                code: errno
            )
        }
        descriptor = -1
        let result = temporary.path.withCString { source in
            url.path.withCString { destination in Darwin.rename(source, destination) }
        }
        guard result == 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "replace advisor report",
                code: errno
            )
        }
        temporaryExists = false
        let directoryDescriptor = directory.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard directoryDescriptor >= 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "open advisor report directory",
                code: errno
            )
        }
        defer { Darwin.close(directoryDescriptor) }
        guard Darwin.fsync(directoryDescriptor) == 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "sync advisor report directory",
                code: errno
            )
        }
    }
}

public actor EncryptedLatestAdvisorReportRepository: LatestAdvisorReportRepository {
    public static let fileName = "advisor-latest.enc"
    public static let defaultMaximumCiphertextBytes = 512 * 1_024

    private static let schemaVersion = 1
    private static let magic = Data("PrismAdvisorReport".utf8)

    private let storageDirectory: URL
    private let fileURL: URL
    private let encryptionKey: SymmetricKey
    private let maximumCiphertextBytes: Int
    private let writer: any AdvisorReportAtomicWriting
    private let lockPolicy: AdvisorReportLockPolicy
    private let epochAnchor: any AdvisorReportEpochAnchor
    private var observedToken = AdvisorReportRepositoryToken.missing

    private init(
        storageDirectory: URL,
        key: Data,
        maximumCiphertextBytes: Int,
        writer: any AdvisorReportAtomicWriting,
        lockPolicy: AdvisorReportLockPolicy,
        epochAnchor: any AdvisorReportEpochAnchor
    ) {
        self.storageDirectory = storageDirectory
        fileURL = storageDirectory.appending(path: Self.fileName)
        encryptionKey = SymmetricKey(data: key)
        self.maximumCiphertextBytes = maximumCiphertextBytes
        self.writer = writer
        self.lockPolicy = lockPolicy
        self.epochAnchor = epochAnchor
    }

    public static func open(
        storageDirectory: URL,
        keyProvider: any AdvisorReportKeyProvider,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes
    ) async throws -> EncryptedLatestAdvisorReportRepository {
        try await open(
            storageDirectory: storageDirectory,
            keyProvider: keyProvider,
            epochAnchor: KeychainAdvisorReportEpochAnchor(),
            maximumCiphertextBytes: maximumCiphertextBytes
        )
    }

    static func open(
        storageDirectory: URL,
        keyProvider: any AdvisorReportKeyProvider,
        epochAnchor: any AdvisorReportEpochAnchor,
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes
    ) async throws -> EncryptedLatestAdvisorReportRepository {
        let repository = try make(
            storageDirectory: storageDirectory,
            keyProvider: keyProvider,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: SystemAdvisorReportAtomicWriter(),
            lockPolicy: .standard,
            epochAnchor: epochAnchor
        )
        try await repository.initializeObservedToken()
        return repository
    }

    static func openForTesting(
        storageDirectory: URL,
        keyProvider: any AdvisorReportKeyProvider,
        epochAnchor: any AdvisorReportEpochAnchor = InMemoryAdvisorReportEpochAnchor(),
        maximumCiphertextBytes: Int = defaultMaximumCiphertextBytes,
        writer: any AdvisorReportAtomicWriting,
        lockPolicy: AdvisorReportLockPolicy = .standard
    ) async throws -> EncryptedLatestAdvisorReportRepository {
        let repository = try make(
            storageDirectory: storageDirectory,
            keyProvider: keyProvider,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: writer,
            lockPolicy: lockPolicy,
            epochAnchor: epochAnchor
        )
        try await repository.initializeObservedToken()
        return repository
    }

    private static func make(
        storageDirectory: URL,
        keyProvider: any AdvisorReportKeyProvider,
        maximumCiphertextBytes: Int,
        writer: any AdvisorReportAtomicWriting,
        lockPolicy: AdvisorReportLockPolicy,
        epochAnchor: any AdvisorReportEpochAnchor
    ) throws -> EncryptedLatestAdvisorReportRepository {
        guard maximumCiphertextBytes > 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.stateTooLarge(
                maximumBytes: maximumCiphertextBytes
            )
        }
        try secureDirectory(storageDirectory)
        let reportURL = storageDirectory.appending(path: fileName)
        try validateExistingRegularFile(reportURL, allowMissing: true)
        let key = try keyProvider.key()
        guard key.count == 32 else { throw AdvisorReportKeyProviderError.malformed }
        return EncryptedLatestAdvisorReportRepository(
            storageDirectory: storageDirectory,
            key: key,
            maximumCiphertextBytes: maximumCiphertextBytes,
            writer: writer,
            lockPolicy: lockPolicy,
            epochAnchor: epochAnchor
        )
    }

    public func load() async throws -> StoredLatestAdvisorReport? {
        try Task.checkCancellation()
        let lock = try AdvisorReportAdvisoryFileLock(
            path: storageDirectory.appending(path: ".advisor-latest.lock").path,
            policy: lockPolicy
        )
        return try withExtendedLifetime(lock) {
            let state = try reconcileEpochAnchor()
            try Task.checkCancellation()
            observedToken = state.token
            return state.payload?.report
        }
    }

    public func save(_ report: AdvisorReport) async throws {
        try Task.checkCancellation()
        let stored = try StoredLatestAdvisorReport(report: report)
        let expectedToken = observedToken
        let lock = try AdvisorReportAdvisoryFileLock(
            path: storageDirectory.appending(path: ".advisor-latest.lock").path,
            policy: lockPolicy
        )
        try withExtendedLifetime(lock) {
            try Task.checkCancellation()
            let current = try reconcileEpochAnchor()
            guard current.token == expectedToken else {
                throw EncryptedLatestAdvisorReportRepositoryError.conflict
            }
            let payload = try EncryptedAdvisorReportPayload(
                generation: try Self.nextGeneration(after: current.token.generation),
                report: stored
            )
            observedToken = try publishAndVerify(
                payload,
                previousToken: current.token,
                previousCiphertext: current.ciphertext
            )
        }
    }

    public func clear() async throws {
        try Task.checkCancellation()
        let lock = try AdvisorReportAdvisoryFileLock(
            path: storageDirectory.appending(path: ".advisor-latest.lock").path,
            policy: lockPolicy
        )
        try withExtendedLifetime(lock) {
            try Task.checkCancellation()
            let current = try reconcileEpochAnchor()
            if current.payload?.report == nil, current.payload != nil {
                observedToken = current.token
                return
            }
            let tombstone = try EncryptedAdvisorReportPayload(
                generation: try Self.nextGeneration(after: current.token.generation),
                report: nil
            )
            observedToken = try publishAndVerify(
                tombstone,
                previousToken: current.token,
                previousCiphertext: current.ciphertext
            )
        }
    }

    private func initializeObservedToken() throws {
        let lock = try AdvisorReportAdvisoryFileLock(
            path: storageDirectory.appending(path: ".advisor-latest.lock").path,
            policy: lockPolicy
        )
        try withExtendedLifetime(lock) {
            observedToken = try reconcileEpochAnchor().token
        }
    }

    private func publishAndVerify(
        _ payload: EncryptedAdvisorReportPayload,
        previousToken: AdvisorReportRepositoryToken,
        previousCiphertext: Data?
    ) throws -> AdvisorReportRepositoryToken {
        let encrypted = try encrypt(payload)
        let pendingToken = try AdvisorReportEpochToken(
            generation: payload.generation,
            ciphertextDigest: Data(SHA256.hash(data: encrypted))
        )
        let previousEpochToken = try Self.epochToken(from: previousToken)
        try Task.checkCancellation()
        try Self.validateExistingRegularFile(fileURL, allowMissing: true)
        let backupURL = storageDirectory.appending(path: "advisor-latest.previous.enc")
        if let previousCiphertext {
            try SystemAdvisorReportAtomicWriter().write(previousCiphertext, to: backupURL)
        } else {
            try Self.removeRegularFileIfPresent(backupURL)
        }
        do {
            try epochAnchor.store(try AdvisorReportEpochState(
                current: previousEpochToken,
                previous: nil,
                commitPhase: .pending,
                pending: pendingToken
            ))
        } catch {
            try? Self.removeRegularFileIfPresent(backupURL)
            throw error
        }
        do {
            try writer.write(encrypted, to: fileURL)
            let written = try readCiphertext().unwrapOrThrowCorrupt()
            guard written == encrypted else {
                throw EncryptedLatestAdvisorReportRepositoryError.writeVerificationFailed
            }
            let verified = try decrypt(written)
            guard verified == payload else {
                throw EncryptedLatestAdvisorReportRepositoryError.writeVerificationFailed
            }
            try epochAnchor.store(try AdvisorReportEpochState(
                current: pendingToken,
                previous: previousEpochToken,
                commitPhase: .stable,
                pending: nil
            ))
            try Self.removeRegularFileIfPresent(backupURL)
            return AdvisorReportRepositoryToken(
                generation: payload.generation,
                ciphertextDigest: Data(SHA256.hash(data: written))
            )
        } catch {
            let original = error
            do {
                try rollback(previousCiphertext: previousCiphertext, backupURL: backupURL)
                try epochAnchor.store(try AdvisorReportEpochState(
                    current: previousEpochToken,
                    previous: nil,
                    commitPhase: .stable,
                    pending: nil
                ))
            } catch {
                throw EncryptedLatestAdvisorReportRepositoryError.uncertainState
            }
            if let typed = original as? EncryptedLatestAdvisorReportRepositoryError {
                throw typed
            }
            throw EncryptedLatestAdvisorReportRepositoryError.writeVerificationFailed
        }
    }

    private func rollback(previousCiphertext: Data?, backupURL: URL) throws {
        if let previousCiphertext {
            let backup = try Self.readSecureFile(
                backupURL,
                maximumBytes: maximumCiphertextBytes + Self.header.count
            ).unwrapOrThrowCorrupt()
            guard backup == previousCiphertext else {
                throw EncryptedLatestAdvisorReportRepositoryError.uncertainState
            }
            try SystemAdvisorReportAtomicWriter().write(backup, to: fileURL)
            let restored = try readCiphertext().unwrapOrThrowCorrupt()
            guard restored == previousCiphertext else {
                throw EncryptedLatestAdvisorReportRepositoryError.uncertainState
            }
            _ = try decrypt(restored)
        } else {
            try Self.removeRegularFileIfPresent(fileURL)
        }
        try Self.removeRegularFileIfPresent(backupURL)
    }

    private func authenticatedStateFromDisk() throws -> AuthenticatedAdvisorReportState {
        guard let data = try readCiphertext() else {
            return AuthenticatedAdvisorReportState(payload: nil, token: .missing, ciphertext: nil)
        }
        let payload = try decrypt(data)
        return AuthenticatedAdvisorReportState(
            payload: payload,
            token: AdvisorReportRepositoryToken(
                generation: payload.generation,
                ciphertextDigest: Data(SHA256.hash(data: data))
            ),
            ciphertext: data
        )
    }

    private func reconcileEpochAnchor() throws -> AuthenticatedAdvisorReportState {
        let anchor = try epochAnchor.load()
        let disk: AuthenticatedAdvisorReportState
        do {
            disk = try authenticatedStateFromDisk()
        } catch {
            guard let anchor, anchor.commitPhase == .pending else { throw error }
            return try recoverInterruptedPublish(anchor)
        }
        guard let anchor else {
            guard disk.token == .missing else {
                throw EncryptedLatestAdvisorReportRepositoryError.replayDetected
            }
            let initial = try AdvisorReportEpochState(
                current: nil, previous: nil, commitPhase: .stable, pending: nil
            )
            try epochAnchor.store(initial)
            return disk
        }
        switch anchor.commitPhase {
        case .stable:
            guard Self.matches(disk.token, anchor.current) else {
                throw EncryptedLatestAdvisorReportRepositoryError.replayDetected
            }
            let backupURL = storageDirectory.appending(path: "advisor-latest.previous.enc")
            try Self.removeRegularFileIfPresent(backupURL)
            return disk
        case .pending:
            guard let pending = anchor.pending else {
                throw EncryptedLatestAdvisorReportRepositoryError.uncertainState
            }
            if Self.matches(disk.token, pending) {
                try epochAnchor.store(try AdvisorReportEpochState(
                    current: pending,
                    previous: anchor.current,
                    commitPhase: .stable,
                    pending: nil
                ))
                try Self.removeRegularFileIfPresent(
                    storageDirectory.appending(path: "advisor-latest.previous.enc")
                )
                return disk
            }
            if Self.matches(disk.token, anchor.current) {
                try epochAnchor.store(try AdvisorReportEpochState(
                    current: anchor.current,
                    previous: nil,
                    commitPhase: .stable,
                    pending: nil
                ))
                try Self.removeRegularFileIfPresent(
                    storageDirectory.appending(path: "advisor-latest.previous.enc")
                )
                return disk
            }
            throw EncryptedLatestAdvisorReportRepositoryError.uncertainState
        }
    }

    private func recoverInterruptedPublish(
        _ anchor: AdvisorReportEpochState
    ) throws -> AuthenticatedAdvisorReportState {
        let backupURL = storageDirectory.appending(path: "advisor-latest.previous.enc")
        if let current = anchor.current {
            let backup = try Self.readSecureFile(
                backupURL,
                maximumBytes: maximumCiphertextBytes + Self.header.count
            ).unwrapOrThrowCorrupt()
            let payload = try decrypt(backup)
            let recovered = AuthenticatedAdvisorReportState(
                payload: payload,
                token: AdvisorReportRepositoryToken(
                    generation: payload.generation,
                    ciphertextDigest: Data(SHA256.hash(data: backup))
                ),
                ciphertext: backup
            )
            guard Self.matches(recovered.token, current) else {
                throw EncryptedLatestAdvisorReportRepositoryError.uncertainState
            }
            try SystemAdvisorReportAtomicWriter().write(backup, to: fileURL)
            try epochAnchor.store(try AdvisorReportEpochState(
                current: current,
                previous: nil,
                commitPhase: .stable,
                pending: nil
            ))
            try Self.removeRegularFileIfPresent(backupURL)
            return recovered
        }
        try Self.removeRegularFileIfPresent(fileURL)
        try Self.removeRegularFileIfPresent(backupURL)
        try epochAnchor.store(try AdvisorReportEpochState(
            current: nil,
            previous: nil,
            commitPhase: .stable,
            pending: nil
        ))
        return AuthenticatedAdvisorReportState(payload: nil, token: .missing, ciphertext: nil)
    }

    private static func matches(
        _ token: AdvisorReportRepositoryToken,
        _ epoch: AdvisorReportEpochToken?
    ) -> Bool {
        guard let epoch else { return token == .missing }
        return token.generation == epoch.generation
            && token.ciphertextDigest == epoch.ciphertextDigest
    }

    private static func epochToken(
        from token: AdvisorReportRepositoryToken
    ) throws -> AdvisorReportEpochToken? {
        guard token != .missing else { return nil }
        guard let digest = token.ciphertextDigest else {
            throw EncryptedLatestAdvisorReportRepositoryError.corruptState
        }
        return try AdvisorReportEpochToken(
            generation: token.generation,
            ciphertextDigest: digest
        )
    }

    private func encrypt(_ payload: EncryptedAdvisorReportPayload) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let plaintext: Data
        do {
            plaintext = try encoder.encode(payload)
        } catch {
            throw EncryptedLatestAdvisorReportRepositoryError.corruptState
        }
        do {
            let header = Self.header(for: Self.schemaVersion)
            let sealed = try ChaChaPoly.seal(
                plaintext,
                using: encryptionKey,
                authenticating: header
            )
            guard sealed.combined.count <= maximumCiphertextBytes else {
                throw EncryptedLatestAdvisorReportRepositoryError.stateTooLarge(
                    maximumBytes: maximumCiphertextBytes
                )
            }
            return header + sealed.combined
        } catch let error as EncryptedLatestAdvisorReportRepositoryError {
            throw error
        } catch {
            throw EncryptedLatestAdvisorReportRepositoryError.encryptionFailed
        }
    }

    private func decrypt(_ data: Data) throws -> EncryptedAdvisorReportPayload {
        guard data.count > Self.header.count,
              data.prefix(Self.magic.count) == Self.magic else {
            throw EncryptedLatestAdvisorReportRepositoryError.corruptState
        }
        let start = Self.magic.count
        let version = data[start..<(start + 4)].reduce(0) { ($0 << 8) | Int($1) }
        guard version == Self.schemaVersion else {
            throw EncryptedLatestAdvisorReportRepositoryError.unsupportedSchema(version)
        }
        let header = Self.header(for: version)
        let plaintext: Data
        do {
            let box = try ChaChaPoly.SealedBox(combined: data.dropFirst(header.count))
            plaintext = try ChaChaPoly.open(
                box,
                using: encryptionKey,
                authenticating: header
            )
        } catch {
            throw EncryptedLatestAdvisorReportRepositoryError.decryptionFailed
        }
        do {
            return try JSONDecoder().decode(EncryptedAdvisorReportPayload.self, from: plaintext)
        } catch {
            throw EncryptedLatestAdvisorReportRepositoryError.corruptState
        }
    }

    private func readCiphertext() throws -> Data? {
        let descriptor = fileURL.path.withCString {
            Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            if errno == ELOOP {
                throw EncryptedLatestAdvisorReportRepositoryError.unsafeStorage
            }
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "open advisor report",
                code: errno
            )
        }
        defer { Darwin.close(descriptor) }
        let status = try Self.validatedStatus(
            descriptor: descriptor,
            operation: "inspect advisor report"
        )
        let maximumFileBytes = maximumCiphertextBytes + Self.header.count
        guard status.st_size >= 0, status.st_size <= maximumFileBytes else {
            throw EncryptedLatestAdvisorReportRepositoryError.stateTooLarge(
                maximumBytes: maximumCiphertextBytes
            )
        }
        var data = Data(count: Int(status.st_size))
        try data.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.read(
                    descriptor,
                    base.advanced(by: offset),
                    bytes.count - offset
                )
                if count > 0 {
                    offset += count
                } else if count == 0 {
                    throw EncryptedLatestAdvisorReportRepositoryError.corruptState
                } else if errno != EINTR {
                    throw EncryptedLatestAdvisorReportRepositoryError.storage(
                        operation: "read advisor report",
                        code: errno
                    )
                }
            }
        }
        return data
    }

    private static var header: Data { header(for: schemaVersion) }

    private static func nextGeneration(after current: Int) throws -> Int {
        let (next, overflow) = current.addingReportingOverflow(1)
        guard !overflow, next > 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.corruptState
        }
        return next
    }

    private static func header(for version: Int) -> Data {
        magic + Data([
            UInt8((version >> 24) & 0xff),
            UInt8((version >> 16) & 0xff),
            UInt8((version >> 8) & 0xff),
            UInt8(version & 0xff)
        ])
    }

    private static func secureDirectory(_ url: URL) throws {
        if url.path.withCString({ Darwin.mkdir($0, S_IRWXU) }) != 0, errno != EEXIST {
            do {
                try FileManager.default.createDirectory(
                    at: url,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            } catch {
                throw EncryptedLatestAdvisorReportRepositoryError.storage(
                    operation: "create advisor report directory",
                    code: errno
                )
            }
        }
        var status = stat()
        guard url.path.withCString({ Darwin.lstat($0, &status) }) == 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "inspect advisor report directory",
                code: errno
            )
        }
        guard status.st_mode & S_IFMT == S_IFDIR, status.st_uid == getuid() else {
            throw EncryptedLatestAdvisorReportRepositoryError.unsafeStorage
        }
        guard status.st_mode & 0o777 == 0o700 else {
            throw EncryptedLatestAdvisorReportRepositoryError.insecurePermissions
        }
    }

    private static func validateExistingRegularFile(_ url: URL, allowMissing: Bool) throws {
        var status = stat()
        guard url.path.withCString({ Darwin.lstat($0, &status) }) == 0 else {
            if allowMissing, errno == ENOENT { return }
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "inspect advisor report file",
                code: errno
            )
        }
        guard status.st_mode & S_IFMT == S_IFREG, status.st_uid == getuid() else {
            throw EncryptedLatestAdvisorReportRepositoryError.unsafeStorage
        }
        guard status.st_mode & 0o777 == 0o600 else {
            throw EncryptedLatestAdvisorReportRepositoryError.insecurePermissions
        }
    }

    private static func validatedStatus(
        descriptor: Int32,
        operation: String
    ) throws -> stat {
        var status = stat()
        guard Darwin.fstat(descriptor, &status) == 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: operation,
                code: errno
            )
        }
        guard status.st_mode & S_IFMT == S_IFREG, status.st_uid == getuid() else {
            throw EncryptedLatestAdvisorReportRepositoryError.unsafeStorage
        }
        guard status.st_mode & 0o777 == 0o600 else {
            throw EncryptedLatestAdvisorReportRepositoryError.insecurePermissions
        }
        return status
    }

    private static func syncDirectory(_ url: URL) throws {
        let descriptor = url.path.withCString {
            Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard descriptor >= 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "open advisor report directory",
                code: errno
            )
        }
        defer { Darwin.close(descriptor) }
        guard Darwin.fsync(descriptor) == 0 else {
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "sync advisor report directory",
                code: errno
            )
        }
    }

    private static func removeRegularFileIfPresent(_ url: URL) throws {
        try validateExistingRegularFile(url, allowMissing: true)
        guard url.path.withCString({ Darwin.unlink($0) }) == 0 else {
            if errno == ENOENT { return }
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "remove advisor report transaction file", code: errno
            )
        }
        try syncDirectory(url.deletingLastPathComponent())
    }

    private static func readSecureFile(_ url: URL, maximumBytes: Int) throws -> Data? {
        let descriptor = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) }
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            if errno == ELOOP { throw EncryptedLatestAdvisorReportRepositoryError.unsafeStorage }
            throw EncryptedLatestAdvisorReportRepositoryError.storage(operation: "open transaction file", code: errno)
        }
        defer { Darwin.close(descriptor) }
        let status = try validatedStatus(descriptor: descriptor, operation: "inspect transaction file")
        guard status.st_size >= 0, status.st_size <= maximumBytes else {
            throw EncryptedLatestAdvisorReportRepositoryError.stateTooLarge(maximumBytes: maximumBytes)
        }
        var data = Data(count: Int(status.st_size))
        try data.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.read(descriptor, base.advanced(by: offset), bytes.count - offset)
                if count > 0 { offset += count }
                else if count == 0 { throw EncryptedLatestAdvisorReportRepositoryError.corruptState }
                else if errno != EINTR { throw EncryptedLatestAdvisorReportRepositoryError.storage(operation: "read transaction file", code: errno) }
            }
        }
        return data
    }
}

private extension Optional where Wrapped == Data {
    func unwrapOrThrowCorrupt() throws -> Data {
        guard let self else {
            throw EncryptedLatestAdvisorReportRepositoryError.corruptState
        }
        return self
    }
}

private final class AdvisorReportAdvisoryFileLock {
    private let descriptor: Int32

    init(path: String, policy: AdvisorReportLockPolicy) throws {
        let opened = path.withCString {
            Darwin.open(
                $0,
                O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC,
                S_IRUSR | S_IWUSR
            )
        }
        guard opened >= 0 else {
            if errno == ELOOP {
                throw EncryptedLatestAdvisorReportRepositoryError.unsafeStorage
            }
            throw EncryptedLatestAdvisorReportRepositoryError.storage(
                operation: "open advisor report lock",
                code: errno
            )
        }
        var status = stat()
        guard Darwin.fstat(opened, &status) == 0,
              status.st_mode & S_IFMT == S_IFREG,
              status.st_uid == getuid() else {
            Darwin.close(opened)
            throw EncryptedLatestAdvisorReportRepositoryError.unsafeStorage
        }
        guard status.st_mode & 0o777 == 0o600 else {
            Darwin.close(opened)
            throw EncryptedLatestAdvisorReportRepositoryError.insecurePermissions
        }
        var attempts = 0
        while prismAdvisorReportFileLock(opened, LOCK_EX | LOCK_NB) != 0 {
            if Task.isCancelled {
                Darwin.close(opened)
                throw CancellationError()
            }
            if errno == EWOULDBLOCK || errno == EAGAIN {
                attempts += 1
                guard attempts < policy.maximumAttempts else {
                    Darwin.close(opened)
                    throw EncryptedLatestAdvisorReportRepositoryError.lockTimeout
                }
                Darwin.usleep(policy.retryMicroseconds)
                continue
            }
            guard errno == EINTR else {
                let code = errno
                Darwin.close(opened)
                throw EncryptedLatestAdvisorReportRepositoryError.storage(
                    operation: "acquire advisor report lock",
                    code: code
                )
            }
        }
        descriptor = opened
    }

    deinit {
        _ = prismAdvisorReportFileLock(descriptor, LOCK_UN)
        Darwin.close(descriptor)
    }
}
