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
}

private final class FakeProviderAPIKeychainClient: ProviderAPIKeychainClient, @unchecked Sendable {
    private let lock = NSLock()
    private let result: ProviderAPIKeychainRead
    private(set) var lastService: String?
    private(set) var lastAccount: String?

    init(result: ProviderAPIKeychainRead) { self.result = result }

    func read(service: String, account: String) -> ProviderAPIKeychainRead {
        lock.withLock {
            lastService = service
            lastAccount = account
            return result
        }
    }
}
