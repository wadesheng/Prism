import Foundation

public enum ActionPlanPresentationStatus: String, Equatable, Sendable {
    case active
    case completed
    case archived
    case reconfirmationRequired

    public var title: String {
        switch self {
        case .active: "执行中"
        case .completed: "已结束"
        case .archived: "已归档"
        case .reconfirmationRequired: "需重新确认"
        }
    }
}

public struct ActionPlanListRowPresentation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let status: ActionPlanPresentationStatus
    public let progress: Double
    public let progressText: String
    public let reviewLabel: String
}

public struct ActionPlanTaskPresentation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let category: String
    public let direction: String
    public let priority: String
    public let status: ActionPlanTaskStatus
    public let currentWeight: String
    public let targetWeight: String
    public let boundaryAdjustment: String
    public let targetAdjustment: String
}

public struct ActionPlanReviewPresentation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let reviewedAt: String
    public let summary: String
    public let gapTexts: [String]
}

public struct ActionPlanDetailPresentation: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let status: ActionPlanPresentationStatus
    public let progress: Double
    public let sourceText: String
    public let scheduleText: String
    public let dataGapTexts: [String]
    public let tasks: [ActionPlanTaskPresentation]
    public let latestReview: ActionPlanReviewPresentation?
}

public struct ActionPlanConfirmationDraft: Equatable, Sendable {
    public var title: String
    public var reviewDate: FinancialDate
    public var targetDate: FinancialDate
    private let confirmationDate: FinancialDate

    public init(referenceDate: Date, timeZone: TimeZone) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let review = calendar.date(byAdding: .day, value: 14, to: referenceDate),
              let target = calendar.date(byAdding: .day, value: 30, to: referenceDate) else {
            throw ActionPlanError.invalidDateOrder
        }
        title = "资产配置复核"
        confirmationDate = try Self.financialDate(referenceDate, calendar: calendar)
        reviewDate = try Self.financialDate(review, calendar: calendar)
        targetDate = try Self.financialDate(target, calendar: calendar)
    }

    public var validationMessage: String? {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "请输入计划名称。"
        }
        guard title.utf8.count <= 512 else {
            return "计划名称过长。"
        }
        guard Self.dateKey(reviewDate) >= Self.dateKey(confirmationDate),
              Self.dateKey(targetDate) >= Self.dateKey(confirmationDate) else {
            return "复盘日和目标日不能早于确认日。"
        }
        guard Self.dateKey(reviewDate) <= Self.dateKey(targetDate) else {
            return "复盘日不能晚于目标日。"
        }
        return nil
    }

    private static func financialDate(_ date: Date, calendar: Calendar) throws -> FinancialDate {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return try FinancialDate(
            year: components.year ?? 0,
            month: components.month ?? 0,
            day: components.day ?? 0
        )
    }

    private static func dateKey(_ date: FinancialDate) -> Int {
        date.year * 10_000 + date.month * 100 + date.day
    }
}

public struct ActionPlanPresenter: Sendable {
    private let moneyFormatter = MoneyFormatter()

    public init() {}

    public func listRows(
        history: ActionPlanHistory,
        ledger: LedgerSnapshot,
        referenceDate: Date,
        timeZone: TimeZone
    ) -> [ActionPlanListRowPresentation] {
        history.plans.map { plan in
            let progress = Self.progress(plan)
            return ActionPlanListRowPresentation(
                id: plan.id,
                title: plan.title,
                status: Self.status(
                    archived: plan.archivedAt != nil,
                    complete: plan.isComplete,
                    requiresReconfirmation: Self.requiresReconfirmation(plan, ledger: ledger)
                ),
                progress: progress,
                progressText: "\(Self.finishedCount(plan))/\(plan.tasks.count) 项已处理",
                reviewLabel: Self.reviewLabel(
                    plan.reviewDate,
                    referenceDate: referenceDate,
                    timeZone: timeZone
                )
            )
        }
    }

    public func detail(
        plan: ActionPlan,
        ledger: LedgerSnapshot,
        referenceDate: Date,
        timeZone: TimeZone
    ) -> ActionPlanDetailPresentation {
        let status = Self.status(
            archived: plan.archivedAt != nil,
            complete: plan.isComplete,
            requiresReconfirmation: Self.requiresReconfirmation(plan, ledger: ledger)
        )
        let tasks = plan.tasks.map { task in
            ActionPlanTaskPresentation(
                id: task.id,
                category: Self.categoryName(task.categorySnapshot.category),
                direction: task.direction == .increase ? "提高类别配置" : "降低类别配置",
                priority: Self.priorityText(task.priority),
                status: task.status,
                currentWeight: Self.percent(task.categorySnapshot.currentWeight),
                targetWeight: Self.percent(task.categorySnapshot.targetWeight),
                boundaryAdjustment: moneyFormatter.string(
                    from: task.categorySnapshot.adjustmentToNearestBoundary
                ),
                targetAdjustment: moneyFormatter.string(
                    from: task.categorySnapshot.adjustmentToTarget
                )
            )
        }
        let latest = plan.reviews.last.map { review in
            ActionPlanReviewPresentation(
                id: review.id,
                reviewedAt: review.reviewedAt.formatted(date: .abbreviated, time: .shortened),
                summary: review.changes.isEmpty
                    ? "本次复盘没有可比较的类别证据。"
                    : "已比较 \(review.changes.count) 个类别；任务状态均来自手动记录。",
                gapTexts: review.gaps.map(Self.reviewGapText)
            )
        }
        return ActionPlanDetailPresentation(
            id: plan.id,
            title: plan.title,
            status: status,
            progress: Self.progress(plan),
            sourceText: "账本修订 \(plan.sourceLedgerRevision) · \(plan.formulaVersion)",
            scheduleText: "复盘 \(Self.format(plan.reviewDate)) · 目标 \(Self.format(plan.targetDate))",
            dataGapTexts: plan.dataGaps.map(Self.dataGapText),
            tasks: tasks,
            latestReview: latest
        )
    }

