import Testing
@testable import Prism

@Suite("AppBootstrapTests")
struct AppBootstrapTests {
    private enum Failure: Error { case expected }

    @Test("Shared app context returns one store identity to every window")
    @MainActor
    func sharedStoreIdentity() throws {
        let context = SharedAppContext()
        let first = try #require(context.store)
        let second = try #require(context.store)

        #expect(first === second)
    }

    @Test("Failed bootstrap can retry with the same safe factory boundary")
    @MainActor
    func retryAfterFailure() throws {
        let expectedStore = try AppBootstrap.makeStore()
        var attempts = 0
        let context = SharedAppContext {
            attempts += 1
            if attempts == 1 { throw Failure.expected }
            return expectedStore
        }

        #expect(context.store == nil)
        #expect(context.failure == .ledgerInitialization)
        context.retry()
        #expect(context.store === expectedStore)
        #expect(context.failure == nil)
    }
}
