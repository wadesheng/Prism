import Foundation

public enum CashFlowProfileError: Error, Equatable, Sendable {
    case negativeStableMonthlyIncome
    case negativeVariableMonthlyIncome
    case negativeFixedMonthlyExpenses
    case negativeVariableMonthlyExpenses
    case negativeMonthlyDebtPayments
    case stableMonthlyIncomeCurrencyMismatch(expected: Currency, actual: Currency)
    case variableMonthlyIncomeCurrencyMismatch(expected: Currency, actual: Currency)
    case fixedMonthlyExpensesCurrencyMismatch(expected: Currency, actual: Currency)
    case variableMonthlyExpensesCurrencyMismatch(expected: Currency, actual: Currency)
    case monthlyDebtPaymentsCurrencyMismatch(expected: Currency, actual: Currency)
    case invalidAsOf
}

public struct CashFlowProfile: Codable, Hashable, Sendable {
    public let currency: Currency
    public let stableMonthlyIncome: Money
    public let variableMonthlyIncome: Money
    public let fixedMonthlyExpenses: Money
    public let variableMonthlyExpenses: Money
    public let monthlyDebtPayments: Money
    public let asOf: Date

    public init(
        currency: Currency,
        stableMonthlyIncome: Money,
        variableMonthlyIncome: Money,
        fixedMonthlyExpenses: Money,
        variableMonthlyExpenses: Money,
        monthlyDebtPayments: Money,
        asOf: Date
    ) throws {
        guard stableMonthlyIncome.amount >= .zero else {
            throw CashFlowProfileError.negativeStableMonthlyIncome
        }
        guard variableMonthlyIncome.amount >= .zero else {
            throw CashFlowProfileError.negativeVariableMonthlyIncome
        }
        guard fixedMonthlyExpenses.amount >= .zero else {
            throw CashFlowProfileError.negativeFixedMonthlyExpenses
        }
        guard variableMonthlyExpenses.amount >= .zero else {
            throw CashFlowProfileError.negativeVariableMonthlyExpenses
        }
        guard monthlyDebtPayments.amount >= .zero else {
            throw CashFlowProfileError.negativeMonthlyDebtPayments
        }
        guard stableMonthlyIncome.currency == currency else {
            throw CashFlowProfileError.stableMonthlyIncomeCurrencyMismatch(
                expected: currency,
                actual: stableMonthlyIncome.currency
            )
        }
        guard variableMonthlyIncome.currency == currency else {
            throw CashFlowProfileError.variableMonthlyIncomeCurrencyMismatch(
                expected: currency,
                actual: variableMonthlyIncome.currency
            )
        }
        guard fixedMonthlyExpenses.currency == currency else {
            throw CashFlowProfileError.fixedMonthlyExpensesCurrencyMismatch(
                expected: currency,
                actual: fixedMonthlyExpenses.currency
            )
        }
        guard variableMonthlyExpenses.currency == currency else {
            throw CashFlowProfileError.variableMonthlyExpensesCurrencyMismatch(
                expected: currency,
                actual: variableMonthlyExpenses.currency
            )
        }
        guard monthlyDebtPayments.currency == currency else {
            throw CashFlowProfileError.monthlyDebtPaymentsCurrencyMismatch(
                expected: currency,
                actual: monthlyDebtPayments.currency
            )
        }
        guard asOf.timeIntervalSinceReferenceDate.isFinite else {
            throw CashFlowProfileError.invalidAsOf
        }

        self.currency = currency
        self.stableMonthlyIncome = stableMonthlyIncome
        self.variableMonthlyIncome = variableMonthlyIncome
        self.fixedMonthlyExpenses = fixedMonthlyExpenses
        self.variableMonthlyExpenses = variableMonthlyExpenses
        self.monthlyDebtPayments = monthlyDebtPayments
        self.asOf = asOf
    }

    public var totalIncome: Money {
        get throws {
            try stableMonthlyIncome.adding(variableMonthlyIncome)
        }
    }

    public var totalExpenses: Money {
        get throws {
            let expenses = try fixedMonthlyExpenses.adding(variableMonthlyExpenses)
            return try expenses.adding(monthlyDebtPayments)
        }
    }

    public var necessaryExpenses: Money {
        get throws {
            try fixedMonthlyExpenses.adding(monthlyDebtPayments)
        }
    }

    public var netCashFlow: Money {
        get throws {
            let income = try totalIncome
            let expenses = try totalExpenses
            return try income.subtracting(expenses)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case currency
        case stableMonthlyIncome
        case variableMonthlyIncome
        case fixedMonthlyExpenses
        case variableMonthlyExpenses
        case monthlyDebtPayments
        case asOf
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            currency: container.decode(Currency.self, forKey: .currency),
            stableMonthlyIncome: container.decode(Money.self, forKey: .stableMonthlyIncome),
            variableMonthlyIncome: container.decode(Money.self, forKey: .variableMonthlyIncome),
            fixedMonthlyExpenses: container.decode(Money.self, forKey: .fixedMonthlyExpenses),
            variableMonthlyExpenses: container.decode(Money.self, forKey: .variableMonthlyExpenses),
            monthlyDebtPayments: container.decode(Money.self, forKey: .monthlyDebtPayments),
            asOf: container.decode(Date.self, forKey: .asOf)
        )
    }
}
