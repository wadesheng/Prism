import Darwin
import Foundation
import LocalAuthentication
import Security

enum LocalDiagnosticsKeyProviderError: Error, Equatable, Sendable {
    case missing
    case malformed
    case keychainLocked
    case accessDenied
    case unsafeStorage
    case osStatus(Int32)
    case storage(Int32)
    case randomGenerationFailed(Int32)
}

protocol LocalDiagnosticsKeyManaging: Sendable {
    func key() throws -> Data
    func deleteKey() throws
}

struct FixedLocalDiagnosticsKeyManager: LocalDiagnosticsKeyManaging {
    private let value: Data

    init(key: Data) { value = key }

    func key() throws -> Data {
        guard value.count == 32 else {
            throw LocalDiagnosticsKeyProviderError.malformed
        }
        return value
    }

    func deleteKey() throws {}
}

protocol LocalDiagnosticsKeyDeleting: Sendable {
    func delete(service: String, account: String) -> OSStatus
}

struct SecurityLocalDiagnosticsKeyDeleter: LocalDiagnosticsKeyDeleting {
    func delete(service: String, account: String) -> OSStatus {
        SecItemDelete(Self.deleteQuery(service: service, account: account) as CFDictionary)
    }

    static func deleteQuery(service: String, account: String) -> [CFString: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: false,
            kSecUseDataProtectionKeychain: true,
            kSecUseAuthenticationContext: context,
        ]
    }
}

struct KeychainLocalDiagnosticsKeyManager: LocalDiagnosticsKeyManaging {
    static let defaultService = "com.wadesheng.Prism.local-diagnostics-key"
    static let defaultAccount = "primary"

    private let service: String
    private let account: String
    private let provider: KeychainLedgerKeyProvider
    private let deleter: any LocalDiagnosticsKeyDeleting

    init(
        service: String = Self.defaultService,
        account: String = Self.defaultAccount,
        createIfMissing: Bool = true
    ) {
        self.service = service
        self.account = account
        provider = KeychainLedgerKeyProvider(
            service: service,
            account: account,
            createIfMissing: createIfMissing
        )
        deleter = SecurityLocalDiagnosticsKeyDeleter()
    }

    init(
        service: String = Self.defaultService,
        account: String = Self.defaultAccount,
        client: any LedgerKeychainClient,
        deleter: any LocalDiagnosticsKeyDeleting,
        randomBytes: @escaping @Sendable (Int) throws -> Data,
        createIfMissing: Bool = true
    ) {
        self.service = service
        self.account = account
        provider = KeychainLedgerKeyProvider(
            service: service,
            account: account,
            client: client,
            randomBytes: randomBytes,
            createIfMissing: createIfMissing
        )
        self.deleter = deleter
    }

    func key() throws -> Data {
        do {
            return try provider.key()
        } catch let error as LedgerKeyProviderError {
            throw Self.map(error)
        }
    }

    func deleteKey() throws {
        let status = deleter.delete(service: service, account: account)
        switch status {
        case errSecSuccess, errSecItemNotFound:
            return
        case errSecInteractionNotAllowed:
            throw LocalDiagnosticsKeyProviderError.keychainLocked
        case errSecAuthFailed, errSecUserCanceled:
            throw LocalDiagnosticsKeyProviderError.accessDenied
        case errSecDecode:
            throw LocalDiagnosticsKeyProviderError.malformed
        default:
            throw LocalDiagnosticsKeyProviderError.osStatus(status)
        }
    }

    private static func map(
        _ error: LedgerKeyProviderError
    ) -> LocalDiagnosticsKeyProviderError {
        switch error {
        case .missing: .missing
        case .malformed: .malformed
        case .keychainLocked: .keychainLocked
        case .accessDenied: .accessDenied
        case .osStatus(let status): .osStatus(status)
        case .randomGenerationFailed(let status): .randomGenerationFailed(status)
        }
    }
}

struct DevelopmentLocalDiagnosticsKeyManager: LocalDiagnosticsKeyManaging {
    private let fileURL: URL
    private let provider: DevelopmentFileKeyProvider

    init(fileURL: URL, createIfMissing: Bool) {
        self.fileURL = fileURL
        provider = DevelopmentFileKeyProvider(
            fileURL: fileURL,
            createIfMissing: createIfMissing
        )
    }

    func key() throws -> Data {
        do {
            return try provider.key()
        } catch let error as DevelopmentFileKeyProviderError {
            throw Self.map(error)
        }
    }

    func deleteKey() throws {
        var status = stat()
        guard lstat(fileURL.path, &status) == 0 else {
            if errno == ENOENT { return }
            throw LocalDiagnosticsKeyProviderError.storage(errno)
        }
        let kind = status.st_mode & S_IFMT
        guard kind == S_IFREG || kind == S_IFLNK else {
            throw LocalDiagnosticsKeyProviderError.unsafeStorage
        }
        guard unlink(fileURL.path) == 0 else {
            if errno == ENOENT { return }
            throw LocalDiagnosticsKeyProviderError.storage(errno)
        }
    }

    private static func map(
        _ error: DevelopmentFileKeyProviderError
    ) -> LocalDiagnosticsKeyProviderError {
        switch error {
        case .missing: .missing
        case .malformed: .malformed
        case .insecurePermissions, .unsafeFile: .unsafeStorage
        case .storage(let code): .storage(code)
        case .randomGenerationFailed(let status): .randomGenerationFailed(status)
        }
    }
}
