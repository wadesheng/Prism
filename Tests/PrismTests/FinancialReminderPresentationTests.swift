import Foundation
import Testing
@testable import Prism

@Suite("Financial reminder presentation")
struct FinancialReminderPresentationTests {
    @Test("Only reminders backed by asset entities produce asset targets")
    func exactAssetRoutes() {
        let entityID = UUID()

        for kind in [
            FinancialReminderKind.assetMaturity,
            .insuranceRenewal,
            .staleData,
            .assetReview,
        ] {
            #expect(FinancialReminderNavigation.target(
                for: kind,
                entityID: entityID
            ) == .asset(entityID))
        }

        #expect(FinancialReminderNavigation.target(
            for: .accountReview,
            entityID: entityID
        ) == .account(entityID))
        #expect(FinancialReminderNavigation.target(
            for: .liabilityReview,
            entityID: entityID
        ) == .liability(entityID))

        for kind in [
            FinancialReminderKind.goalReview,
            .emergencyFund,
            .allocationBoundary,
            .actionPlanReview,
            .actionPlanReconfirmation,
        ] {
            #expect(FinancialReminderNavigation.target(
                for: kind,
                entityID: entityID
            ) == nil)
        }
    }
}
