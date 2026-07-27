import Foundation
import Security
import Testing
@testable import Prism

@Suite("DeepSeek advisor credential store")
struct DeepSeekAdvisorCredentialStoreTests {
    @Test("Uses an independent service and Provider account")
    func independentItem() throws {
        let client = DeepSeekRecordingKeychainClient()
        let store = KeychainDeepSeekAdvisorCredentialStore(client: client)
        try store.save("deepseek-secret")
        try store.delete()

        #expect(KeychainDeepSeekAdvisorCredentialStore.service != KeychainOpenAIAdvisorCredentialStore.service)
        #expect(KeychainDeepSeekAdvisorCredentialStore.account == "deepseek.chat-completions")
        #expect(client.accounts == ["deepseek.chat-completions", "deepseek.chat-completions"])
        #expect(client.services == [
            KeychainDeepSeekAdvisorCredentialStore.service,
            KeychainDeepSeekAdvisorCredentialStore.service,
        ])
    }
}

private final class DeepSeekRecordingKeychainClient: ProviderAPIKeychainClient, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var accounts: [String] = []
    private(set) var services: [String] = []

    func read(service: String, account: String) -> ProviderAPIKeychainRead { .missing }

    func upsert(data: Data, service: String, account: String) -> OSStatus {
        lock.withLock {
            services.append(service)
            accounts.append(account)
        }
        return errSecSuccess
    }

    func delete(service: String, account: String) -> OSStatus {
        lock.withLock {
            services.append(service)
            accounts.append(account)
        }
        return errSecSuccess
    }
}
