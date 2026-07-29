import Foundation
import Testing
@testable import Prism

@Suite("Development cloud-unavailable runtime")
@MainActor
struct DevelopmentCloudUnavailableRuntimeTests {
    @Test(
        "Fresh QA storage needs no persisted key to present an OpenAI-ready runtime"
    )
    func freshRuntimeNeedsNoPersistedKey() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "prism-cloud-unavailable-fresh-"
                    + UUID().uuidString,
                isDirectory: true
            )
        defer {
            try? FileManager.default
                .removeItem(at: base)
        }
        let databaseURL =
            AppBootstrap.databaseURL(
                applicationSupportURL: base
            )
        #expect(
            !FileManager.default.fileExists(
                atPath: databaseURL.path
            )
        )

        let snapshot =
            try DevelopmentAnalysisFixture
                .snapshot(
                    for: .cloudUnavailable
                )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: snapshot
                )
        )
        await store.load()
        let runtime =
            try await AppBootstrap
                .makeAdvisorRuntime(
                    applicationSupportURL: base,
                    store: store,
                    httpClient:
                        RejectingDevelopmentHTTPClient(),
                    keyProvider:
                        FixedAdvisorReportKeyProvider(
                            key: Data(
                                repeating: 0x64,
                                count: 32
                            )
                        ),
                    historyEpochAnchor:
                        InMemoryAdvisorReportEpochAnchor(),
                    newsEvidenceLoader:
                        FinanceOnlyAdvisorNewsEvidenceLoader(),
                    clock:
                        DevelopmentFixtureClock(
                            date:
                                PreviewData
                                .completeAnalysisReferenceDate
                        ),
                    developmentScenario:
                        .cloudUnavailable
                )

        await runtime.controller
            .refreshKeyStatus()
        #expect(
            runtime.controller
                .selectedProvider
                == .openAIResponses
        )
        #expect(
            runtime.controller.keyStatus
                == .configured
        )
        #expect(
            runtime.controller
                .hasCurrentProviderUseConfirmation
        )
        #expect(
            !FileManager.default.fileExists(
                atPath: databaseURL.path
            )
        )
        await runtime.controller.shutdown()
        await runtime.historyRepository?
            .close()
    }

    @Test(
        "Existing QA keys stay untouched while requests fail as service unavailable"
    )
    func deterministicUnavailableRuntime() async throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "prism-cloud-unavailable-\(UUID().uuidString)",
                isDirectory: true
            )
        defer { try? FileManager.default.removeItem(at: base) }

        let databaseURL = AppBootstrap.databaseURL(
            applicationSupportURL: base
        )
        let storedOpenAI =
            LocalDatabaseOpenAIAdvisorCredentialStore(
                databaseURL: databaseURL
            )
        let storedDeepSeek =
            LocalDatabaseDeepSeekAdvisorCredentialStore(
                databaseURL: databaseURL
            )
        try storedOpenAI.save("sk-existing-openai")
        try storedDeepSeek.save(
            "sk-existing-deepseek"
        )
        let trackedOpenAI =
            TrackingDevelopmentCredentialStore(
                backing: storedOpenAI
            )
        let trackedDeepSeek =
            TrackingDevelopmentCredentialStore(
                backing: storedDeepSeek
            )

        let preferencesDomain =
            "DevelopmentCloudUnavailableRuntimeTests."
            + UUID().uuidString
        let userDefaults = try #require(
            UserDefaults(
                suiteName: preferencesDomain
            )
        )
        defer {
            userDefaults.removePersistentDomain(
                forName: preferencesDomain
            )
        }
        let userPreferences =
            CloudAdvisorProviderPreferences(
                defaults: userDefaults
            )
        userPreferences.select(
            .deepSeekChatCompletions
        )
        try userPreferences.setOpenAIBaseURL(
            "http://saved-user-host.example/v1"
        )

        let snapshot =
            try DevelopmentAnalysisFixture
                .snapshot(
                    for: .cloudUnavailable
                )
        let store = AppStore(
            repository:
                InMemoryLedgerRepository(
                    snapshot: snapshot
                )
        )
        await store.load()
        let httpClient =
            RejectingDevelopmentHTTPClient()
        let runtime =
            try await AppBootstrap
                .makeAdvisorRuntime(
                    applicationSupportURL: base,
                    store: store,
                    credentials: trackedOpenAI,
                    deepSeekCredentials:
                        trackedDeepSeek,
                    providerPreferences:
                        userPreferences,
                    httpClient: httpClient,
                    keyProvider:
                        FixedAdvisorReportKeyProvider(
                            key: Data(
                                repeating: 0x63,
                                count: 32
                            )
                        ),
                    historyEpochAnchor:
                        InMemoryAdvisorReportEpochAnchor(),
                    newsEvidenceLoader:
                        FinanceOnlyAdvisorNewsEvidenceLoader(),
                    clock:
                        DevelopmentFixtureClock(
                            date:
                                PreviewData
                                .completeAnalysisReferenceDate
                        ),
                    developmentScenario:
                        .cloudUnavailable
                )

        await runtime.controller
            .refreshKeyStatus()
        #expect(
            runtime.controller
                .selectedProvider
                == .openAIResponses
        )
        #expect(
            runtime.controller.keyStatus
                == .configured
        )
        #expect(
            runtime.controller
                .hasCurrentProviderUseConfirmation
        )
        #expect(
            runtime.controller
                .openAIBaseURLString.isEmpty
        )

        await runtime.controller.testConnection()
        #expect(
            runtime.controller
                .connectionStatus
                == .failed(.serviceUnavailable)
        )
        await runtime.controller.generate()
        #expect(
            runtime.controller
                .generationStatus
                == .failed(.serviceUnavailable)
        )

        #expect(
            await httpClient.requestCount == 0
        )
        #expect(
            trackedOpenAI.operationCounts
                == .zero
        )
        #expect(
            trackedDeepSeek.operationCounts
                == .zero
        )
        #expect(
            try storedOpenAI.apiKey()
                == "sk-existing-openai"
        )
        #expect(
            try storedDeepSeek.apiKey()
                == "sk-existing-deepseek"
        )
        #expect(
            userPreferences.selectedProvider
                == .deepSeekChatCompletions
        )
        #expect(
            userPreferences
                .openAIBaseURLString
                == "http://saved-user-host.example/v1"
        )
        await runtime.controller.shutdown()
        await runtime.historyRepository?
            .close()
    }
}

