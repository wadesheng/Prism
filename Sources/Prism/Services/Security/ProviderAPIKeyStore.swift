import Foundation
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

enum ProviderAPIKeychainRead: Sendable {
    case found(Data)
    case missing
    case failure(OSStatus)
}

protocol ProviderAPIKeychainClient: Sendable {
    func read(service: String, account: String) -> ProviderAPIKeychainRead
}

private struct SecurityProviderAPIKeychainClient: ProviderAPIKeychainClient {
    func read(service: String, account: String) -> ProviderAPIKeychainRead {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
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

public struct KeychainProviderAPIKeyStore: ProviderAPIKeyReading, CustomStringConvertible {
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
}
