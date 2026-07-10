import Foundation
import Testing
@testable import Prism

private func healthDecimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value))
}

private func healthMoney(_ value: String, currency: Currency = .cny) throws -> Money {
    try Money(healthDecimal(value), currency: currency)
}

private func healthCashFlow(
    currency: Currency = .cny,
    stableIncome: String = "8000",
    variableIncome: String = "2000",
    necessaryFixedExpenses: String = "2500",
    discretionaryFixedExpenses: String = "1000",
    necessaryVariableExpenses: String = "500",
    discretionaryVariableExpenses: String = "500",
    debtPayments: String = "1000",
    asOf: Date = Date(timeIntervalSinceReferenceDate: 1_000)
) throws -> CashFlowProfile {
    try CashFlowProfile(
        currency: currency,
        stableMonthlyIncome: healthMoney(stableIncome, currency: currency),
        variableMonthlyIncome: healthMoney(variableIncome, currency: currency),
        necessaryFixedMonthlyExpenses: healthMoney(necessaryFixedExpenses, currency: currency),
        discretionaryFixedMonthlyExpenses: healthMoney(discretionaryFixedExpenses, currency: currency),
        necessaryVariableMonthlyExpenses: healthMoney(necessaryVariableExpenses, currency: currency),
        discretionaryVariableMonthlyExpenses: healthMoney(discretionaryVariableExpenses, currency: currency),
        monthlyDebtPayments: healthMoney(debtPayments, currency: currency),
        asOf: asOf
    )
}

private func healthInput(
    cashFlow: CashFlowProfile? = nil,
    currency: Currency = .cny,
    liquidAssets: String = "12000",
    totalAssets: String = "200000",
    totalLiabilities: String = "50000",
    referenceDate: Date = Date(timeIntervalSinceReferenceDate: 2_000)
) throws -> FinancialHealthInput {
    try FinancialHealthInput(
        cashFlow: cashFlow ?? healthCashFlow(currency: currency),
        liquidAssets: healthMoney(liquidAssets, currency: currency),
        totalAssets: healthMoney(totalAssets, currency: currency),
        totalLiabilities: healthMoney(totalLiabilities, currency: currency),
        referenceDate: referenceDate
    )
}

private func requireMetric(
    _ id: FinancialHealthMetricID,
    in report: FinancialHealthReport
) throws -> FinancialMetricResult {
    try #require(report.metrics.first { $0.id == id })
}

