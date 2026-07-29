import Foundation

enum FinancialActionStatus: String, CaseIterable, Hashable, Sendable {
    case pendingUpdate
    case needsData
    case pendingConfirmation
    case needsAttention
    case pendingDecision
    case recalculationRecommended

    var title: String {
        switch self {
        case .pendingUpdate: "待更新"
        case .needsData: "需补数据"
        case .pendingConfirmation: "待确认"
        case .needsAttention: "需关注"
        case .pendingDecision: "待决策"
        case .recalculationRecommended: "建议重新测算"
        }
    }

    var guidance: String {
        switch self {
        case .pendingUpdate:
            "打开对应对象，核对并保存最新事实。"
        case .needsData:
            "补齐该项所需事实后，相关结论会自动更新。"
        case .pendingConfirmation:
            "确认实际结果、日期或状态，不会自动修改账本。"
        case .needsAttention:
            "先查看触发证据，再决定是否调整计划。"
        case .pendingDecision:
            "现有事实足以做选择，请明确记录你的决定。"
        case .recalculationRecommended:
            "输入或基线已变化，建议基于最新事实重新测算。"
        }
    }

    static func status(for kind: FinancialReminderKind) -> Self {
        switch kind {
        case .accountReview, .liabilityReview, .assetReview:
            .pendingUpdate
        case .staleData:
            .needsData
        case .assetMaturity, .insuranceRenewal,
             .expectedCashOccurrenceDue:
            .pendingConfirmation
        case .goalReview, .emergencyFund, .allocationBoundary,
             .cashOverallShortfall, .cashAccountShortfall,
             .longTermShortfall, .longTermContributionGap:
            .needsAttention
        case .actionPlanReview:
            .pendingDecision
        case .actionPlanReconfirmation, .cashForecastStale,
             .longTermBaselineStale, .longTermScenarioReview:
            .recalculationRecommended
        }
    }
}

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
        includes(severity: reminder.severity)
    }

    func includes(severity: FinancialReminderSeverity) -> Bool {
        configuration.severity.map { severity == $0 } ?? true
    }
}

enum FinancialReminderNavigation {
    static func target(
        for reminder: FinancialReminder,
        ledger: LedgerSnapshot? = nil
    ) -> WorkspaceTarget {
        if reminder.kind == .emergencyFund,
           let ledger,
           !ledger.analysisInputState.goals
            .contains(where: {
                $0.id == reminder.entityID
            }) {
            return .analysisInput(.goals)
        }
        return target(
            for: reminder.kind,
            entityID: reminder.entityID
        )
    }

    static func target(
        for kind: FinancialReminderKind,
        entityID: UUID
    ) -> WorkspaceTarget {
        switch kind {
        case .assetMaturity, .insuranceRenewal, .staleData:
            .asset(entityID)
        case .accountReview:
            .account(entityID)
        case .cashAccountShortfall,
             .cashOverallShortfall,
             .cashForecastStale:
            .cashSafety
        case .liabilityReview:
            .liability(entityID)
        case .assetReview:
            .asset(entityID)
        case .expectedCashOccurrenceDue:
            .cashOccurrence(entityID)
        case .goalReview, .emergencyFund:
            .financialGoal(entityID)
        case .allocationBoundary:
            .analysisInput(.allocation)
        case .actionPlanReview,
             .actionPlanReconfirmation:
            .actionPlan(entityID)
        case .longTermBaselineStale,
             .longTermScenarioReview,
             .longTermShortfall,
             .longTermContributionGap:
            .longTermScenario(entityID)
        }
    }
}
