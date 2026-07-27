import Foundation

enum FinancialReminderFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case critical
    case warning
    case info

    var id: String { rawValue }

    private var configuration: (title: String, severity: FinancialReminderSeverity?) {
        switch self {
        case .all: ("全部", nil)
        case .critical: ("立即", .critical)
        case .warning: ("近期", .warning)
        case .info: ("计划", .info)
        }
    }

    var title: String { configuration.title }

    func includes(_ reminder: FinancialReminder) -> Bool {
        configuration.severity.map { reminder.severity == $0 } ?? true
    }
}

enum FinancialReminderNavigation {
    static func target(for reminder: FinancialReminder) -> WorkspaceTarget? {
        target(for: reminder.kind, entityID: reminder.entityID)
    }

    static func target(
        for kind: FinancialReminderKind,
        entityID: UUID
    ) -> WorkspaceTarget? {
        switch kind {
        case .assetMaturity, .insuranceRenewal, .staleData:
            .asset(entityID)
        case .accountReview:
            .account(entityID)
        case .cashAccountShortfall:
            .account(entityID)
        case .liabilityReview:
            .liability(entityID)
        case .assetReview:
            .asset(entityID)
        case .goalReview, .emergencyFund, .allocationBoundary,
             .actionPlanReview, .actionPlanReconfirmation,
             .cashOverallShortfall,
             .expectedCashOccurrenceDue,
             .cashForecastStale:
            nil
        case .longTermBaselineStale,
             .longTermScenarioReview,
             .longTermShortfall,
             .longTermContributionGap:
            .longTermScenario(entityID)
        }
    }
}
