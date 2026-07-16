import Foundation
import Testing
@testable import Prism

@Suite("Ledger workspace navigation")
struct LedgerWorkspaceNavigationTests {
    @Test("An unavailable target banner belongs only to its ledger mode")
    func unavailableOutcomeDoesNotLeakAcrossModes() {
        let navigator = LedgerWorkspaceNavigator()
        let outcome = LedgerTargetOutcome.unavailable(
            mode: .accounts,
            reason: .missing
        )

        #expect(navigator.reconciledTargetOutcome(
            outcome,
            currentMode: .liabilities,
            selectedID: nil,
            entries: []
        ) == nil)
    }
}
