import Foundation
import LocalAuthentication
import Security

enum AdvisorReportEpochAnchorError: Error, Equatable, Sendable {
    case invalidState
    case malformed
    case keychainLocked
    case accessDenied
    case readOnly
    case osStatus(Int32)
}

struct AdvisorReportEpochToken: Codable, Equatable, Sendable {
    let generation: Int
    let ciphertextDigest: Data

    init(generation: Int, ciphertextDigest: Data) throws {
        guard generation > 0, ciphertextDigest.count == 32 else {
            throw AdvisorReportEpochAnchorError.invalidState
        }
        self.generation = generation
        self.ciphertextDigest = ciphertextDigest
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case generation, ciphertextDigest
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(generation, forKey: .generation)
        try values.encode(ciphertextDigest, forKey: .ciphertextDigest)
    }

    init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: EpochAnchorAnyCodingKey.self)
        guard Set(keys.allKeys.map(\.stringValue)) == Set(CodingKeys.allCases.map(\.rawValue)) else {
            throw AdvisorReportEpochAnchorError.invalidState
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            generation: values.decode(Int.self, forKey: .generation),
            ciphertextDigest: values.decode(Data.self, forKey: .ciphertextDigest)
        )
    }
}

enum AdvisorReportEpochCommitPhase: String, Codable, Equatable, Sendable {
    case stable
    case pending
}

struct AdvisorReportEpochState: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let current: AdvisorReportEpochToken?
    let previous: AdvisorReportEpochToken?
    let commitPhase: AdvisorReportEpochCommitPhase
    let pending: AdvisorReportEpochToken?

    init(
        current: AdvisorReportEpochToken?,
        previous: AdvisorReportEpochToken?,
        commitPhase: AdvisorReportEpochCommitPhase,
        pending: AdvisorReportEpochToken?
    ) throws {
        try self.init(
            schemaVersion: Self.currentSchemaVersion,
            current: current,
            previous: previous,
            commitPhase: commitPhase,
            pending: pending
        )
    }

    private init(
        schemaVersion: Int,
        current: AdvisorReportEpochToken?,
        previous: AdvisorReportEpochToken?,
        commitPhase: AdvisorReportEpochCommitPhase,
        pending: AdvisorReportEpochToken?
    ) throws {
        guard schemaVersion == Self.currentSchemaVersion,
              previous == nil || current != nil,
              previous == nil || previous!.generation < current!.generation else {
            throw AdvisorReportEpochAnchorError.invalidState
        }
        switch commitPhase {
        case .stable:
            guard pending == nil else {
                throw AdvisorReportEpochAnchorError.invalidState
            }
        case .pending:
            guard let pending, pending.generation > (current?.generation ?? 0) else {
                throw AdvisorReportEpochAnchorError.invalidState
            }
        }
        self.schemaVersion = schemaVersion
        self.current = current
        self.previous = previous
        self.commitPhase = commitPhase
        self.pending = pending
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, current, previous, commitPhase, pending
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schemaVersion, forKey: .schemaVersion)
        try values.encodeIfPresent(current, forKey: .current)
        if current == nil { try values.encodeNil(forKey: .current) }
        try values.encodeIfPresent(previous, forKey: .previous)
        if previous == nil { try values.encodeNil(forKey: .previous) }
        try values.encode(commitPhase, forKey: .commitPhase)
        try values.encodeIfPresent(pending, forKey: .pending)
        if pending == nil { try values.encodeNil(forKey: .pending) }
    }

    init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: EpochAnchorAnyCodingKey.self)
        guard Set(keys.allKeys.map(\.stringValue)) == Set(CodingKeys.allCases.map(\.rawValue)) else {
            throw AdvisorReportEpochAnchorError.invalidState
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            schemaVersion: values.decode(Int.self, forKey: .schemaVersion),
            current: values.decodeIfPresent(AdvisorReportEpochToken.self, forKey: .current),
            previous: values.decodeIfPresent(AdvisorReportEpochToken.self, forKey: .previous),
            commitPhase: values.decode(AdvisorReportEpochCommitPhase.self, forKey: .commitPhase),
            pending: values.decodeIfPresent(AdvisorReportEpochToken.self, forKey: .pending)
        )
    }
}

private struct EpochAnchorAnyCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?
    init?(stringValue: String) { self.stringValue = stringValue; intValue = nil }
    init?(intValue: Int) { stringValue = String(intValue); self.intValue = intValue }
}

protocol AdvisorReportEpochAnchor: Sendable {
    func load() throws -> AdvisorReportEpochState?
    func store(_ state: AdvisorReportEpochState) throws
}

enum AdvisorReportEpochKeychainRead: Sendable {
    case found(Data)
    case missing
    case failure(OSStatus)
}

protocol AdvisorReportEpochKeychainClient: Sendable {
    func read(service: String, account: String) -> AdvisorReportEpochKeychainRead
    func upsert(data: Data, service: String, account: String) -> OSStatus
}

