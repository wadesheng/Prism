import Foundation
import Testing
@testable import Prism

@Suite("Provider API key SQLite store")
struct ProviderAPIKeyStoreTests {
    @Test("Provider key supports normalized CRUD without appearing in descriptions")
    func crud() throws {
        let root = sqliteVaultTestRoot("provider-api-key-crud")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalDatabaseProviderAPIKeyStore(
            databaseURL: root.appending(path: "prism.sqlite3")
        )

        #expect(throws: ProviderAPIKeyStoreError.missing) {
            try store.apiKey(for: "twelve-data")
        }

        try store.saveAPIKey("  api-key-123  ", for: "twelve-data")
        #expect(try store.apiKey(for: "twelve-data") == "api-key-123")
        #expect(!String(describing: store).contains("api-key-123"))

        try store.saveAPIKey("replacement-key", for: "twelve-data")
        #expect(try store.apiKey(for: "twelve-data") == "replacement-key")

        try store.deleteAPIKey(for: "twelve-data")
        try store.deleteAPIKey(for: "twelve-data")
        #expect(throws: ProviderAPIKeyStoreError.missing) {
            try store.apiKey(for: "twelve-data")
        }
    }

    @Test("Provider IDs isolate values and deletion scope")
    func providerIsolation() throws {
        let root = sqliteVaultTestRoot("provider-api-key-provider-isolation")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalDatabaseProviderAPIKeyStore(
            databaseURL: root.appending(path: "prism.sqlite3")
        )

        try store.saveAPIKey("twelve-secret", for: "twelve-data")
        try store.saveAPIKey("other-secret", for: "other-provider")
        try store.deleteAPIKey(for: "twelve-data")

        #expect(throws: ProviderAPIKeyStoreError.missing) {
            try store.apiKey(for: "twelve-data")
        }
        #expect(try store.apiKey(for: "other-provider") == "other-secret")
    }

    @Test("Namespaces isolate the same Provider ID in one database")
    func namespaceIsolation() throws {
        let root = sqliteVaultTestRoot("provider-api-key-namespace-isolation")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let first = LocalDatabaseProviderAPIKeyStore(
            databaseURL: databaseURL,
            namespace: "first-provider-credentials"
        )
        let second = LocalDatabaseProviderAPIKeyStore(
            databaseURL: databaseURL,
            namespace: "second-provider-credentials"
        )

        try first.saveAPIKey("first-secret", for: "shared-provider")
        try second.saveAPIKey("second-secret", for: "shared-provider")

        #expect(try first.apiKey(for: "shared-provider") == "first-secret")
        #expect(try second.apiKey(for: "shared-provider") == "second-secret")
        try first.deleteAPIKey(for: "shared-provider")
        #expect(try second.apiKey(for: "shared-provider") == "second-secret")
    }

    @Test("Provider IDs and credentials are validated before database access")
    func validation() {
        let root = sqliteVaultTestRoot("provider-api-key-validation")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalDatabaseProviderAPIKeyStore(
            databaseURL: root.appending(path: "prism.sqlite3")
        )

        for providerID in [
            "",
            " leading",
            "trailing ",
            "contains/slash",
            "路径",
            String(repeating: "p", count: 257),
        ] {
            #expect(throws: ProviderAPIKeyStoreError.invalidProviderID) {
                try store.saveAPIKey("secret", for: providerID)
            }
        }

        for secret in [
            " \n ",
            "secret\u{0}suffix",
            String(repeating: "k", count: 4_097),
        ] {
            #expect(throws: ProviderAPIKeyStoreError.malformed) {
                try store.saveAPIKey(secret, for: "twelve-data")
            }
        }
    }

    @Test("UI-facing API key operations leave the main thread")
    @MainActor
    func backgroundAccess() async throws {
        let store = ThreadRecordingProviderAPIKeyStore()

        #expect(
            try await ProviderAPIKeyBackgroundAccess.apiKey(
                in: store,
                for: "twelve-data"
            ) == "secret"
        )
        try await ProviderAPIKeyBackgroundAccess.saveAPIKey(
            "replacement",
            in: store,
            for: "twelve-data"
        )
        try await ProviderAPIKeyBackgroundAccess.deleteAPIKey(
            in: store,
            for: "twelve-data"
        )

        #expect(store.allOperationsWereOffMainThread)
    }
}

private final class ThreadRecordingProviderAPIKeyStore:
    ProviderAPIKeyManaging,
    @unchecked Sendable
{
    private let lock = NSLock()
    private var mainThreadResults: [Bool] = []

    var allOperationsWereOffMainThread: Bool {
        lock.withLock { mainThreadResults == [false, false, false] }
    }

    func apiKey(for providerID: String) throws -> String {
        recordThread()
        return "secret"
    }

    func saveAPIKey(_ apiKey: String, for providerID: String) throws {
        recordThread()
    }

    func deleteAPIKey(for providerID: String) throws {
        recordThread()
    }

    private func recordThread() {
        lock.withLock { mainThreadResults.append(Thread.isMainThread) }
    }
}
