import Foundation

public struct ActionPlanReviewBuilder: Sendable {
    private let timeZone: TimeZone

    public init(timeZone: TimeZone) {
        self.timeZone = timeZone
    }

    public func build(
        plan: ActionPlan,
        ledger: LedgerSnapshot,
        reviewedAt: Date
    ) throws -> ActionPlanReview {
        guard BusinessDateValidator.isSupportedUTCInstant(reviewedAt) else {
            throw ActionPlanError.invalidReview
        }
        if ledger.reportingCurrency != plan.reportingCurrency {
            return try incompatibleReview(
                plan: plan,
                ledger: ledger,
                reviewedAt: reviewedAt,
                gap: .reportingCurrencyChanged
            )
        }
        guard let policy = ledger.analysisInputState.allocationPolicy,
              policy.id == plan.allocationPolicyID else {
            return try incompatibleReview(
                plan: plan,
                ledger: ledger,
                reviewedAt: reviewedAt,
                gap: .allocationPolicyChanged
            )
        }

        let statuses = canonicalStatuses(plan.tasks)
        var currentCategories: [ActionPlanCategorySnapshot] = []
        var changes: [ActionPlanCategoryChange] = []
        var gaps: Set<ActionPlanReviewGap> = [.attributionUnavailable]

        do {
            let report = try AnalysisPipeline().run(
                ledger: ledger,
                referenceDate: reviewedAt,
                staleAfterDays: 7,
                evidence: .empty
            )
            if report.snapshot.qualityIssues.contains(where: { $0.severity == .critical }) {
                gaps.insert(.criticalDataQuality)
            }
            guard case let .available(rebalancing) = report.portfolioAnalysis.rebalancing,
                  case let .available(metrics) = rebalancing.outcome else {
                gaps.insert(.categoryUnavailable)
                return try makeReview(
                    plan: plan,
                    ledger: ledger,
                    reviewedAt: reviewedAt,
                    statuses: statuses,
                    currentCategories: [],
                    changes: [],
                    gaps: gaps
                )
            }
            let metricsByCategory = Dictionary(
                uniqueKeysWithValues: metrics.categories.map { ($0.category, $0) }
            )
            for task in plan.tasks {
                let original = task.categorySnapshot
                guard let metric = metricsByCategory[original.category] else {
                    gaps.insert(.categoryUnavailable)
                    continue
                }
                let current = try ActionPlanCategorySnapshot(metric: metric)
                currentCategories.append(current)
                changes.append(try ActionPlanCategoryChange(
                    category: current.category,
                    valueChange: current.currentValue.subtracting(original.currentValue),
                    weightChange: current.currentWeight - original.currentWeight,
                    returnedToRange: current.status == .withinRange
                ))
            }
        } catch {
            gaps.insert(.categoryUnavailable)
            currentCategories = []
            changes = []
        }

        return try makeReview(
            plan: plan,
            ledger: ledger,
            reviewedAt: reviewedAt,
            statuses: statuses,
            currentCategories: currentCategories,
            changes: changes,
            gaps: gaps
        )
    }

    private func incompatibleReview(
        plan: ActionPlan,
        ledger: LedgerSnapshot,
        reviewedAt: Date,
        gap: ActionPlanReviewGap
    ) throws -> ActionPlanReview {
        try makeReview(
            plan: plan,
            ledger: ledger,
            reviewedAt: reviewedAt,
            statuses: canonicalStatuses(plan.tasks),
            currentCategories: [],
            changes: [],
            gaps: [.attributionUnavailable, gap]
        )
    }

    private func makeReview(
        plan: ActionPlan,
        ledger: LedgerSnapshot,
        reviewedAt: Date,
        statuses: [ActionPlanTaskStatusFact],
        currentCategories: [ActionPlanCategorySnapshot],
        changes: [ActionPlanCategoryChange],
        gaps: Set<ActionPlanReviewGap>
    ) throws -> ActionPlanReview {
        _ = timeZone
        return try ActionPlanReview(
            id: UUID(),
            reviewedAt: reviewedAt,
            sourceLedgerRevision: ledger.revision,
            taskStatuses: statuses,
            currentCategories: currentCategories.sorted {
                $0.category.rawValue < $1.category.rawValue
            },
            changes: changes.sorted { $0.category.rawValue < $1.category.rawValue },
            gaps: gaps.sorted { $0.rawValue < $1.rawValue },
            originalTasks: plan.tasks
        )
    }

    private func canonicalStatuses(
        _ tasks: [ActionPlanTask]
    ) -> [ActionPlanTaskStatusFact] {
        tasks.map { ActionPlanTaskStatusFact(taskID: $0.id, status: $0.status) }
            .sorted { $0.taskID.uuidString < $1.taskID.uuidString }
    }
}