struct SecurityAdvisorReportEpochKeychainClient: AdvisorReportEpochKeychainClient {
    private let usesDataProtectionKeychain: Bool

    init(usesDataProtectionKeychain: Bool = true) {
        self.usesDataProtectionKeychain = usesDataProtectionKeychain
    }

    func read(service: String, account: String) -> AdvisorReportEpochKeychainRead {
        let query = Self.readQuery(
            service: service,
            account: account,
            usesDataProtectionKeychain: usesDataProtectionKeychain
        )
        var result: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess:
            guard let data = result as? Data else { return .failure(errSecDecode) }
            return .found(data)
        case errSecItemNotFound:
            return .missing
        case let status:
            return .failure(status)
        }
    }

    static func readQuery(
        service: String,
        account: String,
        usesDataProtectionKeychain: Bool = true
    ) -> [CFString: Any] {
        var query = matchingQuery(
            service: service,
            account: account,
            usesDataProtectionKeychain: usesDataProtectionKeychain
        )
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        return query
    }

    private static func matchingQuery(
        service: String,
        account: String,
        usesDataProtectionKeychain: Bool
    ) -> [CFString: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: false,
            kSecUseAuthenticationContext: context
        ]
        if usesDataProtectionKeychain {
            query[kSecUseDataProtectionKeychain] = true
        }
        return query
    }

    static func addAttributes(
        data: Data,
        service: String,
        account: String,
        usesDataProtectionKeychain: Bool = true
    ) -> [CFString: Any] {
        var attributes: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable: false,
            kSecValueData: data
        ]
        if usesDataProtectionKeychain {
            attributes[kSecUseDataProtectionKeychain] = true
        }
        return attributes
    }

    func upsert(data: Data, service: String, account: String) -> OSStatus {
        let query = Self.matchingQuery(
            service: service,
            account: account,
            usesDataProtectionKeychain: usesDataProtectionKeychain
        )
        let updateStatus = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData: data] as CFDictionary
        )
        guard updateStatus == errSecItemNotFound else { return updateStatus }
        let addStatus = SecItemAdd(
            Self.addAttributes(
                data: data,
                service: service,
                account: account,
                usesDataProtectionKeychain: usesDataProtectionKeychain
            ) as CFDictionary,
            nil
        )
        guard addStatus == errSecDuplicateItem else { return addStatus }
        return SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
    }
}

struct KeychainAdvisorReportEpochAnchor: AdvisorReportEpochAnchor {
    static let service = "com.wadesheng.Prism.advisor-report-epoch-anchor"
    static let account = "primary"

    private let client: any AdvisorReportEpochKeychainClient
    private let service: String
    private let account: String

    init(service: String = Self.service) {
        client = SecurityAdvisorReportEpochKeychainClient()
        self.service = service
        account = Self.account
    }
    init(
        client: any AdvisorReportEpochKeychainClient,
        service: String = Self.service
    ) {
        self.client = client
        self.service = service
        account = Self.account
    }
    init(
        historyClient client: any AdvisorReportEpochKeychainClient = SecurityAdvisorReportEpochKeychainClient(),
        service: String = Self.service
    ) {
        self.client = client
        self.service = service
        account = "history-primary"
    }

    func load() throws -> AdvisorReportEpochState? {
        switch client.read(service: service, account: account) {
        case .missing:
            return nil
        case .found(let data):
            do {
                return try JSONDecoder().decode(AdvisorReportEpochState.self, from: data)
            } catch {
                throw AdvisorReportEpochAnchorError.malformed
            }
        case .failure(let status):
            throw Self.map(status)
        }
    }

    func store(_ state: AdvisorReportEpochState) throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(state)
        } catch {
            throw AdvisorReportEpochAnchorError.invalidState
        }
        let status = client.upsert(data: data, service: service, account: account)
        guard status == errSecSuccess else { throw Self.map(status) }
    }

    private static func map(_ status: OSStatus) -> AdvisorReportEpochAnchorError {
        switch status {
        case errSecInteractionNotAllowed:
            .keychainLocked
        case errSecAuthFailed, errSecUserCanceled:
            .accessDenied
        case errSecDecode:
            .malformed
        default:
            .osStatus(status)
        }
    }
}

struct FixedAdvisorReportEpochAnchor: AdvisorReportEpochAnchor {
    private let state: AdvisorReportEpochState?
    init(_ state: AdvisorReportEpochState?) { self.state = state }
    func load() throws -> AdvisorReportEpochState? { state }
    func store(_ state: AdvisorReportEpochState) throws {
        throw AdvisorReportEpochAnchorError.readOnly
    }
}

final class InMemoryAdvisorReportEpochAnchor: AdvisorReportEpochAnchor, @unchecked Sendable {
    private let lock = NSLock()
    private var state: AdvisorReportEpochState?

    init(_ state: AdvisorReportEpochState? = nil) { self.state = state }
    func load() throws -> AdvisorReportEpochState? { lock.withLock { state } }
    func store(_ state: AdvisorReportEpochState) throws { lock.withLock { self.state = state } }
}
