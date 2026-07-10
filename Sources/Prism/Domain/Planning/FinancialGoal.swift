import Foundation

public enum GoalKind: String, CaseIterable, Codable, Hashable, Sendable {
    case emergencyFund
    case housing
    case education
    case retirement
    case majorPurchase
    case custom
}

public enum GoalPriority: String, CaseIterable, Codable, Hashable, Sendable {
    case low
    case medium
    case high
    case critical
}

public enum FinancialGoalError: Error, Equatable, Sendable {
    case emptyName
    case invalidTargetAmount
    case invalidPreparedAmount
    case preparedAmountCurrencyMismatch(expected: Currency, actual: Currency)
    case invalidTargetDate
    case invalidReferenceDate
    case invalidAcceptableDelayDays(Int)
}

public struct FinancialGoal: Codable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let kind: GoalKind
    public let targetAmount: Money
    public let preparedAmount: Money
    public let targetDate: Date
    public let priority: GoalPriority
    public let acceptableDelayDays: Int
    public let isArchived: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        kind: GoalKind,
        targetAmount: Money,
        preparedAmount: Money,
        targetDate: Date,
        priority: GoalPriority,
        acceptableDelayDays: Int,
        isArchived: Bool = false
    ) throws {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else {
            throw FinancialGoalError.emptyName
        }
        guard targetAmount.amount > .zero else {
            throw FinancialGoalError.invalidTargetAmount
        }
        guard preparedAmount.amount >= .zero else {
            throw FinancialGoalError.invalidPreparedAmount
        }
        guard preparedAmount.currency == targetAmount.currency else {
            throw FinancialGoalError.preparedAmountCurrencyMismatch(
                expected: targetAmount.currency,
                actual: preparedAmount.currency
            )
        }
        guard targetDate.timeIntervalSinceReferenceDate.isFinite else {
            throw FinancialGoalError.invalidTargetDate
        }
        guard (0...3_650).contains(acceptableDelayDays) else {
            throw FinancialGoalError.invalidAcceptableDelayDays(acceptableDelayDays)
        }

        self.id = id
        self.name = normalizedName
        self.kind = kind
        self.targetAmount = targetAmount
        self.preparedAmount = preparedAmount
        self.targetDate = targetDate
        self.priority = priority
        self.acceptableDelayDays = acceptableDelayDays
        self.isArchived = isArchived
    }

    public var remainingAmount: Money {
        get throws {
            guard preparedAmount.amount < targetAmount.amount else {
                return Money.zero(currency: targetAmount.currency)
            }
            return try targetAmount.subtracting(preparedAmount)
        }
    }

    public var progressRatio: Decimal {
        preparedAmount.amount / targetAmount.amount
    }

    public func daysRemaining(relativeTo referenceDate: Date) throws -> Int {
        guard referenceDate.timeIntervalSinceReferenceDate.isFinite else {
            throw FinancialGoalError.invalidReferenceDate
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let referenceDay = calendar.startOfDay(for: referenceDate)
        let targetDay = calendar.startOfDay(for: targetDate)
        guard let days = calendar.dateComponents([.day], from: referenceDay, to: targetDay).day else {
            throw FinancialGoalError.invalidReferenceDate
        }
        return days
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case kind
        case targetAmount
        case preparedAmount
        case targetDate
        case priority
        case acceptableDelayDays
        case isArchived
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            name: container.decode(String.self, forKey: .name),
            kind: container.decode(GoalKind.self, forKey: .kind),
            targetAmount: container.decode(Money.self, forKey: .targetAmount),
            preparedAmount: container.decode(Money.self, forKey: .preparedAmount),
            targetDate: container.decode(Date.self, forKey: .targetDate),
            priority: container.decode(GoalPriority.self, forKey: .priority),
            acceptableDelayDays: container.decode(Int.self, forKey: .acceptableDelayDays),
            isArchived: container.decode(Bool.self, forKey: .isArchived)
        )
    }
}
