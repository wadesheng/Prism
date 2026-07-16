import Foundation

enum PlansWorkspaceLayout {
    static let listMinimumWidth: CGFloat = 245
    static let listIdealWidth: CGFloat = 285
    static let listMaximumWidth: CGFloat = 340
    static let detailMinimumWidth: CGFloat = 460
    static let splitDividerWidth: CGFloat = 1

    static func supportsSplit(
        windowWidth: CGFloat,
        navigationWidth: CGFloat
    ) -> Bool {
        windowWidth - navigationWidth >=
            listMinimumWidth + detailMinimumWidth + splitDividerWidth
    }
}

enum PlanGoalAssessment: Equatable, Sendable {
    case alreadyFunded
    case onTrack
    case withinAcceptableDelay
    case offTrack
    case stalled
    case overdue
    case needsPlan
    case unavailable

    var title: String {
        switch self {
        case .alreadyFunded: "已经达成"
        case .onTrack: "按计划推进"
        case .withinAcceptableDelay: "可能延期"
        case .offTrack: "计划不足"
        case .stalled: "计划停滞"
        case .overdue: "目标逾期"
        case .needsPlan: "尚未设置计划"
        case .unavailable: "暂不可计算"
        }
    }

    var explanation: String {
        switch self {
        case .alreadyFunded: "当前已准备金额达到目标。"
        case .onTrack: "按当前投入计划可在目标日期前达成。"
        case .withinAcceptableDelay: "预计在允许延期范围内达成。"
        case .offTrack: "按当前投入计划无法在允许期限内达成。"
        case .stalled: "当前计划没有形成有效资金进展。"
        case .overdue: "目标已超过允许期限。"
        case .needsPlan: "目标缺口可见，但尚未设置月度投入计划。"
        case .unavailable: "目标输入存在冲突或超出支持范围。"
        }
    }

    var isKnownRisk: Bool {
        switch self {
        case .withinAcceptableDelay, .offTrack, .stalled, .overdue: true
        case .alreadyFunded, .onTrack, .needsPlan, .unavailable: false
        }
    }

    var isAssessed: Bool {
        self != .needsPlan && self != .unavailable
    }
}

enum PlanMilestoneTiming: Equatable, Sendable {
    case overdue(days: Int)
    case today
    case upcoming(days: Int)
    case unavailable

    fileprivate var signedDays: Int? {
        switch self {
        case let .overdue(days): -days
        case .today: 0
        case let .upcoming(days): days
        case .unavailable: nil
        }
    }

    var displayText: String {
        switch self {
        case let .overdue(days): "已逾期 \(days) 天"
        case .today: "今天"
        case let .upcoming(days): "\(days) 天后"
        case .unavailable: "日期可见，距离不可算"
        }
    }

    var isOverdue: Bool {
        if case .overdue = self { return true }
        return false
    }
}

extension GoalPriority {
    var plansTitle: String {
        switch self {
        case .low: "低"
        case .medium: "中"
        case .high: "高"
        case .critical: "关键"
        }
    }
}

struct PlanGoalPresentation: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let kind: GoalKind
    let priority: GoalPriority
    let targetDate: FinancialDate
    let targetTiming: PlanMilestoneTiming
    let preparationProgress: Double
    let preparedAmount: Money
    let targetAmount: Money
    let fundingGap: Money?
    let suggestedMonthlyContribution: Money?
    let hasFundingPlan: Bool
    let assessment: PlanGoalAssessment
}

struct PlanGoalRiskCoverage: Equatable, Sendable {
    let knownRiskCount: Int
    let needsPlanCount: Int
    let unavailableCount: Int
    let assessedCount: Int
}

struct PlanActionProgressPresentation: Equatable, Sendable {
    let currentPlanCount: Int
    let handledTaskCount: Int
    let totalTaskCount: Int
    let reconfirmationRequiredCount: Int

    var fraction: Double {
        guard totalTaskCount > 0 else { return 0 }
        return Double(handledTaskCount) / Double(totalTaskCount)
    }
}

enum PlanMilestoneKind: Equatable, Sendable {
    case financialGoal
    case actionPlanReview
    case actionPlanTarget
}

struct PlanMilestonePresentation: Equatable, Sendable {
    let title: String
    let kind: PlanMilestoneKind
    let date: FinancialDate
    let timing: PlanMilestoneTiming
    let target: WorkspaceTarget
}

struct PlansWorkspacePresentation: Equatable, Sendable {
    let goals: [PlanGoalPresentation]
    let goalRiskCoverage: PlanGoalRiskCoverage
    let actionProgress: PlanActionProgressPresentation?
    let nearestMilestone: PlanMilestonePresentation?

    var activeGoalCount: Int { goals.count }
}

struct PlansWorkspacePresenter: Sendable {
    private let goalEngine = GoalProjectionEngine()

