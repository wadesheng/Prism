import Foundation
import Observation
import OSLog

enum AppBootstrapFailure: String, Equatable, Sendable {
    case ledgerInitialization
}

enum AppBootstrap {
    @MainActor static func makeStore() throws -> AppStore {
        let now = Date()
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: now
        )
        return AppStore(repository: InMemoryLedgerRepository(snapshot: snapshot))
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
    @ObservationIgnored private let makeStore: () throws -> AppStore

    init(makeStore: @escaping () throws -> AppStore = { try AppBootstrap.makeStore() }) {
        self.makeStore = makeStore
        retry()
    }

    func retry() {
        do {
            store = try makeStore()
            failure = nil
        } catch {
            store = nil
            failure = .ledgerInitialization
            Self.logger.error("Bootstrap failed: ledgerInitialization")
        }
    }
}
