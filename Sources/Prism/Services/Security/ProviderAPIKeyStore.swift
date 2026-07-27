import Foundation
import LocalAuthentication
import Security

public enum ProviderAPIKeyStoreError: Error, Equatable, Sendable {
    case invalidProviderID
    case missing
    case malformed
    case keychainLocked
    case accessDenied
    case osStatus(Int32)
}

public protocol ProviderAPIKeyReading: Sendable {
    func apiKey(for providerID: String) throws -> String
}

public protocol ProviderAPIKeyManaging: ProviderAPIKeyReading {
    func saveAPIKey(_ apiKey: String, for providerID: String) throws
    func deleteAPIKey(for providerID: String) throws
}

enum ProviderAPIKeychainRead: Sendable {
    case found(Data)
    case missing
    case failure(OSStatus)
}

protocol ProviderAPIKeychainClient: Sendable {
    func read(service: String, account: String) -> ProviderAPIKeychainRead
    func upsert(data: Data, service: String, account: String) -> OSStatus
    func delete(service: String, account: String) -> OSStatus
}

struct SecurityProviderAPIKeychainClient: ProviderAPIKeychainClient {
    private let usesDataProtectionKeychain: Bool

    init(usesDataProtectionKeychain: Bool = true) {
        self.usesDataProtectionKeychain = usesDataProtectionKeychain
    }

    func read(service: String, account: String) -> ProviderAPIKeychainRead {
        let query = Self.readQuery(
            service: service,
            account: account,
            usesDataProtectionKeychain: usesDataProtectionKeychain
        )
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        switch status {
        case errSecSuccess:
            guard let data = value as? Data else { return .failure(errSecDecode) }
            return .found(data)
        case errSecItemNotFound:
            return .missing
        default:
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
        let authenticationContext = LAContext()
        authenticationContext.interactionNotAllowed = true
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: false,
            kSecUseAuthenticationContext: authenticationContext
        ]
        if usesDataProtectionKeychain {
            query[kSecUseDataProtectionKeychain] = true
        }
        return query
    }

    func upsert(data: Data, service: String, account: String) -> OSStatus {
        let query = Self.matchingQuery(
            service: service,
            account: account,
            usesDataProtectionKeychain: usesDataProtectionKeychain
        )
        let update: [CFString: Any] = [kSecValueData: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        return SecItemAdd(
            Self.addAttributes(
                data: data,
                service: service,
                account: account,
                usesDataProtectionKeychain: usesDataProtectionKeychain
            ) as CFDictionary,
            nil
        )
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

    func delete(service: String, account: String) -> OSStatus {
        let query = Self.matchingQuery(
            service: service,
            account: account,
            usesDataProtectionKeychain: usesDataProtectionKeychain
        )
        return SecItemDelete(query as CFDictionary)
    }
}

enum ProviderAPIKeyBackgroundAccess {
    static func apiKey(
        in store: any ProviderAPIKeyReading,
        for providerID: String
    ) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            try store.apiKey(for: providerID)
        }.value
    }

    static func saveAPIKey(
        _ apiKey: String,
        in store: any ProviderAPIKeyManaging,
        for providerID: String
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            try store.saveAPIKey(apiKey, for: providerID)
        }.value
    }

    static func deleteAPIKey(
        in store: any ProviderAPIKeyManaging,
        for providerID: String
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            try store.deleteAPIKey(for: providerID)
        }.value
    }
}

public struct FixedProviderAPIKeyStore: ProviderAPIKeyReading, CustomStringConvertible {
    private let value: String

    public init(apiKey: String) { value = apiKey }

    public var description: String { "FixedProviderAPIKeyStore(redacted)" }

    public func apiKey(for providerID: String) throws -> String {
        guard Self.validProviderID(providerID) else {
            throw ProviderAPIKeyStoreError.invalidProviderID
        }
        return try Self.validate(value)
    }

    fileprivate static func validProviderID(_ providerID: String) -> Bool {
        let normalized = providerID.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...256).contains(normalized.utf8.count)
    }

    fileprivate static func validate(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...4_096).contains(normalized.utf8.count),
              normalized.unicodeScalars.allSatisfy({
                !CharacterSet.controlCharacters.contains($0)
              }) else {
            throw ProviderAPIKeyStoreError.malformed
        }
        return normalized
    }
}

public struct KeychainProviderAPIKeyStore: ProviderAPIKeyManaging, CustomStringConvertible {
    public static let defaultService = "com.wadesheng.Prism.provider-api-keys"
    private let service: String
    private let client: any ProviderAPIKeychainClient

    public init(service: String = Self.defaultService) {
        self.service = service
        client = SecurityProviderAPIKeychainClient()
    }

    init(
        service: String = Self.defaultService,
        client: any ProviderAPIKeychainClient
    ) {
        self.service = service
        self.client = client
    }

    public var description: String { "KeychainProviderAPIKeyStore(service: redacted)" }

    public func apiKey(for providerID: String) throws -> String {
        guard FixedProviderAPIKeyStore.validProviderID(providerID) else {
            throw ProviderAPIKeyStoreError.invalidProviderID
        }
        switch client.read(service: service, account: providerID) {
        case .found(let data):
            guard
                  let key = String(data: data, encoding: .utf8) else {
                throw ProviderAPIKeyStoreError.malformed
            }
            return try FixedProviderAPIKeyStore.validate(key)
        case .missing:
            throw ProviderAPIKeyStoreError.missing
        case .failure(let status):
            switch status {
            case errSecInteractionNotAllowed:
                throw ProviderAPIKeyStoreError.keychainLocked
            case errSecAuthFailed, errSecUserCanceled:
                throw ProviderAPIKeyStoreError.accessDenied
            case errSecDecode:
                throw ProviderAPIKeyStoreError.malformed
            default:
                throw ProviderAPIKeyStoreError.osStatus(status)
            }
        }
    }

    public func saveAPIKey(_ apiKey: String, for providerID: String) throws {
        guard FixedProviderAPIKeyStore.validProviderID(providerID) else {
            throw ProviderAPIKeyStoreError.invalidProviderID
        }
        let normalized = try FixedProviderAPIKeyStore.validate(apiKey)
        let status = client.upsert(
            data: Data(normalized.utf8),
            service: service,
            account: providerID
        )
        guard status == errSecSuccess else { throw Self.mapped(status) }
    }

    public func deleteAPIKey(for providerID: String) throws {
        guard FixedProviderAPIKeyStore.validProviderID(providerID) else {
            throw ProviderAPIKeyStoreError.invalidProviderID
        }
        let status = client.delete(service: service, account: providerID)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Self.mapped(status)
        }
    }

    private static func mapped(_ status: OSStatus) -> ProviderAPIKeyStoreError {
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
