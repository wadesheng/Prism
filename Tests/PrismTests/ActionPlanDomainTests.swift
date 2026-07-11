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
