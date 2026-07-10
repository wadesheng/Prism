import Foundation
import Observation
import OSLog

enum AppBootstrapFailure: String, Equatable, Sendable {
    case ledgerInitialization
}

enum AppBootstrap {
    @MainActor
    static func makeStore(
        fileManager: FileManager = .default,
        keyProvider: any LedgerKeyProvider = KeychainLedgerKeyProvider()
    ) async throws -> AppStore {
        let now = Date()
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: now
        )
        guard let applicationSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        let repository = try await EncryptedSQLiteLedgerRepository.open(
            databaseURL: databaseURL(applicationSupportURL: applicationSupportURL),
            keyProvider: keyProvider,
            initialSnapshot: snapshot
        )
        return AppStore(repository: repository)
    }

    static func databaseURL(applicationSupportURL: URL) -> URL {
        applicationSupportURL
            .appending(path: "Prism", directoryHint: .isDirectory)
            .appending(path: "prism.sqlite3")
    }
}

@MainActor
@Observable
final class SharedAppContext {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Prism",
        category: "Bootstrap"
    )

    private(set) var store: AppStore?
    private(set) var failure: AppBootstrapFailure?
    private(set) var isLoading = false
    @ObservationIgnored private let makeStore: @MainActor () async throws -> AppStore

    init(
        makeStore: @escaping @MainActor () async throws -> AppStore = {
            try await AppBootstrap.makeStore()
        }
    ) {
        self.makeStore = makeStore
    }

    func retry() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            store = try await makeStore()
            failure = nil
        } catch {
            store = nil
            failure = .ledgerInitialization
            Self.logger.error("Bootstrap failed: ledgerInitialization")
        }
    }
}