@Suite("FinancialHealthEngineTests")
struct FinancialHealthEngineTests {
    @Test("Financial health formulas return exact Decimal values and retain their inputs")
    func exactMetricsRetainFormulaAndInputReferences() throws {
        let input = try healthInput()

        let report = try FinancialHealthEngine().analyze(input)

        #expect(report.referenceDate == input.referenceDate)
        #expect(report.currency == input.cashFlow.currency)
        #expect(report.formulaVersion == FinancialHealthEngine.formulaVersion)
        #expect(FinancialHealthEngine.formulaVersion == "financial-health-v1")
        #expect(report.metrics.map(\.id) == [
            .emergencyFundMonths,
            .debtRatio,
            .debtServicePressure,
            .savingsRate
        ])
        #expect(report.metrics.map(\.unit) == [.months, .ratio, .ratio, .ratio])
        #expect(report.metrics.allSatisfy {
            $0.formulaID == FinancialHealthEngine.formulaVersion
                && $0.formulaVersion == FinancialHealthEngine.formulaVersion
                && $0.currency == input.cashFlow.currency
        })

        let emergencyFund = try requireMetric(.emergencyFundMonths, in: report)
        #expect(emergencyFund.value == .available(Decimal(3)))
        #expect(emergencyFund.numerator == (try healthMoney("12000")))
        #expect(emergencyFund.denominator == (try healthMoney("4000")))

        let debtRatio = try requireMetric(.debtRatio, in: report)
        #expect(debtRatio.value == .available(try healthDecimal("0.25")))
        #expect(debtRatio.numerator == (try healthMoney("50000")))
        #expect(debtRatio.denominator == (try healthMoney("200000")))

        let debtService = try requireMetric(.debtServicePressure, in: report)
        #expect(debtService.value == .available(try healthDecimal("0.1")))
        #expect(debtService.numerator == (try healthMoney("1000")))
        #expect(debtService.denominator == (try healthMoney("10000")))

        let savingsRate = try requireMetric(.savingsRate, in: report)
        #expect(savingsRate.value == .available(try healthDecimal("0.45")))
        #expect(savingsRate.numerator == (try healthMoney("4500")))
        #expect(savingsRate.denominator == (try healthMoney("10000")))
    }

    @Test("Every zero denominator has a specific unavailable reason")
    func zeroDenominatorsAreUnavailable() throws {
        let cashFlow = try healthCashFlow(
            stableIncome: "0",
            variableIncome: "0",
            necessaryFixedExpenses: "0",
            discretionaryFixedExpenses: "0",
            necessaryVariableExpenses: "0",
            discretionaryVariableExpenses: "0",
            debtPayments: "0"
        )
        let input = try healthInput(
            cashFlow: cashFlow,
            liquidAssets: "0",
            totalAssets: "0",
            totalLiabilities: "0"
        )

        let report = try FinancialHealthEngine().analyze(input)

        #expect(try requireMetric(.emergencyFundMonths, in: report).value == .unavailable(reason: .zeroNecessaryExpenses))
        #expect(try requireMetric(.debtRatio, in: report).value == .unavailable(reason: .zeroTotalAssets))
        #expect(try requireMetric(.debtServicePressure, in: report).value == .unavailable(reason: .zeroIncome))
        #expect(try requireMetric(.savingsRate, in: report).value == .unavailable(reason: .zeroIncome))
        #expect(report.metrics.allSatisfy { $0.denominator == Money.zero(currency: .cny) })
    }

    @Test("Savings rate preserves a negative net cash flow")
    func savingsRateCanBeNegative() throws {
        let cashFlow = try healthCashFlow(
            stableIncome: "100",
            variableIncome: "0",
            necessaryFixedExpenses: "100",
            discretionaryFixedExpenses: "50",
            necessaryVariableExpenses: "0",
            discretionaryVariableExpenses: "0",
            debtPayments: "0"
        )
        let input = try healthInput(cashFlow: cashFlow)

        let savingsRate = try requireMetric(
            .savingsRate,
            in: FinancialHealthEngine().analyze(input)
        )

        #expect(savingsRate.numerator == (try healthMoney("-50")))
        #expect(savingsRate.denominator == (try healthMoney("100")))
        #expect(savingsRate.value == .available(try healthDecimal("-0.5")))
    }

    @Test("A finite one-third result remains available despite Decimal precision loss")
    func finiteApproximationRemainsAvailable() throws {
        let input = try healthInput(
            liquidAssets: "0",
            totalAssets: "3",
            totalLiabilities: "1"
        )

        let value = try requireMetric(
            .debtRatio,
            in: FinancialHealthEngine().analyze(input)
        ).value
        let ratio = try #require(value.availableValue)

        #expect(!ratio.isNaN)
        #expect(ratio > .zero)
        #expect(ratio < Decimal(1))
    }

    @Test("Ratio overflow is explicit instead of leaking NaN")
    func overflowIsUnavailable() throws {
        let input = try FinancialHealthInput(
            cashFlow: healthCashFlow(),
            liquidAssets: healthMoney("0"),
            totalAssets: healthMoney("0.01"),
            totalLiabilities: Money(.greatestFiniteMagnitude, currency: .cny),
            referenceDate: Date(timeIntervalSinceReferenceDate: 2_000)
        )

        let debtRatio = try requireMetric(
            .debtRatio,
            in: FinancialHealthEngine().analyze(input)
        )

        #expect(debtRatio.value == .unavailable(reason: .calculation(.overflow)))
        #expect(debtRatio.numerator == (try Money(.greatestFiniteMagnitude, currency: .cny)))
        #expect(debtRatio.denominator == (try healthMoney("0.01")))
    }

    @Test("Repeated analysis is deterministic")
    func repeatedAnalysisIsDeterministic() throws {
        let engine = FinancialHealthEngine()
        let input = try healthInput(currency: .hkd)

        let first = try engine.analyze(input)
        let second = try engine.analyze(input)

        #expect(first == second)
    }

    @Test("Metric and report Codable round trips preserve exact domain values")
    func codableRoundTrip() throws {
        let report = try FinancialHealthEngine().analyze(healthInput(currency: .usd))

        let data = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(FinancialHealthReport.self, from: data)

        #expect(decoded == report)
        #expect(try JSONDecoder().decode(MetricValue.self, from: JSONEncoder().encode(MetricValue.unavailable(reason: .calculation(.underflow)))) == .unavailable(reason: .calculation(.underflow)))
    }

    @Test("MetricValue decoding explicitly rejects a raw NaN")
    func metricValueDecodingRejectsNaN() {
        let rawNaN = Data(#"{"kind":"available","value":"NaN"}"#.utf8)

        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(MetricValue.self, from: rawNaN)
        }
    }

    @Test("Metric construction rejects either input currency mismatch")
    func metricConstructionValidatesInputCurrency() throws {
        #expect(throws: FinancialMetricResultError.numeratorCurrencyMismatch(expected: .cny, actual: .usd)) {
            try FinancialMetricResult(
                id: .debtRatio,
                unit: .ratio,
                formulaID: FinancialHealthEngine.formulaVersion,
                value: .available(try healthDecimal("0.5")),
                numerator: healthMoney("1", currency: .usd),
                denominator: healthMoney("2"),
                inputCurrency: .cny
            )
        }
        #expect(throws: FinancialMetricResultError.denominatorCurrencyMismatch(expected: .cny, actual: .usd)) {
            try FinancialMetricResult(
                id: .debtRatio,
                unit: .ratio,
                formulaID: FinancialHealthEngine.formulaVersion,
                value: .available(try healthDecimal("0.5")),
                numerator: healthMoney("1"),
                denominator: healthMoney("2", currency: .usd),
                inputCurrency: .cny
            )
        }
    }

    @Test("FinancialMetricResult decoding cannot bypass currency validation")
    func metricDecodingReusesCurrencyValidation() throws {
        let report = try FinancialHealthEngine().analyze(healthInput())
        let metric = try requireMetric(.debtRatio, in: report)
        let encoded = try JSONEncoder().encode(metric)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var denominator = try #require(object["denominator"] as? [String: Any])
        denominator["currency"] = "USD"
        object["denominator"] = denominator
        let corrupted = try JSONSerialization.data(withJSONObject: object)

        #expect(throws: FinancialMetricResultError.denominatorCurrencyMismatch(expected: .cny, actual: .usd)) {
            try JSONDecoder().decode(FinancialMetricResult.self, from: corrupted)
        }
    }

    @Test("FinancialHealthReport decoding binds metrics to the report currency")
    func reportDecodingRejectsInternallyConsistentWrongMetricCurrency() throws {
        let report = try FinancialHealthEngine().analyze(healthInput())
        let encoded = try JSONEncoder().encode(report)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var metrics = try #require(object["metrics"] as? [[String: Any]])
        var first = try #require(metrics.first)
        first["currency"] = "USD"
        for moneyKey in ["numerator", "denominator"] {
            var money = try #require(first[moneyKey] as? [String: Any])
            money["currency"] = "USD"
            first[moneyKey] = money
        }
        metrics[0] = first
        object["metrics"] = metrics
        let corrupted = try JSONSerialization.data(withJSONObject: object)

        #expect(throws: FinancialHealthReportError.metricCurrencyMismatch(
            id: .emergencyFundMonths,
            expected: .cny,
            actual: .usd
        )) {
            try JSONDecoder().decode(FinancialHealthReport.self, from: corrupted)
        }
    }
}

private extension MetricValue {
    var availableValue: Decimal? {
        guard case let .available(value) = self else {
            return nil
        }
        return value
    }
}
