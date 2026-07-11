import Foundation

public enum ActionPlanError: Error, Equatable, Sendable {
    case invalidCategorySnapshot
    case invalidDateOrder
    case invalidStatusUpdatedAt
    case statusTimeMovedBackward
}

public enum ActionPlanTaskStatus: String, CaseIterable, Codable, Hashable, Sendable {
    case pending
    case inProgress
    case completed
    case skipped
}

public enum ActionPlanPriority: String, CaseIterable, Codable, Hashable, Sendable {
    case low
    case medium
    case high
    case critical
}

public enum ActionPlanDirection: String, CaseIterable, Codable, Hashable, Sendable {
    case increase
    case decrease
}

public struct ActionPlanCategorySnapshot: Codable, Equatable, Sendable {
    public let category: AssetCategory
    public let currentValue: Money
    public let currentWeight: Decimal
    public let minimumWeight: Decimal
    public let targetWeight: Decimal
    public let maximumWeight: Decimal
    public let minimumValue: Money
    public let targetValue: Money
    public let maximumValue: Money
    public let status: AllocationRangeStatus
    public let adjustmentToNearestBoundary: Money
    public let adjustmentToTarget: Money

    public init(metric: CategoryRebalancingMetric) throws {
        try self.init(
            category: metric.category,
            currentValue: metric.currentValue,
            currentWeight: metric.currentWeight,
            minimumWeight: metric.minimumWeight,
            targetWeight: metric.targetWeight,
            maximumWeight: metric.maximumWeight,
            minimumValue: metric.minimumValue,
            targetValue: metric.targetValue,
            maximumValue: metric.maximumValue,
            status: metric.status,
            adjustmentToNearestBoundary: metric.adjustmentToNearestBoundary,
            adjustmentToTarget: metric.adjustmentToTarget
        )
    }

    private init(
        category: AssetCategory,
        currentValue: Money,
        currentWeight: Decimal,
        minimumWeight: Decimal,
        targetWeight: Decimal,
        maximumWeight: Decimal,
        minimumValue: Money,
        targetValue: Money,
        maximumValue: Money,
        status: AllocationRangeStatus,
        adjustmentToNearestBoundary: Money,
        adjustmentToTarget: Money
    ) throws {
        let currency = currentValue.currency
        guard Self.isValidWeight(currentWeight),
              Self.isValidWeight(minimumWeight),
              Self.isValidWeight(targetWeight),
              Self.isValidWeight(maximumWeight),
              minimumWeight <= targetWeight,
              targetWeight <= maximumWeight,
              currentValue.amount >= .zero,
              minimumValue.amount >= .zero,
              targetValue.amount >= .zero,
              maximumValue.amount >= .zero,
              minimumValue.amount <= targetValue.amount,
              targetValue.amount <= maximumValue.amount,
              minimumValue.currency == currency,
              targetValue.currency == currency,
              maximumValue.currency == currency,
              adjustmentToNearestBoundary.currency == currency,
              adjustmentToTarget.currency == currency else {
            throw ActionPlanError.invalidCategorySnapshot
        }

        let expectedStatus: AllocationRangeStatus
        if currentWeight < minimumWeight {
            expectedStatus = .belowMinimum
        } else if currentWeight > maximumWeight {
            expectedStatus = .aboveMaximum
        } else {
            expectedStatus = .withinRange
        }

        guard status == expectedStatus,
              adjustmentToTarget == (try? targetValue.subtracting(currentValue)) else {
            throw ActionPlanError.invalidCategorySnapshot
        }

        let expectedBoundary: Money
        switch status {
        case .belowMinimum:
            guard let value = try? minimumValue.subtracting(currentValue) else {
                throw ActionPlanError.invalidCategorySnapshot
            }
            expectedBoundary = value
        case .withinRange:
            expectedBoundary = .zero(currency: currency)
        case .aboveMaximum:
            guard let value = try? maximumValue.subtracting(currentValue) else {
                throw ActionPlanError.invalidCategorySnapshot
            }
            expectedBoundary = value
        }
        guard adjustmentToNearestBoundary == expectedBoundary else {
            throw ActionPlanError.invalidCategorySnapshot
        }

        self.category = category
        self.currentValue = currentValue
        self.currentWeight = currentWeight
        self.minimumWeight = minimumWeight
        self.targetWeight = targetWeight
        self.maximumWeight = maximumWeight
        self.minimumValue = minimumValue
        self.targetValue = targetValue
        self.maximumValue = maximumValue
        self.status = status
        self.adjustmentToNearestBoundary = adjustmentToNearestBoundary
        self.adjustmentToTarget = adjustmentToTarget
    }