    func present(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        displayTimeZone: TimeZone
    ) -> PlansWorkspacePresentation {
        let referenceFinancialDate = Self.financialDate(
            referenceDate,
            timeZone: .gmt
        )
        let fundingPlans = Dictionary(
            uniqueKeysWithValues: ledger.analysisInputState.goalFundingPlans.map {
                ($0.goalID, $0)
            }
        )
        let goals = ledger.analysisInputState.goals
            .filter { !$0.isArchived }
            .map { goal in
                goalPresentation(
                    goal,
                    fundingPlan: fundingPlans[goal.id],
                    referenceDate: referenceFinancialDate,
                    timeZone: displayTimeZone,
                    instant: referenceDate
                )
            }
            .sorted(by: Self.goalSort)
        let riskCoverage = PlanGoalRiskCoverage(
            knownRiskCount: goals.count { $0.assessment.isKnownRisk },
            needsPlanCount: goals.count { $0.assessment == .needsPlan },
            unavailableCount: goals.count { $0.assessment == .unavailable },
            assessedCount: goals.count { $0.assessment.isAssessed }
        )
        let currentPlans = ledger.actionPlanHistory.plans.filter { $0.archivedAt == nil }
        let actionProgress = currentPlans.isEmpty ? nil : PlanActionProgressPresentation(
            currentPlanCount: currentPlans.count,
            handledTaskCount: currentPlans.reduce(0) { count, plan in
                count + ActionPlanPresenter.handledTaskCount(in: plan)
            },
            totalTaskCount: currentPlans.reduce(0) { $0 + $1.tasks.count },
            reconfirmationRequiredCount: currentPlans.count {
                !$0.isComplete &&
                    ActionPlanPresenter.status(for: $0, ledger: ledger) ==
                    .reconfirmationRequired
            }
        )
        let milestones = Self.milestones(
            goals: goals,
            plans: currentPlans,
            referenceDate: referenceDate,
            timeZone: displayTimeZone
        )

        return PlansWorkspacePresentation(
            goals: goals,
            goalRiskCoverage: riskCoverage,
            actionProgress: actionProgress,
            nearestMilestone: milestones.sorted(by: Self.milestoneSort).first
        )
    }

    private func goalPresentation(
        _ goal: FinancialGoal,
        fundingPlan: GoalFundingPlan?,
        referenceDate: FinancialDate?,
        timeZone: TimeZone,
        instant: Date
    ) -> PlanGoalPresentation {
        let prepared = NSDecimalNumber(decimal: goal.preparedAmount.amount).doubleValue
        let target = NSDecimalNumber(decimal: goal.targetAmount.amount).doubleValue
        let progress = min(max(prepared / target, 0), 1)
        let timing = Self.timing(
            for: goal.targetDate,
            referenceDate: instant,
            timeZone: timeZone
        )
        guard let referenceDate else {
            return PlanGoalPresentation(
                id: goal.id,
                name: goal.name,
                kind: goal.kind,
                priority: goal.priority,
                targetDate: goal.targetDate,
                targetTiming: timing,
                preparationProgress: progress,
                preparedAmount: goal.preparedAmount,
                targetAmount: goal.targetAmount,
                fundingGap: nil,
                suggestedMonthlyContribution: nil,
                hasFundingPlan: fundingPlan != nil,
                assessment: .unavailable
            )
        }

        let result = goalEngine.analyze(
            GoalProjectionInput(
                goal: goal,
                fundingPlan: fundingPlan,
                referenceDate: referenceDate
            )
        )
        let facts = Self.goalFacts(from: result.outcome)
        return PlanGoalPresentation(
            id: goal.id,
            name: goal.name,
            kind: goal.kind,
            priority: goal.priority,
            targetDate: goal.targetDate,
            targetTiming: timing,
            preparationProgress: progress,
            preparedAmount: goal.preparedAmount,
            targetAmount: goal.targetAmount,
            fundingGap: facts.fundingGap,
            suggestedMonthlyContribution: facts.suggestedMonthlyContribution,
            hasFundingPlan: fundingPlan != nil,
            assessment: facts.assessment
        )
    }

    private static func goalFacts(
        from outcome: GoalProjectionOutcome
    ) -> (
        fundingGap: Money?,
        suggestedMonthlyContribution: Money?,
        assessment: PlanGoalAssessment
    ) {
        guard case let .available(metrics) = outcome else {
            return (nil, nil, .unavailable)
        }
        let suggestion: Money? = if case let .available(amount) =
            metrics.suggestedMonthlyContribution { amount } else { nil }
        let assessment: PlanGoalAssessment = switch metrics.currentPlan {
        case let .available(projection): Self.assessment(for: projection.status)
        case .unavailable: .needsPlan
        }
        return (metrics.fundingGap, suggestion, assessment)
    }

