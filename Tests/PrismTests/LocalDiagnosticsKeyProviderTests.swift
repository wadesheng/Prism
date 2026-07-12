import Foundation
import LocalAuthentication
import Security
import Testing
@testable import Prism

@Suite("Current-device local diagnostics key")
struct LocalDiagnosticsKeyProviderTests {
    private let generated = Data(repeating: 0x4d, count: 32)

    @Test("Key uses an independent service with device-only non-synchronizable policy")
    func independentDeviceOnlyPolicy() throws {
        let client = DiagnosticKeychainClient(reads: [.missing])
        let deleter = DiagnosticKeyDeleter()
        let manager = KeychainLocalDiagnosticsKeyManager(
            client: client,
            deleter: deleter,
            randomBytes: { _ in generated }
        )

        #expect(try manager.key() == generated)
        #expect(client.lastService == KeychainLocalDiagnosticsKeyManager.defaultService)
        #expect(client.lastAccount == KeychainLocalDiagnosticsKeyManager.defaultAccount)
        #expect(client.lastAccessibility == .whenUnlockedThisDeviceOnly)
        #expect(KeychainLocalDiagnosticsKeyManager.defaultService != KeychainLedgerKeyProvider.defaultService)
        #expect(KeychainLocalDiagnosticsKeyManager.defaultService != KeychainMarketCacheKeyProvider.defaultService)
        #expect(KeychainLocalDiagnosticsKeyManager.defaultService != KeychainIntelligenceCacheKeyProvider.defaultService)

        let query = SecurityLocalDiagnosticsKeyDeleter.deleteQuery(
            service: KeychainLocalDiagnosticsKeyManager.defaultService,
            account: KeychainLocalDiagnosticsKeyManager.defaultAccount
        )
        #expect(query[kSecClass] as? String == kSecClassGenericPassword as String)
        #expect(query[kSecAttrService] as? String == KeychainLocalDiagnosticsKeyManager.defaultService)
        #expect(query[kSecAttrAccount] as? String == KeychainLocalDiagnosticsKeyManager.defaultAccount)
        #expect(query[kSecAttrSynchronizable] as? Bool == false)
        #expect(query[kSecUseDataProtectionKeychain] as? Bool == true)
        #expect((query[kSecUseAuthenticationContext] as? LAContext)?.interactionNotAllowed == true)
    }

    @Test("Deleting the key is exact, idempotent, and maps failures")
    func deleteKey() throws {
        let missing = DiagnosticKeyDeleter(status: errSecItemNotFound)
        let idempotent = KeychainLocalDiagnosticsKeyManager(
            client: DiagnosticKeychainClient(reads: []),
            deleter: missing,
            randomBytes: { _ in generated }
        )
        try idempotent.deleteKey()
        #expect(missing.lastService == KeychainLocalDiagnosticsKeyManager.defaultService)
        #expect(missing.lastAccount == KeychainLocalDiagnosticsKeyManager.defaultAccount)

        let denied = KeychainLocalDiagnosticsKeyManager(
            client: DiagnosticKeychainClient(reads: []),
            deleter: DiagnosticKeyDeleter(status: errSecAuthFailed),
            randomBytes: { _ in generated }
        )
        #expect(throws: LocalDiagnosticsKeyProviderError.accessDenied) {
            try denied.deleteKey()
        }
    }

    @Test("Ledger key errors map to diagnostics-specific typed failures")
    func typedErrors() {
        let cases: [(LedgerKeychainRead, LocalDiagnosticsKeyProviderError)] = [
            (.missing, .missing),
            (.found(Data(repeating: 1, count: 31)), .malformed),
            (.failure(errSecInteractionNotAllowed), .keychainLocked),
            (.failure(errSecAuthFailed), .accessDenied),
            (.failure(errSecNotAvailable), .osStatus(errSecNotAvailable)),
        ]
        for (read, expected) in cases {
            let manager = KeychainLocalDiagnosticsKeyManager(
                client: DiagnosticKeychainClient(reads: [read]),
                deleter: DiagnosticKeyDeleter(),
                randomBytes: { _ in self.generated },
                createIfMissing: false
            )
            #expect(throws: expected) { try manager.key() }
        }
    }

    @Test("Development manager removes only its exact key and can create a fresh one")
    func developmentRotationScope() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("prism-diagnostic-key-\(UUID().uuidString)", isDirectory: true)
        let keyDirectory = root.appendingPathComponent("DevelopmentKeys", isDirectory: true)
        let keyURL = keyDirectory.appendingPathComponent("diagnostics.key")
        let siblingURL = keyDirectory.appendingPathComponent("keep.key")
        defer { try? FileManager.default.removeItem(at: root) }

        let manager = DevelopmentLocalDiagnosticsKeyManager(
            fileURL: keyURL,
            createIfMissing: true
        )
        let first = try manager.key()
        try Data("safe".utf8).write(to: siblingURL)
        try manager.deleteKey()
        try manager.deleteKey()
        #expect(!FileManager.default.fileExists(atPath: keyURL.path))
        #expect(try Data(contentsOf: siblingURL) == Data("safe".utf8))
        let second = try manager.key()
        #expect(first != second)
    }
}

private final class DiagnosticKeychainClient: LedgerKeychainClient, @unchecked Sendable {
    private let lock = NSLock()
    private var reads: [LedgerKeychainRead]
    private(set) var lastService: String?
    private(set) var lastAccount: String?
    private(set) var lastAccessibility: LedgerKeyAccessibility?

    init(reads: [LedgerKeychainRead]) { self.reads = reads }

    func read(service: String, account: String) -> LedgerKeychainRead {
        lock.withLock {
            lastService = service
            lastAccount = account
            return reads.isEmpty ? .missing : reads.removeFirst()
        }
    }

    func add(
        key: Data,
        service: String,
        account: String,
        accessibility: LedgerKeyAccessibility
    ) -> OSStatus {
        lock.withLock {
            lastService = service
            lastAccount = account
            lastAccessibility = accessibility
            return errSecSuccess
        }
    }
}

private final class DiagnosticKeyDeleter: LocalDiagnosticsKeyDeleting, @unchecked Sendable {
    private let lock = NSLock()
    private let status: OSStatus
    private(set) var lastService: String?
    private(set) var lastAccount: String?

    init(status: OSStatus = errSecSuccess) { self.status = status }

    func delete(service: String, account: String) -> OSStatus {
        lock.withLock {
            lastService = service
            lastAccount = account
            return status
        }
    }
}
