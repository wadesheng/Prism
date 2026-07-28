import Foundation
import Testing
@testable import Prism

@Suite("OpenAI advisor credential SQLite store")
struct OpenAIAdvisorCredentialStoreTests {
    @Test("OpenAI credential supports normalized CRUD in its fixed namespace")
    func crud() throws {
        let root = sqliteVaultTestRoot("openai-credential-crud")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let store = LocalDatabaseOpenAIAdvisorCredentialStore(
            databaseURL: databaseURL
        )

        #expect(
            LocalDatabaseOpenAIAdvisorCredentialStore.namespace
                == "advisor-openai-credentials"
        )
        #expect(
            LocalDatabaseOpenAIAdvisorCredentialStore.account
                == OpenAIAdvisorConfiguration.providerID
        )
        #expect(throws: ProviderAPIKeyStoreError.missing) {
            try store.apiKey()
        }

        try store.save("  openai-secret  ")
        #expect(try store.apiKey() == "openai-secret")
        #expect(!String(describing: store).contains("openai-secret"))

        let reopened = LocalDatabaseOpenAIAdvisorCredentialStore(
            databaseURL: databaseURL
        )
        #expect(try reopened.apiKey() == "openai-secret")
        try reopened.delete()
        try reopened.delete()
        #expect(throws: ProviderAPIKeyStoreError.missing) {
            try store.apiKey()
        }
    }

    @Test("OpenAI credential is isolated from the generic Provider namespace")
    func namespaceIsolation() throws {
        let root = sqliteVaultTestRoot("openai-credential-isolation")
        defer { try? FileManager.default.removeItem(at: root) }
        let databaseURL = root.appending(path: "prism.sqlite3")
        let advisor = LocalDatabaseOpenAIAdvisorCredentialStore(
            databaseURL: databaseURL
        )
        let generic = LocalDatabaseProviderAPIKeyStore(databaseURL: databaseURL)

        try advisor.save("advisor-secret")
        try generic.saveAPIKey(
            "generic-secret",
            for: OpenAIAdvisorConfiguration.providerID
        )

        #expect(try advisor.apiKey() == "advisor-secret")
        #expect(
            try generic.apiKey(for: OpenAIAdvisorConfiguration.providerID)
                == "generic-secret"
        )
        try advisor.delete()
        #expect(
            try generic.apiKey(for: OpenAIAdvisorConfiguration.providerID)
                == "generic-secret"
        )
    }

    @Test("Invalid credentials fail before they are stored")
    func validation() {
        let root = sqliteVaultTestRoot("openai-credential-validation")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalDatabaseOpenAIAdvisorCredentialStore(
            databaseURL: root.appending(path: "prism.sqlite3")
        )

        for invalid in [
            "   \n",
            String(repeating: "k", count: 4_097),
            "secret\u{0}suffix",
        ] {
            #expect(throws: ProviderAPIKeyStoreError.malformed) {
                try store.save(invalid)
            }
        }
    }

    @Test("Background operations and status probes do not run on the main thread")
    @MainActor
    func backgroundAccess() async throws {
        let store = ThreadRecordingOpenAICredentialStore()

        #expect(
            try await AdvisorCredentialBackgroundAccess.apiKey(in: store)
                == "secret"
        )
        try await AdvisorCredentialBackgroundAccess.save(
            "replacement",
            in: store
        )
        #expect(
            await AdvisorCredentialBackgroundAccess.status(in: store)
                == .configured
        )
        try await AdvisorCredentialBackgroundAccess.delete(in: store)

        #expect(store.allOperationsWereOffMainThread)
    }

    @Test("Status maps storage availability without returning credential material")
    func status() async {
        let cases: [(ProviderAPIKeyStoreError?, AdvisorCredentialStatus)] = [
            (nil, .configured),
            (.missing, .missing),
            (.accessDenied, .unavailable),
            (.storageUnavailable, .unavailable),
            (.database(13), .unavailable),
            (.malformed, .error),
        ]

        for (error, expected) in cases {
            let store = ResultOpenAICredentialStore(error: error)
            #expect(
                await AdvisorCredentialBackgroundAccess.status(in: store)
                    == expected
            )
            #expect(!String(describing: expected).contains("never-return-this"))
        }
    }
}

private final class ThreadRecordingOpenAICredentialStore:
    AdvisorCredentialManaging,
    @unchecked Sendable
{
    private let lock = NSLock()
    private var mainThreadResults: [Bool] = []

    var allOperationsWereOffMainThread: Bool {
        lock.withLock { mainThreadResults == [false, false, false, false] }
    }

    func apiKey() throws -> String {
        recordThread()
        return "secret"
    }

    func save(_ apiKey: String) throws { recordThread() }
    func delete() throws { recordThread() }

    private func recordThread() {
        lock.withLock { mainThreadResults.append(Thread.isMainThread) }
    }
}

private struct ResultOpenAICredentialStore: AdvisorCredentialManaging {
    let error: ProviderAPIKeyStoreError?

    func apiKey() throws -> String {
        if let error { throw error }
        return "never-return-this"
    }

    func save(_ apiKey: String) throws {}
    func delete() throws {}
}
