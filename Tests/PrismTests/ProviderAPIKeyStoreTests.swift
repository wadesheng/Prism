import Foundation
import Security
import Testing
@testable import Prism

@Suite("Provider API Keychain store")
struct ProviderAPIKeyStoreTests {
    @Test("Reads the provider-specific Keychain item and validates its UTF-8 secret")
    func readsExistingKey() throws {
        let client = FakeProviderAPIKeychainClient(
            result: .found(Data("  api-key-123  ".utf8))
        )
        let store = KeychainProviderAPIKeyStore(client: client)

        #expect(try store.apiKey(for: "twelve-data") == "api-key-123")
        #expect(client.lastService == KeychainProviderAPIKeyStore.defaultService)
        #expect(client.lastAccount == "twelve-data")
        #expect(!String(describing: store).contains("api-key-123"))
    }

    @Test("Maps missing, locked, denied, and malformed Keychain values")
    func typedFailures() {
        let cases: [(ProviderAPIKeychainRead, ProviderAPIKeyStoreError)] = [
            (.missing, .missing),
            (.failure(errSecInteractionNotAllowed), .keychainLocked),
            (.failure(errSecAuthFailed), .accessDenied),
            (.failure(errSecNotAvailable), .osStatus(errSecNotAvailable)),
            (.found(Data([0xFF])), .malformed),
            (.found(Data("bad\nkey".utf8)), .malformed)
        ]
        for (result, expected) in cases {
            let store = KeychainProviderAPIKeyStore(
                client: FakeProviderAPIKeychainClient(result: result)
            )
            #expect(throws: expected) { try store.apiKey(for: "twelve-data") }
        }
    }

    @Test("Saves normalized provider keys and deletes only the provider-specific item")
    func saveAndDelete() throws {
        let client = FakeProviderAPIKeychainClient(result: .missing)
        let store = KeychainProviderAPIKeyStore(client: client)

        try store.saveAPIKey("  secret-123  ", for: "twelve-data")
        #expect(client.savedData == Data("secret-123".utf8))
        #expect(client.lastService == KeychainProviderAPIKeyStore.defaultService)
        #expect(client.lastAccount == "twelve-data")

        try store.deleteAPIKey(for: "twelve-data")
        #expect(client.deleteCount == 1)
    }

    @Test("Write and delete failures remain typed and never expose the secret")
    func mutationFailures() {
        let denied = KeychainProviderAPIKeyStore(
            client: FakeProviderAPIKeychainClient(
                result: .missing,
                mutationStatus: errSecAuthFailed
            )
        )
        #expect(throws: ProviderAPIKeyStoreError.accessDenied) {
            try denied.saveAPIKey("top-secret", for: "twelve-data")
        }
        #expect(throws: ProviderAPIKeyStoreError.accessDenied) {
            try denied.deleteAPIKey(for: "twelve-data")
        }
        #expect(!String(describing: denied).contains("top-secret"))
    }
}

private final class FakeProviderAPIKeychainClient: ProviderAPIKeychainClient, @unchecked Sendable {
    private let lock = NSLock()
    private let result: ProviderAPIKeychainRead
    private let mutationStatus: OSStatus
    private(set) var lastService: String?
    private(set) var lastAccount: String?
    private(set) var savedData: Data?
    private(set) var deleteCount = 0

    init(
        result: ProviderAPIKeychainRead,
        mutationStatus: OSStatus = errSecSuccess
    ) {
        self.result = result
        self.mutationStatus = mutationStatus
    }

    func read(service: String, account: String) -> ProviderAPIKeychainRead {
        lock.withLock {
            lastService = service
            lastAccount = account
            return result
        }
    }

    func upsert(
        data: Data,
        service: String,
        account: String
    ) -> OSStatus {
        lock.withLock {
            lastService = service
            lastAccount = account
            savedData = data
            return mutationStatus
        }
    }

    func delete(service: String, account: String) -> OSStatus {
        lock.withLock {
            lastService = service
            lastAccount = account
            deleteCount += 1
            return mutationStatus
        }
    }
}
