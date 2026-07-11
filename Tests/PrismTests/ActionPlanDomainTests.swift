import Foundation
import Testing
@testable import Prism

@Suite("Validated action plan domain")
struct ActionPlanDomainTests {
    private let createdAt = Date(timeIntervalSince1970: 1_783_756_800)

    @Test("Category evidence and manual task state round-trip without losing facts")
    func categoryAndTaskRoundTrip() throws {
        let category = try ActionPlanCategorySnapshot(metric: cashMetric())
        let task = try ActionPlanTask(
            id: UUID(uuidString: "20000000-0000-0000-0000-000000000001")!,
            categorySnapshot: category,
            priority: .high,
            status: .pending,
            statusUpdatedAt: createdAt,
            targetDate: FinancialDate(year: 2026, month: 8, day: 10),
            reviewDate: FinancialDate(year: 2026, month: 7, day: 25)
        )

        #expect(category.status == .belowMinimum)
        #expect(category.adjustmentToNearestBoundary == (try Money(10_000, currency: .cny)))
        #expect(category.adjustmentToTarget == (try Money(20_000, currency: .cny)))
        #expect(task.direction == .increase)
        #expect(try JSONDecoder().decode(
            ActionPlanTask.self,
            from: JSONEncoder().encode(task)
        ) == task)

        let changedAt = createdAt.addingTimeInterval(60)
        let completed = try task.updatingStatus(.completed, at: changedAt)
        #expect(completed.status == .completed)
        #expect(completed.statusUpdatedAt == changedAt)
        #expect(completed.id == task.id)
        #expect(completed.categorySnapshot == task.categorySnapshot)
    }

    @Test("Category decoding rejects forged status, adjustment, and currency")
    func categoryTamperResistance() throws {
        let snapshot = try ActionPlanCategorySnapshot(metric: cashMetric())
        let encoded = try JSONEncoder().encode(snapshot)
        let source = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )

        var statusObject = source
        statusObject["status"] = AllocationRangeStatus.withinRange.rawValue
        #expect(throws: ActionPlanError.invalidCategorySnapshot) {
            try JSONDecoder().decode(
                ActionPlanCategorySnapshot.self,
                from: JSONSerialization.data(withJSONObject: statusObject)
            )
        }

        var adjustmentObject = source
        var targetAdjustment = try #require(
            adjustmentObject["adjustmentToTarget"] as? [String: Any]
        )
        targetAdjustment["amount"] = 99_999
        adjustmentObject["adjustmentToTarget"] = targetAdjustment
        #expect(throws: ActionPlanError.invalidCategorySnapshot) {
            try JSONDecoder().decode(
                ActionPlanCategorySnapshot.self,
                from: JSONSerialization.data(withJSONObject: adjustmentObject)
            )
        }

        var currencyObject = source
        var currentValue = try #require(currencyObject["currentValue"] as? [String: Any])
        currentValue["currency"] = Currency.usd.rawValue
        currencyObject["currentValue"] = currentValue
        #expect(throws: ActionPlanError.invalidCategorySnapshot) {
            try JSONDecoder().decode(
                ActionPlanCategorySnapshot.self,
                from: JSONSerialization.data(withJSONObject: currencyObject)
            )
        }
    }

    @Test("Tasks reject inverted dates and timestamps that move backward")
    func taskDateValidation() throws {
        let snapshot = try ActionPlanCategorySnapshot(metric: cashMetric())
        #expect(throws: ActionPlanError.invalidDateOrder) {
            try ActionPlanTask(
                id: UUID(),
                categorySnapshot: snapshot,
                priority: .medium,
                status: .pending,
                statusUpdatedAt: createdAt,
                targetDate: FinancialDate(year: 2026, month: 8, day: 10),
                reviewDate: FinancialDate(year: 2026, month: 8, day: 11)
            )
        }

        let task = try ActionPlanTask(
            id: UUID(),
            categorySnapshot: snapshot,
            priority: .medium,
            status: .inProgress,
            statusUpdatedAt: createdAt,
            targetDate: FinancialDate(year: 2026, month: 8, day: 10),
            reviewDate: FinancialDate(year: 2026, month: 8, day: 1)
        )
        #expect(throws: ActionPlanError.statusTimeMovedBackward) {
            try task.updatingStatus(
                .completed,
                at: createdAt.addingTimeInterval(-1)
            )
        }
        #expect(throws: ActionPlanError.invalidStatusUpdatedAt) {
            try task.updatingStatus(
                .completed,
                at: Date(timeIntervalSinceReferenceDate: .infinity)
            )
        }
    }

    @Test("Plans derive completion and reject forged review comparisons")
    func planReviewValidation() throws {
        let task = try makeTask(id: UUID(uuidString: "30000000-0000-0000-0000-000000000001")!)
        let current = task.categorySnapshot
        let review = try ActionPlanReview(
            id: UUID(uuidString: "40000000-0000-0000-0000-000000000001")!,
            reviewedAt: createdAt.addingTimeInterval(3_600),
            sourceLedgerRevision: 13,
            taskStatuses: [
                ActionPlanTaskStatusFact(taskID: task.id, status: .pending),
            ],
            currentCategories: [current],
            changes: [
                try ActionPlanCategoryChange(
                    category: .cash,
                    valueChange: Money.zero(currency: .cny),
                    weightChange: .zero,
                    returnedToRange: false
                ),
            ],
            gaps: [.attributionUnavailable],
            originalTasks: [task]
        )
        let plan = try makePlan(tasks: [task], reviews: [review])
        #expect(plan.isComplete == false)
        #expect(try JSONDecoder().decode(
            ActionPlan.self,
            from: JSONEncoder().encode(plan)
        ) == plan)

        var object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any]
        )
        var reviews = try #require(object["reviews"] as? [[String: Any]])
        var changes = try #require(reviews[0]["changes"] as? [[String: Any]])
        changes[0]["returnedToRange"] = true
        reviews[0]["changes"] = changes
        object["reviews"] = reviews
        #expect(throws: ActionPlanError.invalidReview) {
            try JSONDecoder().decode(
                ActionPlan.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }


        var partialComparison = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any]
        )
        var partialReviews = try #require(partialComparison["reviews"] as? [[String: Any]])
        partialReviews[0]["currentCategories"] = []
        partialReviews[0]["changes"] = []
        partialComparison["reviews"] = partialReviews
        #expect(throws: ActionPlanError.invalidReview) {
            try JSONDecoder().decode(
                ActionPlan.self,
                from: JSONSerialization.data(withJSONObject: partialComparison)
            )
        }

        var incompatibleComparison = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any]
        )
        var incompatibleReviews = try #require(
            incompatibleComparison["reviews"] as? [[String: Any]]
        )
        incompatibleReviews[0]["gaps"] = [
            ActionPlanReviewGap.attributionUnavailable.rawValue,
            ActionPlanReviewGap.reportingCurrencyChanged.rawValue,
        ]
        incompatibleComparison["reviews"] = incompatibleReviews
        #expect(throws: ActionPlanError.invalidReview) {
            try JSONDecoder().decode(
                ActionPlan.self,
                from: JSONSerialization.data(withJSONObject: incompatibleComparison)
            )
        }

        var missingAttribution = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any]
        )
        var attributionReviews = try #require(
            missingAttribution["reviews"] as? [[String: Any]]
        )
        attributionReviews[0]["gaps"] = []
        missingAttribution["reviews"] = attributionReviews
        #expect(throws: ActionPlanError.invalidReview) {
            try JSONDecoder().decode(
                ActionPlan.self,
                from: JSONSerialization.data(withJSONObject: missingAttribution)
            )
        }
    }

    @Test("Plans fail closed for unknown versions, missing execution gaps, and past dates")
    func planTruthBoundary() throws {
        let plan = try makePlan()
        var unknownVersion = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any]
        )
        unknownVersion["formatVersion"] = 99
        #expect(throws: ActionPlanError.invalidPlan) {
            try JSONDecoder().decode(
                ActionPlan.self,
                from: JSONSerialization.data(withJSONObject: unknownVersion)
            )
        }

        var missingGap = unknownVersion
        missingGap["formatVersion"] = ActionPlan.formatVersion
        missingGap["dataGaps"] = []
        #expect(throws: ActionPlanError.invalidPlan) {
            try JSONDecoder().decode(
                ActionPlan.self,
                from: JSONSerialization.data(withJSONObject: missingGap)
            )
        }

        var forgedFingerprint = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) as? [String: Any]
        )
        forgedFingerprint["proposalFingerprint"] = String(repeating: "0", count: 64)
        #expect(throws: ActionPlanError.invalidPlan) {
            try JSONDecoder().decode(
                ActionPlan.self,
                from: JSONSerialization.data(withJSONObject: forgedFingerprint)
            )
        }

        let pastReview = try FinancialDate(year: 2025, month: 7, day: 1)
        let pastTarget = try FinancialDate(year: 2025, month: 8, day: 1)
        let pastTask = try ActionPlanTask(
            id: UUID(),
            categorySnapshot: ActionPlanCategorySnapshot(metric: cashMetric()),
            priority: .high,
            status: .pending,
            statusUpdatedAt: createdAt,
            targetDate: pastTarget,
            reviewDate: pastReview
        )
        #expect(throws: ActionPlanError.invalidDateOrder) {
            try ActionPlan(
                id: UUID(),
                title: "过去的计划",
                createdAt: createdAt,
                targetDate: pastTarget,
                reviewDate: pastReview,
                sourceLedgerRevision: 12,
                reportingCurrency: .cny,
                formulaVersion: "1",
                allocationPolicyID: UUID(),
                proposalFingerprint: "past-plan",
                dataQuality: ActionPlanDataQualitySummary(
                    criticalCount: 0,
                    warningCount: 0,
                    infoCount: 0
                ),
                dataGaps: [.executionEvidenceMissing],
                tasks: [pastTask],
                reviews: [],
                archivedAt: nil
            )
        }
    }

    @Test("History keeps canonical order, rejects fingerprints, and evicts oldest archived plan")
    func boundedHistory() throws {
        let first = try makePlan(
            id: UUID(uuidString: "50000000-0000-0000-0000-000000000001")!,
            sourceLedgerRevision: 1,
            createdAt: createdAt,
            archivedAt: createdAt.addingTimeInterval(100)
        )
        let second = try makePlan(
            id: UUID(uuidString: "50000000-0000-0000-0000-000000000002")!,
            sourceLedgerRevision: 2,
            createdAt: createdAt.addingTimeInterval(1)
        )
        var history = try ActionPlanHistory.empty.appending(second)
        history = try history.appending(first)
        #expect(history.plans.map(\.id) == [second.id, first.id])
        let restoredHistory = try history.markingRestored(at: 1)
        #expect(restoredHistory.plans.count == 2)
        #expect(Set(restoredHistory.plans.map(\.proposalFingerprint)).count == 2)
        #expect(restoredHistory.plans.allSatisfy { $0.restoredAtLedgerRevision == 1 })
        #expect(Set(restoredHistory.plans.map(\.sourceLedgerRevision)) == [1, 2])
        #expect(throws: ActionPlanError.duplicateProposalFingerprint) {
            try history.appending(try makePlan(
                id: UUID(),
                sourceLedgerRevision: second.sourceLedgerRevision,
                createdAt: createdAt.addingTimeInterval(2)
            ))
        }

        var plans = [first]
        for index in 1..<ActionPlanHistory.maximumPlanCount {
            plans.append(try makePlan(
                id: UUID(),
                sourceLedgerRevision: index + 20,
                createdAt: createdAt.addingTimeInterval(TimeInterval(index + 10))
            ))
        }
        let full = try ActionPlanHistory(plans: plans)
        let newest = try makePlan(
            id: UUID(),
            sourceLedgerRevision: 1_000,
            createdAt: createdAt.addingTimeInterval(1_000)
        )
        let evicted = try full.appending(newest)
        #expect(evicted.plans.count == ActionPlanHistory.maximumPlanCount)
        #expect(evicted.plans.contains { $0.id == first.id } == false)
        #expect(evicted.plans.first?.id == newest.id)
    }

    @Test("History never silently removes an active plan")
    func activeHistoryCapacity() throws {
        let plans = try (0..<ActionPlanHistory.maximumPlanCount).map { index in
            try makePlan(
                id: UUID(),
                sourceLedgerRevision: index,
                createdAt: createdAt.addingTimeInterval(TimeInterval(index))
            )
        }
        let history = try ActionPlanHistory(plans: plans)
        #expect(throws: ActionPlanError.historyFull) {
            try history.appending(try makePlan(
                id: UUID(),
                sourceLedgerRevision: 1_000,
                createdAt: createdAt.addingTimeInterval(1_000)
            ))
        }
    }

    private func makeTask(
        id: UUID = UUID(),
        statusUpdatedAt: Date? = nil
    ) throws -> ActionPlanTask {
        try ActionPlanTask(
            id: id,
            categorySnapshot: ActionPlanCategorySnapshot(metric: cashMetric()),
            priority: .high,
            status: .pending,
            statusUpdatedAt: statusUpdatedAt ?? createdAt,
            targetDate: FinancialDate(year: 2026, month: 8, day: 10),
            reviewDate: FinancialDate(year: 2026, month: 7, day: 25)
        )
    }

    private func makePlan(
        id: UUID = UUID(uuidString: "50000000-0000-0000-0000-000000000010")!,
        sourceLedgerRevision: Int = 12,
        createdAt: Date? = nil,
        tasks: [ActionPlanTask]? = nil,
        reviews: [ActionPlanReview] = [],
        archivedAt: Date? = nil
    ) throws -> ActionPlan {
        let planCreatedAt = createdAt ?? self.createdAt
        let task = try makeTask(statusUpdatedAt: planCreatedAt)
        let planTasks = tasks ?? [task]
        let policyID = UUID(uuidString: "60000000-0000-0000-0000-000000000001")!
        let fingerprint = try ActionPlanFingerprint.make(
            revision: sourceLedgerRevision,
            currency: .cny,
            policyID: policyID,
            formulaVersion: "1",
            tasks: planTasks.map { ($0.categorySnapshot, $0.priority) }
        )
        return try ActionPlan(
            id: id,
            title: "复核资产配置",
            createdAt: planCreatedAt,
            targetDate: FinancialDate(year: 2026, month: 8, day: 10),
            reviewDate: FinancialDate(year: 2026, month: 7, day: 25),
            sourceLedgerRevision: sourceLedgerRevision,
            reportingCurrency: .cny,
            formulaVersion: "1",
            allocationPolicyID: policyID,
            proposalFingerprint: fingerprint,
            dataQuality: try ActionPlanDataQualitySummary(
                criticalCount: 0,
                warningCount: 1,
                infoCount: 2
            ),
            dataGaps: [.executionEvidenceMissing],
            tasks: planTasks,
            reviews: reviews,
            archivedAt: archivedAt
        )
    }

    private func cashMetric() throws -> CategoryRebalancingMetric {
        let cash = try Asset(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000001")!,
            name: "现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let stock = try Asset(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000002")!,
            name: "权益",
            category: .stock,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .low
        )
        let valuations = [
            try Valuation(
                assetID: cash.id,
                value: Money(20_000, currency: .cny),
                asOf: createdAt,
                source: "手动",
                method: .manual
            ),
            try Valuation(
                assetID: stock.id,
                value: Money(80_000, currency: .cny),
                asOf: createdAt,
                source: "手动",
                method: .manual
            ),
        ]
        let policy = try AllocationPolicy(
            effectiveAt: createdAt,
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: Decimal(string: "0.3")!,
                    targetWeight: Decimal(string: "0.4")!,
                    maximumWeight: Decimal(string: "0.5")!
                ),
                CategoryAllocationRange(
                    category: .stock,
                    minimumWeight: Decimal(string: "0.5")!,
                    targetWeight: Decimal(string: "0.6")!,
                    maximumWeight: Decimal(string: "0.7")!
                ),
            ]
        )
        let result = RebalancingEngine().analyze(try RebalancingInput(
            portfolio: Portfolio(assets: [cash, stock], valuations: valuations),
            policy: policy,
            reportingCurrency: .cny,
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: createdAt),
            asOf: createdAt
        ))
        guard case let .available(metrics) = result.outcome else {
            Issue.record("Expected available rebalancing metrics")
            throw ActionPlanTestError.missingMetric
        }
        return try #require(metrics.categories.first { $0.category == .cash })
    }
}

private enum ActionPlanTestError: Error {
    case missingMetric
}
