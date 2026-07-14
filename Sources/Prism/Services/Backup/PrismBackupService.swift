import CommonCrypto
import CryptoKit
import Foundation
import Security

enum PrismBackupError: Error, Equatable, Sendable {
    case invalidPassphrase
    case unsupportedFormat
    case invalidEnvelope
    case payloadTooLarge
    case authenticationFailed
    case derivationFailed(Int32)
    case randomGenerationFailed(Int32)
}

struct PrismBackupPayload: Codable, Equatable, Sendable {
    let version: Int
    let exportedAt: Date
    let snapshot: LedgerSnapshot
    let advisorReportHistory: [AdvisorReportHistoryRecord]

    init(
        version: Int,
        exportedAt: Date,
        snapshot: LedgerSnapshot,
        advisorReportHistory: [AdvisorReportHistoryRecord] = []
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.snapshot = snapshot
        self.advisorReportHistory = advisorReportHistory
    }

    private enum CodingKeys: String, CodingKey {
        case version, exportedAt, snapshot, advisorReportHistory
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        exportedAt = try values.decode(Date.self, forKey: .exportedAt)
        snapshot = try values.decode(LedgerSnapshot.self, forKey: .snapshot)
        advisorReportHistory = try values.decodeIfPresent(
            [AdvisorReportHistoryRecord].self,
            forKey: .advisorReportHistory
        ) ?? []
    }
}

struct PrismBackupService: Sendable {
    static let defaultIterations = 600_000
    // Covers 5,000 maximum-size history records, the 64 MiB ledger state,
    // authenticated encryption overhead, and the envelope's Base64 expansion.
    static let maximumSupportedBytes = 3 * 1_024 * 1_024 * 1_024

    private static let magic = "PRISM-BACKUP"
    private static let envelopeVersion = 1
    static let payloadVersion = 2
    private static let kdf = "PBKDF2-HMAC-SHA256"
    private static let minimumIterations = 100_000
    private static let maximumIterations = 2_000_000
    private static let saltByteCount = 16
    private static let keyByteCount = 32

    private let iterations: Int
    private let maximumBackupBytes: Int
    private let randomBytes: @Sendable (Int) throws -> Data

    init(
        iterations: Int = Self.defaultIterations,
        maximumBackupBytes: Int = Self.maximumSupportedBytes,
        randomBytes: @escaping @Sendable (Int) throws -> Data = Self.secureRandomBytes
    ) {
        self.iterations = iterations
        self.maximumBackupBytes = maximumBackupBytes
        self.randomBytes = randomBytes
    }

    func seal(
        snapshot: LedgerSnapshot,
        passphrase: String,
        exportedAt: Date = Date()
    ) throws -> Data {
        try seal(
            snapshot: snapshot,
            advisorReportHistory: [],
            passphrase: passphrase,
            exportedAt: exportedAt,
            payloadVersion: 1
        )
    }

    func seal(
        snapshot: LedgerSnapshot,
        advisorReportHistory: [AdvisorReportHistoryRecord],
        passphrase: String,
        exportedAt: Date = Date()
    ) throws -> Data {
        try seal(
            snapshot: snapshot,
            advisorReportHistory: advisorReportHistory,
            passphrase: passphrase,
            exportedAt: exportedAt,
            payloadVersion: Self.payloadVersion
        )
    }

    private func seal(
        snapshot: LedgerSnapshot,
        advisorReportHistory: [AdvisorReportHistoryRecord],
        passphrase: String,
        exportedAt: Date,
        payloadVersion: Int
    ) throws -> Data {
        var password = try normalizedPassphrase(passphrase)
        defer { password.resetBytes(in: password.startIndex..<password.endIndex) }
        guard Self.validIterations(iterations), maximumBackupBytes > 0 else {
            throw PrismBackupError.invalidEnvelope
        }
        let salt = try randomBytes(Self.saltByteCount)
        guard salt.count == Self.saltByteCount else {
            throw PrismBackupError.invalidEnvelope
        }
        let header = BackupHeader(
            magic: Self.magic,
            version: Self.envelopeVersion,
            kdf: Self.kdf,
            iterations: iterations,
            salt: salt
        )
        try Self.validateHistory(advisorReportHistory)
        let payload = PrismBackupPayload(
            version: payloadVersion,
            exportedAt: exportedAt,
            snapshot: snapshot,
            advisorReportHistory: advisorReportHistory
        )
        var plaintext: Data
        do {
            plaintext = try Self.encoder().encode(payload)
        } catch {
            throw PrismBackupError.invalidEnvelope
        }
        guard plaintext.count <= maximumBackupBytes else {
            throw PrismBackupError.payloadTooLarge
        }
        defer { plaintext.resetBytes(in: plaintext.startIndex..<plaintext.endIndex) }
        let key = try deriveKey(password: password, salt: salt, iterations: iterations)
        let sealedPayload: Data
        do {
            sealedPayload = try ChaChaPoly.seal(
                plaintext,
                using: key,
                authenticating: try Self.encoder().encode(header)
            ).combined
        } catch let error as PrismBackupError {
            throw error
        } catch {
            throw PrismBackupError.invalidEnvelope
        }
        let envelope = PrismBackupEnvelope(header: header, sealedPayload: sealedPayload)
        let encoded: Data
        do {
            encoded = try Self.encoder().encode(envelope)
        } catch {
            throw PrismBackupError.invalidEnvelope
        }
        guard encoded.count <= maximumBackupBytes else {
            throw PrismBackupError.payloadTooLarge
        }
        return encoded
    }

