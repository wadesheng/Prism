import Foundation
import Testing
@testable import Prism

@Suite("AppBootstrapTests")
struct AppBootstrapTests {
    private enum Failure: Error { case expected }

    @Test("Shared app context returns one store identity to every window")
    @MainActor
    func sharedStoreIdentity() async throws {
        let expectedStore = try makeStore()
        let context = SharedAppContext { expectedStore }
        #expect(context.store == nil)
        #expect(!context.isLoading)

        await context.retry()
        let first = try #require(context.store)
        let second = try #require(context.store)

        #expect(first === second)
        #expect(first === expectedStore)
    }

    @Test("Failed bootstrap can retry with the same safe factory boundary")
    @MainActor
    func retryAfterFailure() async throws {
        let expectedStore = try makeStore()
        var attempts = 0
        let context = SharedAppContext {
            attempts += 1
            if attempts == 1 { throw Failure.expected }
            return expectedStore
        }

        #expect(context.store == nil)
        #expect(context.failure == nil)
        await context.retry()
        #expect(context.store == nil)
        #expect(context.failure == .ledgerInitialization)
        await context.retry()
        #expect(context.store === expectedStore)
        #expect(context.failure == nil)
    }

    @Test("Production database lives under the Prism Application Support directory")
    func productionDatabasePath() {
        let base = URL(fileURLWithPath: "/Library/Application Support", isDirectory: true)
        let url = AppBootstrap.databaseURL(applicationSupportURL: base)

        #expect(url.path == "/Library/Application Support/Prism/prism.sqlite3")
    }

    @MainActor
    private func makeStore() throws -> AppStore {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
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
