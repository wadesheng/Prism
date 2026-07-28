import Foundation
import Testing
@testable import Prism

@Suite("Local database vault isolation")
struct LocalDatabaseVaultIsolationTests {
    @Test("Runtime secrets share the current build's main SQLite database")
    func runtimeSecretsShareMainDatabase() throws {
        let applicationSupport = sqliteVaultTestRoot("runtime-secret-vault")
        defer { try? FileManager.default.removeItem(at: applicationSupport) }
        let databaseURL = AppBootstrap.databaseURL(
            applicationSupportURL: applicationSupport
        )
        let storageRoot = databaseURL.deletingLastPathComponent()

        let ledger = Data(repeating: 0x11, count: 32)
        let market = Data(repeating: 0x22, count: 32)
        let intelligence = Data(repeating: 0x33, count: 32)
        let report = Data(repeating: 0x44, count: 32)
        let diagnostics = Data(repeating: 0x55, count: 32)

        #expect(
            try LocalDatabaseLedgerKeyProvider(
                databaseURL: databaseURL,
                randomBytes: { ledger }
            ).key() == ledger
        )
        #expect(
            try LocalDatabaseMarketCacheKeyProvider(
                databaseURL: databaseURL,
                randomBytes: { market }
            ).key() == market
        )
        #expect(
            try LocalDatabaseIntelligenceCacheKeyProvider(
                databaseURL: databaseURL,
                randomBytes: { intelligence }
            ).key() == intelligence
        )
        #expect(
            try LocalDatabaseAdvisorReportKeyProvider(
                databaseURL: databaseURL,
                randomBytes: { report }
            ).key() == report
        )
        #expect(
            try LocalDatabaseDiagnosticsKeyManager(
                databaseURL: databaseURL,
                randomBytes: { diagnostics }
            ).key() == diagnostics
        )

        let quoteCredentials = LocalDatabaseProviderAPIKeyStore(
            databaseURL: databaseURL
        )
        try quoteCredentials.saveAPIKey(
            "twelve-secret",
            for: "twelve-data"
        )
        let openAI = LocalDatabaseOpenAIAdvisorCredentialStore(
            databaseURL: databaseURL
        )
        try openAI.save("openai-secret")
        let deepSeek = LocalDatabaseDeepSeekAdvisorCredentialStore(
            databaseURL: databaseURL
        )
        try deepSeek.save("deepseek-secret")

        let token = try AdvisorReportEpochToken(
            generation: 1,
            ciphertextDigest: Data(repeating: 0x66, count: 32)
        )
        let epoch = try AdvisorReportEpochState(
            current: token,
            previous: nil,
            commitPhase: .stable,
            pending: nil
        )
        try LocalDatabaseAdvisorReportEpochAnchor(
            databaseURL: databaseURL
        ).store(epoch)
        try LocalDatabaseAdvisorReportEpochAnchor(
            databaseURL: databaseURL,
            history: true
        ).store(epoch)

        #expect(FileManager.default.fileExists(atPath: databaseURL.path))
        #expect(
            try LocalDatabaseValueStore.containsTable(
                LocalDatabaseValueStore.metadataTableName,
                at: databaseURL
            )
        )
        #expect(
            try LocalDatabaseValueStore.containsTable(
                LocalDatabaseValueStore.tableName,
                at: databaseURL
            )
        )
        #expect(
            !FileManager.default.fileExists(
                atPath: storageRoot.appending(path: "DevelopmentKeys").path
            )
        )
        #expect(
            AppBootstrap.keyProtectionDisplayName.contains("SQLite")
                && AppBootstrap.keyProtectionDisplayName.contains("不使用 macOS 钥匙串")
        )
    }

    @Test("Different Application Support roots cannot observe each other's vault")
    func storageRootIsolation() throws {
        let base = sqliteVaultTestRoot("build-root-isolation")
        defer { try? FileManager.default.removeItem(at: base) }
        let applicationSupportA = base.appending(
            path: "ApplicationSupport-A",
            directoryHint: .isDirectory
        )
        let applicationSupportB = base.appending(
            path: "ApplicationSupport-B",
            directoryHint: .isDirectory
        )
        let databaseA = AppBootstrap.databaseURL(
            applicationSupportURL: applicationSupportA
        )
        let databaseB = AppBootstrap.databaseURL(
            applicationSupportURL: applicationSupportB
        )
        let first = LocalDatabaseProviderAPIKeyStore(databaseURL: databaseA)
        let second = LocalDatabaseProviderAPIKeyStore(databaseURL: databaseB)

        try first.saveAPIKey("first-root-secret", for: "twelve-data")

        #expect(try first.apiKey(for: "twelve-data") == "first-root-secret")
        #expect(throws: ProviderAPIKeyStoreError.missing) {
            try second.apiKey(for: "twelve-data")
        }
        try second.saveAPIKey("second-root-secret", for: "twelve-data")
        #expect(try first.apiKey(for: "twelve-data") == "first-root-secret")
        #expect(try second.apiKey(for: "twelve-data") == "second-root-secret")
        #expect(databaseA != databaseB)
    }

    @Test("Build storage directory selects one stable database path")
    func stableDatabasePath() {
        let applicationSupport = URL(
            fileURLWithPath: "/tmp/prism-application-support",
            isDirectory: true
        )
        let expected = applicationSupport
            .appending(
                path: AppBootstrap.storageDirectoryName,
                directoryHint: .isDirectory
            )
            .appending(path: "prism.sqlite3")

        #expect(
            AppBootstrap.databaseURL(applicationSupportURL: applicationSupport)
                == expected
        )
        #expect(
            AppBootstrap.storageDirectoryDisplayName
                == "Application Support/\(AppBootstrap.storageDirectoryName)"
        )
    }
}
