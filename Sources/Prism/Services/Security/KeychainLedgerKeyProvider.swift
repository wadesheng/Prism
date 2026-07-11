import Foundation
import LocalAuthentication
import Security

enum LedgerKeychainRead: Sendable {
    case found(Data)
    case missing
    case failure(OSStatus)
}

enum LedgerKeyAccessibility: Sendable, Equatable {
    case whenUnlockedThisDeviceOnly
}

protocol LedgerKeychainClient: Sendable {
    func read(service: String, account: String) -> LedgerKeychainRead
    func add(
        key: Data,
        service: String,
        account: String,
        accessibility: LedgerKeyAccessibility
    ) -> OSStatus
}

struct SecurityLedgerKeychainClient: LedgerKeychainClient {
    func read(service: String, account: String) -> LedgerKeychainRead {
        let query = Self.readQuery(service: service, account: account)
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { return .failure(errSecDecode) }
            return .found(data)
        case errSecItemNotFound:
            return .missing
        default:
            return .failure(status)
        }
    }

    static func readQuery(service: String, account: String) -> [CFString: Any] {
        let authenticationContext = LAContext()
        authenticationContext.interactionNotAllowed = true
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: false,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
            kSecUseAuthenticationContext: authenticationContext
        ]
        if usesDataProtectionKeychain {
            query[kSecUseDataProtectionKeychain] = true
        }
        return query
    }

    func add(
        key: Data,
        service: String,
        account: String,
        accessibility: LedgerKeyAccessibility
    ) -> OSStatus {
        SecItemAdd(
            Self.addAttributes(
                key: key,
                service: service,
                account: account,
                accessibility: accessibility
            ) as CFDictionary,
            nil
        )
    }

    static func addAttributes(
        key: Data,
        service: String,
        account: String,
        accessibility: LedgerKeyAccessibility
    ) -> [CFString: Any] {
        let securityAccessibility: CFString
        switch accessibility {
        case .whenUnlockedThisDeviceOnly:
            securityAccessibility = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        }
        var attributes: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrAccessible: securityAccessibility,
            kSecAttrSynchronizable: false,
            kSecValueData: key
        ]
        if usesDataProtectionKeychain {
            attributes[kSecUseDataProtectionKeychain] = true
        }
        return attributes
    }

    static var usesDataProtectionKeychain: Bool {
#if PRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN
        true
#else
        false
#endif
    }
}

public struct KeychainLedgerKeyProvider: LedgerKeyProvider {
    public static let defaultService = "com.wadesheng.Prism.ledger-key"
    public static let defaultAccount = "primary"

    private let service: String
    private let account: String
    private let client: any LedgerKeychainClient
    private let randomBytes: @Sendable (Int) throws -> Data
    private let createIfMissing: Bool

    public init(
        service: String = Self.defaultService,
        account: String = Self.defaultAccount,
        createIfMissing: Bool = true
    ) {
        self.init(
            service: service,
            account: account,
            client: SecurityLedgerKeychainClient(),
            randomBytes: Self.secureRandomBytes,
            createIfMissing: createIfMissing
        )
    }

    init(
        service: String = Self.defaultService,
        account: String = Self.defaultAccount,
        client: any LedgerKeychainClient,
        randomBytes: @escaping @Sendable (Int) throws -> Data = Self.secureRandomBytes,
        createIfMissing: Bool = true
    ) {
        self.service = service
        self.account = account
        self.client = client
        self.randomBytes = randomBytes
        self.createIfMissing = createIfMissing
    }

    public func key() throws -> Data {
        switch client.read(service: service, account: account) {
        case .found(let key):
            return try validate(key)
        case .failure(let status):
            throw map(status)
        case .missing:
            guard createIfMissing else { throw LedgerKeyProviderError.missing }
            let generated = try validate(randomBytes(32))
            let status = client.add(
                key: generated,
                service: service,
                account: account,
                accessibility: .whenUnlockedThisDeviceOnly
            )
            switch status {
            case errSecSuccess:
                return generated
            case errSecDuplicateItem:
                return try readAfterDuplicate()
            default:
                throw map(status)
            }
        }
    }

    private func readAfterDuplicate() throws -> Data {
        switch client.read(service: service, account: account) {
        case .found(let key): return try validate(key)
        case .missing: throw LedgerKeyProviderError.missing
        case .failure(let status): throw map(status)
        }
    }

    private func validate(_ key: Data) throws -> Data {
        guard key.count == 32 else { throw LedgerKeyProviderError.malformed }
        return key
    }

    private func map(_ status: OSStatus) -> LedgerKeyProviderError {
        switch status {
        case errSecInteractionNotAllowed:
            return .keychainLocked
        case errSecAuthFailed, errSecUserCanceled:
            return .accessDenied
        case errSecItemNotFound:
            return .missing
        case errSecDecode:
            return .malformed
        default:
            return .osStatus(status)
        }
    }

    private static func secureRandomBytes(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, baseAddress)
        }
        guard status == errSecSuccess else {
            throw LedgerKeyProviderError.randomGenerationFailed(status)
        }
        return data
    }
}
