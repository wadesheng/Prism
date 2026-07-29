import Foundation
import Testing
@testable import Prism

@Suite("Financial reminder presentation")
struct FinancialReminderPresentationTests {
    @Test("Every reminder kind maps to one explicit user action status")
    func canonicalActionStatuses() {
        let expectations: [FinancialReminderKind: FinancialActionStatus] = [
            .assetMaturity: .pendingConfirmation,
            .insuranceRenewal: .pendingConfirmation,
            .goalReview: .needsAttention,
            .emergencyFund: .needsAttention,
            .allocationBoundary: .needsAttention,
            .staleData: .needsData,
            .actionPlanReview: .pendingDecision,
            .actionPlanReconfirmation: .recalculationRecommended,
            .accountReview: .pendingUpdate,
            .liabilityReview: .pendingUpdate,
            .assetReview: .pendingUpdate,
            .cashOverallShortfall: .needsAttention,
            .cashAccountShortfall: .needsAttention,
            .expectedCashOccurrenceDue: .pendingConfirmation,
            .cashForecastStale: .recalculationRecommended,
            .longTermBaselineStale: .recalculationRecommended,
            .longTermScenarioReview: .recalculationRecommended,
            .longTermShortfall: .needsAttention,
            .longTermContributionGap: .needsAttention,
        ]

        #expect(Set(expectations.keys) == Set(FinancialReminderKind.allCases))
        #expect(Set(expectations.values) == Set(FinancialActionStatus.allCases))
        for (kind, expectedStatus) in expectations {
            #expect(FinancialActionStatus.status(for: kind) == expectedStatus)
            #expect(!expectedStatus.title.isEmpty)
            #expect(!expectedStatus.guidance.isEmpty)
        }
    }

    @Test("Every reminder routes to its owning actionable surface")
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
        #expect(FinancialReminderNavigation.target(
            for: .expectedCashOccurrenceDue,
            entityID: entityID
        ) == .cashOccurrence(entityID))
        for kind in [
            FinancialReminderKind
                .cashOverallShortfall,
            .cashAccountShortfall,
            .cashForecastStale,
        ] {
            #expect(FinancialReminderNavigation.target(
                for: kind,
                entityID: entityID
            ) == .cashSafety)
        }
        for kind in [
            FinancialReminderKind.goalReview,
            .emergencyFund,
        ] {
            #expect(FinancialReminderNavigation.target(
                for: kind,
                entityID: entityID
            ) == .financialGoal(entityID))
        }
        #expect(FinancialReminderNavigation.target(
            for: .allocationBoundary,
            entityID: entityID
        ) == .analysisInput(.allocation))
        for kind in [
            FinancialReminderKind.actionPlanReview,
            .actionPlanReconfirmation,
        ] {
            #expect(FinancialReminderNavigation.target(
                for: kind,
                entityID: entityID
            ) == .actionPlan(entityID))
        }
        for kind in [
            FinancialReminderKind.longTermBaselineStale,
            .longTermScenarioReview,
            .longTermShortfall,
            .longTermContributionGap,
        ] {
            #expect(FinancialReminderNavigation.target(
                for: kind,
                entityID: entityID
            ) == .longTermScenario(entityID))
        }
    }
}