    private enum CodingKeys: String, CodingKey {
        case category
        case currentValue
        case currentWeight
        case minimumWeight
        case targetWeight
        case maximumWeight
        case minimumValue
        case targetValue
        case maximumValue
        case status
        case adjustmentToNearestBoundary
        case adjustmentToTarget
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            category: container.decode(AssetCategory.self, forKey: .category),
            currentValue: container.decode(Money.self, forKey: .currentValue),
            currentWeight: container.decode(Decimal.self, forKey: .currentWeight),
            minimumWeight: container.decode(Decimal.self, forKey: .minimumWeight),
            targetWeight: container.decode(Decimal.self, forKey: .targetWeight),
            maximumWeight: container.decode(Decimal.self, forKey: .maximumWeight),
            minimumValue: container.decode(Money.self, forKey: .minimumValue),
            targetValue: container.decode(Money.self, forKey: .targetValue),
            maximumValue: container.decode(Money.self, forKey: .maximumValue),
            status: container.decode(AllocationRangeStatus.self, forKey: .status),
            adjustmentToNearestBoundary: container.decode(
                Money.self,
                forKey: .adjustmentToNearestBoundary
            ),
            adjustmentToTarget: container.decode(Money.self, forKey: .adjustmentToTarget)
        )
    }

    private static func isValidWeight(_ value: Decimal) -> Bool {
        !value.isNaN && value >= .zero && value <= 1
    }
}

public struct ActionPlanTask: Codable, Equatable, Sendable {
    public let id: UUID
    public let categorySnapshot: ActionPlanCategorySnapshot
    public let priority: ActionPlanPriority
    public let status: ActionPlanTaskStatus
    public let statusUpdatedAt: Date
    public let targetDate: FinancialDate
    public let reviewDate: FinancialDate

    public var direction: ActionPlanDirection {
        switch categorySnapshot.status {
        case .belowMinimum:
            return .increase
        case .aboveMaximum:
            return .decrease
        case .withinRange:
            preconditionFailure("Validated action plan tasks cannot use an in-range category")
        }
    }

    public init(
        id: UUID,
        categorySnapshot: ActionPlanCategorySnapshot,
        priority: ActionPlanPriority,
        status: ActionPlanTaskStatus,
        statusUpdatedAt: Date,
        targetDate: FinancialDate,
        reviewDate: FinancialDate
    ) throws {
        guard categorySnapshot.status != .withinRange else {
            throw ActionPlanError.invalidCategorySnapshot
        }
        guard BusinessDateValidator.isSupportedUTCInstant(statusUpdatedAt) else {
            throw ActionPlanError.invalidStatusUpdatedAt
        }
        guard Self.dateKey(reviewDate) <= Self.dateKey(targetDate) else {
            throw ActionPlanError.invalidDateOrder
        }

        self.id = id
        self.categorySnapshot = categorySnapshot
        self.priority = priority
        self.status = status
        self.statusUpdatedAt = statusUpdatedAt
        self.targetDate = targetDate
        self.reviewDate = reviewDate
    }

    public func updatingStatus(
        _ status: ActionPlanTaskStatus,
        at changedAt: Date
    ) throws -> ActionPlanTask {
        guard BusinessDateValidator.isSupportedUTCInstant(changedAt) else {
            throw ActionPlanError.invalidStatusUpdatedAt
        }
        guard changedAt >= statusUpdatedAt else {
            throw ActionPlanError.statusTimeMovedBackward
        }
        return try ActionPlanTask(
            id: id,
            categorySnapshot: categorySnapshot,
            priority: priority,
            status: status,
            statusUpdatedAt: changedAt,
            targetDate: targetDate,
            reviewDate: reviewDate
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case categorySnapshot
        case priority
        case status
        case statusUpdatedAt
        case targetDate
        case reviewDate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            categorySnapshot: container.decode(
                ActionPlanCategorySnapshot.self,
                forKey: .categorySnapshot
            ),
            priority: container.decode(ActionPlanPriority.self, forKey: .priority),
            status: container.decode(ActionPlanTaskStatus.self, forKey: .status),
            statusUpdatedAt: container.decode(Date.self, forKey: .statusUpdatedAt),
            targetDate: container.decode(FinancialDate.self, forKey: .targetDate),
            reviewDate: container.decode(FinancialDate.self, forKey: .reviewDate)
        )
    }

    private static func dateKey(_ date: FinancialDate) -> Int {
        (date.year * 10_000) + (date.month * 100) + date.day
    }
}