    private static func assessment(
        for status: GoalAttainmentStatus
    ) -> PlanGoalAssessment {
        switch status {
        case .alreadyFunded: .alreadyFunded
        case .onTrack: .onTrack
        case .withinAcceptableDelay: .withinAcceptableDelay
        case .offTrack: .offTrack
        case .stalled: .stalled
        case .overdue: .overdue
        }
    }

    private static func milestones(
        goals: [PlanGoalPresentation],
        plans: [ActionPlan],
        referenceDate: Date,
        timeZone: TimeZone
    ) -> [PlanMilestonePresentation] {
        let goalMilestones = goals.compactMap { goal -> PlanMilestonePresentation? in
            guard goal.preparationProgress < 1 else { return nil }
            return PlanMilestonePresentation(
                title: goal.name,
                kind: .financialGoal,
                date: goal.targetDate,
                timing: goal.targetTiming,
                target: .financialGoal(goal.id)
            )
        }
        let planMilestones = plans.flatMap { plan -> [PlanMilestonePresentation] in
            guard !plan.isComplete else { return [] }
            return [
                PlanMilestonePresentation(
                    title: plan.title,
                    kind: .actionPlanReview,
                    date: plan.reviewDate,
                    timing: timing(
                        for: plan.reviewDate,
                        referenceDate: referenceDate,
                        timeZone: timeZone
                    ),
                    target: .actionPlan(plan.id)
                ),
                PlanMilestonePresentation(
                    title: plan.title,
                    kind: .actionPlanTarget,
                    date: plan.targetDate,
                    timing: timing(
                        for: plan.targetDate,
                        referenceDate: referenceDate,
                        timeZone: timeZone
                    ),
                    target: .actionPlan(plan.id)
                ),
            ]
        }
        return goalMilestones + planMilestones
    }

    private static func timing(
        for date: FinancialDate,
        referenceDate: Date,
        timeZone: TimeZone
    ) -> PlanMilestoneTiming {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let reference = BusinessDateValidator.supportedComponents(
            for: referenceDate,
            calendar: calendar
        ), let referenceDay = BusinessDateValidator.startOfDay(
            year: reference.year,
            month: reference.month,
            day: reference.day,
            calendar: calendar
        ), let milestoneDay = BusinessDateValidator.startOfDay(
            year: date.year,
            month: date.month,
            day: date.day,
            calendar: calendar
        ), let days = calendar.dateComponents(
            [.day],
            from: referenceDay,
            to: milestoneDay
        ).day else {
            return .unavailable
        }
        if days < 0 { return .overdue(days: -days) }
        if days == 0 { return .today }
        return .upcoming(days: days)
    }

    private static func financialDate(
        _ date: Date,
        timeZone: TimeZone
    ) -> FinancialDate? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let components = BusinessDateValidator.supportedComponents(
            for: date,
            calendar: calendar
        ) else { return nil }
        return try? FinancialDate(
            year: components.year,
            month: components.month,
            day: components.day
        )
    }

    private static func goalSort(
        _ lhs: PlanGoalPresentation,
        _ rhs: PlanGoalPresentation
    ) -> Bool {
        let leftDate = dateKey(lhs.targetDate)
        let rightDate = dateKey(rhs.targetDate)
        if leftDate != rightDate { return leftDate < rightDate }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func milestoneSort(
        _ lhs: PlanMilestonePresentation,
        _ rhs: PlanMilestonePresentation
    ) -> Bool {
        let leftDays = lhs.timing.signedDays
        let rightDays = rhs.timing.signedDays
        switch (leftDays, rightDays) {
        case let (.some(left), .some(right)):
            if abs(left) != abs(right) { return abs(left) < abs(right) }
            if left != right { return left < right }
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        case (.none, .none):
            break
        }
        let leftDate = dateKey(lhs.date)
        let rightDate = dateKey(rhs.date)
        if leftDate != rightDate { return leftDate < rightDate }
        let leftKind = milestoneKindRank(lhs.kind)
        let rightKind = milestoneKindRank(rhs.kind)
        if leftKind != rightKind { return leftKind < rightKind }
        return targetKey(lhs.target) < targetKey(rhs.target)
    }

    private static func milestoneKindRank(_ kind: PlanMilestoneKind) -> Int {
        switch kind {
        case .financialGoal: 0
        case .actionPlanReview: 1
        case .actionPlanTarget: 2
        }
    }

    private static func targetKey(_ target: WorkspaceTarget) -> String {
        switch target {
        case let .financialGoal(id): "goal:\(id.uuidString)"
        case let .actionPlan(id): "plan:\(id.uuidString)"
        default: "other"
        }
    }

    private static func dateKey(_ date: FinancialDate) -> Int {
        date.year * 10_000 + date.month * 100 + date.day
    }
}
