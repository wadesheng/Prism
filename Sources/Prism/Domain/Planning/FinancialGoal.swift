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
    case invalidReferenceDate
    case targetDateNotRepresentable
    case dayCalculationFailed
    case invalidAcceptableDelayDays(Int)
    case calculationFailed(MoneyError)
}

public struct FinancialGoal: Codable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let kind: GoalKind
    public let targetAmount: Money
    public let preparedAmount: Money
    public let targetDate: FinancialDate
    public let priority: GoalPriority
    public let acceptableDelayDays: Int
    public let isArchived: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        kind: GoalKind,
        targetAmount: Money,
        preparedAmount: Money,
        targetDate: FinancialDate,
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

    public func progressRatio() throws -> Decimal {
        var prepared = preparedAmount.amount
        var target = targetAmount.amount
        var result = Decimal()
        let error = NSDecimalDivide(&result, &prepared, &target, .bankers)

        switch error {
        case .noError:
            guard !result.isNaN else {
                throw FinancialGoalError.calculationFailed(.invalidAmount)
            }
            return result
        case .lossOfPrecision:
            throw FinancialGoalError.calculationFailed(.lossOfPrecision)
        case .underflow:
            throw FinancialGoalError.calculationFailed(.underflow)
        case .overflow:
            throw FinancialGoalError.calculationFailed(.overflow)
        case .divideByZero:
            throw FinancialGoalError.calculationFailed(.divideByZero)
        @unknown default:
            throw FinancialGoalError.calculationFailed(.invalidAmount)
        }
    }

    public func daysRemaining(relativeTo referenceDate: Date, timeZone: TimeZone) throws -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let referenceComponents = BusinessDateValidator.supportedComponents(
            for: referenceDate,
            calendar: calendar
        ),
        let referenceDay = BusinessDateValidator.startOfDay(
            year: referenceComponents.year,
            month: referenceComponents.month,
            day: referenceComponents.day,
            calendar: calendar
        ) else {
            throw FinancialGoalError.invalidReferenceDate
        }
        guard let targetDay = BusinessDateValidator.startOfDay(
            year: targetDate.year,
            month: targetDate.month,
            day: targetDate.day,
            calendar: calendar
        ) else {
            throw FinancialGoalError.targetDateNotRepresentable
        }
        guard let days = calendar.dateComponents([.day], from: referenceDay, to: targetDay).day else {
            throw FinancialGoalError.dayCalculationFailed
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
            targetDate: container.decode(FinancialDate.self, forKey: .targetDate),
            priority: container.decode(GoalPriority.self, forKey: .priority),
            acceptableDelayDays: container.decode(Int.self, forKey: .acceptableDelayDays),
            isArchived: container.decode(Bool.self, forKey: .isArchived)
        )
    }
}