    func open(_ data: Data, passphrase: String) throws -> PrismBackupPayload {
        guard data.count <= maximumBackupBytes else {
            throw PrismBackupError.payloadTooLarge
        }
        var password = try normalizedPassphrase(passphrase)
        defer { password.resetBytes(in: password.startIndex..<password.endIndex) }
        let envelope: PrismBackupEnvelope
        do {
            envelope = try Self.decoder().decode(PrismBackupEnvelope.self, from: data)
        } catch {
            throw PrismBackupError.invalidEnvelope
        }
        let header = envelope.header
        guard header.magic == Self.magic,
              header.version == Self.envelopeVersion,
              header.kdf == Self.kdf else {
            throw PrismBackupError.unsupportedFormat
        }
        guard Self.validIterations(header.iterations),
              header.salt.count == Self.saltByteCount,
              !envelope.sealedPayload.isEmpty,
              envelope.sealedPayload.count <= maximumBackupBytes else {
            throw PrismBackupError.invalidEnvelope
        }
        let key = try deriveKey(
            password: password,
            salt: header.salt,
            iterations: header.iterations
        )
        var plaintext: Data
        do {
            let box = try ChaChaPoly.SealedBox(combined: envelope.sealedPayload)
            plaintext = try ChaChaPoly.open(
                box,
                using: key,
                authenticating: try Self.encoder().encode(header)
            )
        } catch {
            throw PrismBackupError.authenticationFailed
        }
        guard plaintext.count <= maximumBackupBytes else {
            throw PrismBackupError.payloadTooLarge
        }
        defer { plaintext.resetBytes(in: plaintext.startIndex..<plaintext.endIndex) }
        let payload: PrismBackupPayload
        do {
            payload = try Self.decoder().decode(PrismBackupPayload.self, from: plaintext)
        } catch {
            throw PrismBackupError.invalidEnvelope
        }
        try Self.validate(payload)
        return payload
    }

    static func validate(_ payload: PrismBackupPayload) throws {
        guard (1...payloadVersion).contains(payload.version),
              payload.version > 1 || payload.advisorReportHistory.isEmpty else {
            throw PrismBackupError.unsupportedFormat
        }
        try validateHistory(payload.advisorReportHistory)
    }

    private static func validateHistory(
        _ records: [AdvisorReportHistoryRecord]
    ) throws {
        guard records.count <= EncryptedAdvisorReportHistoryRepository.maximumReports,
              Set(records.map(\.id)).count == records.count else {
            throw PrismBackupError.invalidEnvelope
        }
        do {
            for record in records { _ = try record.storedReport.restoreArchived() }
        } catch {
            throw PrismBackupError.invalidEnvelope
        }
    }

    private func normalizedPassphrase(_ passphrase: String) throws -> Data {
        let normalized = passphrase.precomposedStringWithCanonicalMapping
        let data = Data(normalized.utf8)
        guard (12...1_024).contains(data.count) else {
            throw PrismBackupError.invalidPassphrase
        }
        return data
    }

    private func deriveKey(
        password: Data,
        salt: Data,
        iterations: Int
    ) throws -> SymmetricKey {
        var key = Data(count: Self.keyByteCount)
        defer { key.resetBytes(in: key.startIndex..<key.endIndex) }
        let status: Int32 = key.withUnsafeMutableBytes { keyBuffer in
            password.withUnsafeBytes { passwordBuffer in
                salt.withUnsafeBytes { saltBuffer in
                    guard let passwordBase = passwordBuffer.baseAddress,
                          let saltBase = saltBuffer.baseAddress,
                          let keyBase = keyBuffer.baseAddress else {
                        return Int32(kCCParamError)
                    }
                    return CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBase.assumingMemoryBound(to: Int8.self),
                        passwordBuffer.count,
                        saltBase.assumingMemoryBound(to: UInt8.self),
                        saltBuffer.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        keyBase.assumingMemoryBound(to: UInt8.self),
                        keyBuffer.count
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw PrismBackupError.derivationFailed(status)
        }
        return SymmetricKey(data: key)
    }

    private static func validIterations(_ value: Int) -> Bool {
        (minimumIterations...maximumIterations).contains(value)
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }

    private static func secureRandomBytes(_ count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, baseAddress)
        }
        guard status == errSecSuccess else {
            throw PrismBackupError.randomGenerationFailed(status)
        }
        return data
    }
}

private struct BackupHeader: Codable {
    let magic: String
    let version: Int
    let kdf: String
    let iterations: Int
    let salt: Data
}

private struct PrismBackupEnvelope: Codable {
    let magic: String
    let version: Int
    let kdf: String
    let iterations: Int
    let salt: Data
    let sealedPayload: Data

    init(header: BackupHeader, sealedPayload: Data) {
        magic = header.magic
        version = header.version
        kdf = header.kdf
        iterations = header.iterations
        salt = header.salt
        self.sealedPayload = sealedPayload
    }

    var header: BackupHeader {
        BackupHeader(
            magic: magic,
            version: version,
            kdf: kdf,
            iterations: iterations,
            salt: salt
        )
    }
}