    public static func status(
        archived: Bool,
        complete: Bool,
        requiresReconfirmation: Bool
    ) -> ActionPlanPresentationStatus {
        if archived { return .archived }
        if complete { return .completed }
        if requiresReconfirmation { return .reconfirmationRequired }
        return .active
    }

    public static func unavailableReason(for error: ActionPlanProposalError) -> String {
        switch error {
        case .invalidReferenceDate: "当前分析日期不可用。"
        case .allocationPolicyMissing: "请先设置类别配置区间。"
        case .rebalancingUnavailable: "当前账本证据不足，无法生成配置计划。"
        case .noOutOfRangeCategories: "所有类别均在配置区间内，无需创建计划。"
        case .fingerprintFailed: "无法生成可复核的提案指纹。"
        }
    }

    public static func reviewGapText(_ gap: ActionPlanReviewGap) -> String {
        switch gap {
        case .attributionUnavailable: "只能比较前后事实，不能归因于该计划。"
        case .reportingCurrencyChanged: "报告币种已变化，前后金额不可直接比较。"
        case .allocationPolicyChanged: "配置策略已变化，需要重新确认比较基础。"
        case .categoryUnavailable: "部分原始类别当前缺少可比较证据。"
        case .criticalDataQuality: "当前存在严重数据质量问题。"
        }
    }

    private static func requiresReconfirmation(
        _ plan: ActionPlan,
        ledger: LedgerSnapshot
    ) -> Bool {
        ledger.reportingCurrency != plan.reportingCurrency ||
            ledger.analysisInputState.allocationPolicy?.id != plan.allocationPolicyID
    }

    private static func finishedCount(_ plan: ActionPlan) -> Int {
        plan.tasks.count { $0.status == .completed || $0.status == .skipped }
    }

    private static func progress(_ plan: ActionPlan) -> Double {
        guard !plan.tasks.isEmpty else { return 0 }
        return Double(finishedCount(plan)) / Double(plan.tasks.count)
    }

    private static func reviewLabel(
        _ date: FinancialDate,
        referenceDate: Date,
        timeZone: TimeZone
    ) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let reference = BusinessDateValidator.supportedComponents(
            for: referenceDate,
            calendar: calendar
        ), let start = BusinessDateValidator.startOfDay(
            year: reference.year,
            month: reference.month,
            day: reference.day,
            calendar: calendar
        ), let due = BusinessDateValidator.startOfDay(
            year: date.year,
            month: date.month,
            day: date.day,
            calendar: calendar
        ), let days = calendar.dateComponents([.day], from: start, to: due).day else {
            return "复盘日 \(format(date))"
        }
        if days < 0 { return "已逾期 \(-days) 天" }
        if days == 0 { return "今天复盘" }
        return "\(days) 天后复盘"
    }

    private static func dataGapText(_ gap: ActionPlanDataGap) -> String {
        switch gap {
        case .staleData: "创建时存在过期估值。"
        case .criticalDataQuality: "创建时存在严重数据质量问题。"
        case .executionEvidenceMissing: "任务执行状态仅由你手动记录。"
        }
    }

    private static func priorityText(_ priority: ActionPlanPriority) -> String {
        switch priority {
        case .critical: "最高"
        case .high: "高"
        case .medium: "中"
        case .low: "低"
        }
    }

    private static func percent(_ value: Decimal) -> String {
        let number = NSDecimalNumber(decimal: value).doubleValue
        return number.formatted(.percent.precision(.fractionLength(1)))
    }

    private static func format(_ date: FinancialDate) -> String {
        String(format: "%04d-%02d-%02d", date.year, date.month, date.day)
    }

    private static func categoryName(_ category: AssetCategory) -> String {
        switch category {
        case .cash: "现金"
        case .deposit: "存款"
        case .stock: "股票"
        case .fund: "基金"
        case .wealthManagement: "理财"
        case .bond: "债券"
        case .realEstate: "房产"
        case .insuranceCashValue: "保险现金价值"
        case .pension: "养老金"
        case .other: "其他资产"
        }
    }
}