private struct DevelopmentFixtureClock:
    AppClock
{
    let date: Date

    func now() -> Date { date }
}

private struct DevelopmentCredentialOperationCounts:
    Equatable
{
    var reads = 0
    var saves = 0
    var deletions = 0

    static let zero =
        DevelopmentCredentialOperationCounts()
}

private final class TrackingDevelopmentCredentialStore:
    AdvisorCredentialManaging,
    @unchecked Sendable
{
    private let lock = NSLock()
    private let backing:
        any AdvisorCredentialManaging
    private var counts =
        DevelopmentCredentialOperationCounts()

    init(
        backing: any AdvisorCredentialManaging
    ) {
        self.backing = backing
    }

    var operationCounts:
        DevelopmentCredentialOperationCounts
    {
        lock.withLock { counts }
    }

    func apiKey() throws -> String {
        lock.withLock {
            counts.reads += 1
        }
        return try backing.apiKey()
    }

    func save(_ apiKey: String) throws {
        lock.withLock {
            counts.saves += 1
        }
        try backing.save(apiKey)
    }

    func delete() throws {
        lock.withLock {
            counts.deletions += 1
        }
        try backing.delete()
    }
}

private actor RejectingDevelopmentHTTPClient:
    HTTPClient
{
    private(set) var requestCount = 0

    func send(
        _ request: URLRequest,
        timeout: TimeInterval,
        maximumResponseBytes: Int
    ) async throws -> HTTPResponse {
        _ = request
        _ = timeout
        _ = maximumResponseBytes
        requestCount += 1
        throw HTTPClientError
            .transportUnavailable
    }
}
