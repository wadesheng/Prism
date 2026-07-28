import Foundation
import Testing
@testable import Prism

@Suite("DeepSeek advisor credential SQLite store")
struct DeepSeekAdvisorCredentialStoreTests {
    @Test("DeepSeek credential supports CRUD in its fixed namespace")
    func crud() throws {
        let root = sqliteVaultTestRoot("deepseek-credential-crud")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let store = LocalDatabaseDeepSeekAdvisorCredentialStore(
            databaseURL: databaseURL
        )

        #expect(
            LocalDatabaseDeepSeekAdvisorCredentialStore.namespace
                == "advisor-deepseek-credentials"
        )
        #expect(
            LocalDatabaseDeepSeekAdvisorCredentialStore.account
                == DeepSeekAdvisorConfiguration.providerID
        )
        #expect(throws: ProviderAPIKeyStoreError.missing) {
            try store.apiKey()
        }

        try store.save("  deepseek-secret  ")
        #expect(try store.apiKey() == "deepseek-secret")
        #expect(!String(describing: store).contains("deepseek-secret"))

        let reopened = LocalDatabaseDeepSeekAdvisorCredentialStore(
            databaseURL: databaseURL
        )
        #expect(try reopened.apiKey() == "deepseek-secret")
        try reopened.delete()
        #expect(throws: ProviderAPIKeyStoreError.missing) {
            try store.apiKey()
        }
    }

    @Test("DeepSeek and OpenAI credentials remain isolated in one database")
    func providerIsolation() throws {
        let root = sqliteVaultTestRoot("advisor-credential-isolation")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let deepSeek = LocalDatabaseDeepSeekAdvisorCredentialStore(
            databaseURL: databaseURL
        )
        let openAI = LocalDatabaseOpenAIAdvisorCredentialStore(
            databaseURL: databaseURL
        )

        try deepSeek.save("deepseek-secret")
        try openAI.save("openai-secret")
        #expect(try deepSeek.apiKey() == "deepseek-secret")
        #expect(try openAI.apiKey() == "openai-secret")

        try deepSeek.delete()
        #expect(try openAI.apiKey() == "openai-secret")
        #expect(throws: ProviderAPIKeyStoreError.missing) {
            try deepSeek.apiKey()
        }
    }

    @Test("DeepSeek rejects invalid credentials")
    func validation() {
        let root = sqliteVaultTestRoot("deepseek-credential-validation")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalDatabaseDeepSeekAdvisorCredentialStore(
            databaseURL: root.appending(path: "prism.sqlite3")
        )

        #expect(throws: ProviderAPIKeyStoreError.malformed) {
            try store.save(" \n ")
        }
        #expect(throws: ProviderAPIKeyStoreError.malformed) {
            try store.save("secret\u{7f}")
        }
    }
}
