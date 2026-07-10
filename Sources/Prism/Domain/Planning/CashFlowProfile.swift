import Foundation

public enum CashFlowProfileError: Error, Equatable, Sendable {
    case negativeStableMonthlyIncome
    case negativeVariableMonthlyIncome
    case negativeNecessaryFixedMonthlyExpenses
    case negativeDiscretionaryFixedMonthlyExpenses
    case negativeNecessaryVariableMonthlyExpenses
    case negativeDiscretionaryVariableMonthlyExpenses
    case negativeMonthlyDebtPayments
    case stableMonthlyIncomeCurrencyMismatch(expected: Currency, actual: Currency)
    case variableMonthlyIncomeCurrencyMismatch(expected: Currency, actual: Currency)
    case necessaryFixedMonthlyExpensesCurrencyMismatch(expected: Currency, actual: Currency)
    case discretionaryFixedMonthlyExpensesCurrencyMismatch(expected: Currency, actual: Currency)
    case necessaryVariableMonthlyExpensesCurrencyMismatch(expected: Currency, actual: Currency)
    case discretionaryVariableMonthlyExpensesCurrencyMismatch(expected: Currency, actual: Currency)
    case monthlyDebtPaymentsCurrencyMismatch(expected: Currency, actual: Currency)
    case invalidAsOf
}

public struct CashFlowProfile: Codable, Hashable, Sendable {
    public let currency: Currency
    public let stableMonthlyIncome: Money
    public let variableMonthlyIncome: Money
    public let necessaryFixedMonthlyExpenses: Money
    public let discretionaryFixedMonthlyExpenses: Money
    public let necessaryVariableMonthlyExpenses: Money
    public let discretionaryVariableMonthlyExpenses: Money
    public let monthlyDebtPayments: Money
    public let asOf: Date

    public init(
        currency: Currency,
        stableMonthlyIncome: Money,
        variableMonthlyIncome: Money,
        necessaryFixedMonthlyExpenses: Money,
        discretionaryFixedMonthlyExpenses: Money,
        necessaryVariableMonthlyExpenses: Money,
        discretionaryVariableMonthlyExpenses: Money,
        monthlyDebtPayments: Money,
        asOf: Date
    ) throws {
        guard stableMonthlyIncome.amount >= .zero else {
            throw CashFlowProfileError.negativeStableMonthlyIncome
        }
        guard variableMonthlyIncome.amount >= .zero else {
            throw CashFlowProfileError.negativeVariableMonthlyIncome
        }
        guard necessaryFixedMonthlyExpenses.amount >= .zero else {
            throw CashFlowProfileError.negativeNecessaryFixedMonthlyExpenses
        }
        guard discretionaryFixedMonthlyExpenses.amount >= .zero else {
            throw CashFlowProfileError.negativeDiscretionaryFixedMonthlyExpenses
        }
        guard necessaryVariableMonthlyExpenses.amount >= .zero else {
            throw CashFlowProfileError.negativeNecessaryVariableMonthlyExpenses
        }
        guard discretionaryVariableMonthlyExpenses.amount >= .zero else {
            throw CashFlowProfileError.negativeDiscretionaryVariableMonthlyExpenses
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
        guard necessaryFixedMonthlyExpenses.currency == currency else {
            throw CashFlowProfileError.necessaryFixedMonthlyExpensesCurrencyMismatch(
                expected: currency,
                actual: necessaryFixedMonthlyExpenses.currency
            )
        }
        guard discretionaryFixedMonthlyExpenses.currency == currency else {
            throw CashFlowProfileError.discretionaryFixedMonthlyExpensesCurrencyMismatch(
                expected: currency,
                actual: discretionaryFixedMonthlyExpenses.currency
            )
        }
        guard necessaryVariableMonthlyExpenses.currency == currency else {
            throw CashFlowProfileError.necessaryVariableMonthlyExpensesCurrencyMismatch(
                expected: currency,
                actual: necessaryVariableMonthlyExpenses.currency
            )
        }
        guard discretionaryVariableMonthlyExpenses.currency == currency else {
            throw CashFlowProfileError.discretionaryVariableMonthlyExpensesCurrencyMismatch(
                expected: currency,
                actual: discretionaryVariableMonthlyExpenses.currency
            )
        }
        guard monthlyDebtPayments.currency == currency else {
            throw CashFlowProfileError.monthlyDebtPaymentsCurrencyMismatch(
                expected: currency,
                actual: monthlyDebtPayments.currency
            )
        }
        guard BusinessDateValidator.isSupportedUTCInstant(asOf) else {
            throw CashFlowProfileError.invalidAsOf
        }

        self.currency = currency
        self.stableMonthlyIncome = stableMonthlyIncome
        self.variableMonthlyIncome = variableMonthlyIncome
        self.necessaryFixedMonthlyExpenses = necessaryFixedMonthlyExpenses
        self.discretionaryFixedMonthlyExpenses = discretionaryFixedMonthlyExpenses
        self.necessaryVariableMonthlyExpenses = necessaryVariableMonthlyExpenses
        self.discretionaryVariableMonthlyExpenses = discretionaryVariableMonthlyExpenses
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
            let fixedExpenses = try necessaryFixedMonthlyExpenses.adding(discretionaryFixedMonthlyExpenses)
            let variableExpenses = try necessaryVariableMonthlyExpenses.adding(discretionaryVariableMonthlyExpenses)
            let expensesBeforeDebt = try fixedExpenses.adding(variableExpenses)
            return try expensesBeforeDebt.adding(monthlyDebtPayments)
        }
    }

    public var necessaryExpenses: Money {
        get throws {
            let necessaryExpenses = try necessaryFixedMonthlyExpenses.adding(necessaryVariableMonthlyExpenses)
            return try necessaryExpenses.adding(monthlyDebtPayments)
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
        case necessaryFixedMonthlyExpenses
        case discretionaryFixedMonthlyExpenses
        case necessaryVariableMonthlyExpenses
        case discretionaryVariableMonthlyExpenses
        case monthlyDebtPayments
        case asOf
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            currency: container.decode(Currency.self, forKey: .currency),
            stableMonthlyIncome: container.decode(Money.self, forKey: .stableMonthlyIncome),
            variableMonthlyIncome: container.decode(Money.self, forKey: .variableMonthlyIncome),
            necessaryFixedMonthlyExpenses: container.decode(Money.self, forKey: .necessaryFixedMonthlyExpenses),
            discretionaryFixedMonthlyExpenses: container.decode(Money.self, forKey: .discretionaryFixedMonthlyExpenses),
            necessaryVariableMonthlyExpenses: container.decode(Money.self, forKey: .necessaryVariableMonthlyExpenses),
            discretionaryVariableMonthlyExpenses: container.decode(Money.self, forKey: .discretionaryVariableMonthlyExpenses),
            monthlyDebtPayments: container.decode(Money.self, forKey: .monthlyDebtPayments),
            asOf: container.decode(Date.self, forKey: .asOf)
        )
    }
}
