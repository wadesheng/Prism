import Foundation
import Testing
@testable import Prism

private func planningMoney(_ amount: String, currency: Currency = .cny) throws -> Money {
    let decimal = try #require(Decimal(string: amount))
    return try Money(decimal, currency: currency)
}

private func cashFlowProfile(
    currency: Currency = .cny,
    stableMonthlyIncome: Money? = nil,
    variableMonthlyIncome: Money? = nil,
    fixedMonthlyExpenses: Money? = nil,
    variableMonthlyExpenses: Money? = nil,
    monthlyDebtPayments: Money? = nil,
    asOf: Date = Date(timeIntervalSinceReferenceDate: 1_000)
) throws -> CashFlowProfile {
    try CashFlowProfile(
        currency: currency,
        stableMonthlyIncome: stableMonthlyIncome ?? Money(10_000, currency: currency),
        variableMonthlyIncome: variableMonthlyIncome ?? Money(2_000, currency: currency),
        fixedMonthlyExpenses: fixedMonthlyExpenses ?? Money(3_000, currency: currency),
        variableMonthlyExpenses: variableMonthlyExpenses ?? Money(1_000, currency: currency),
        monthlyDebtPayments: monthlyDebtPayments ?? Money(2_500, currency: currency),
        asOf: asOf
    )
}

private func financialGoal(
    name: String = "Emergency fund",
    targetAmount: Money? = nil,
    preparedAmount: Money? = nil,
    targetDate: Date = Date(timeIntervalSinceReferenceDate: 864_000),
    acceptableDelayDays: Int = 30
) throws -> FinancialGoal {
    let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000101"))
    return try FinancialGoal(
        id: id,
        name: name,
        kind: .emergencyFund,
        targetAmount: targetAmount ?? Money(100_000, currency: .cny),
        preparedAmount: preparedAmount ?? Money(25_000, currency: .cny),
        targetDate: targetDate,
        priority: .high,
        acceptableDelayDays: acceptableDelayDays,
        isArchived: false
    )
}

@Suite("PlanningModelTests")
struct PlanningModelTests {
    @Test("Cash flow totals use Money arithmetic")
    func cashFlowComputesTotals() throws {
        let profile = try cashFlowProfile()

        #expect(try profile.totalIncome == Money(12_000, currency: .cny))
        #expect(try profile.totalExpenses == Money(6_500, currency: .cny))
        #expect(try profile.necessaryExpenses == Money(5_500, currency: .cny))
        #expect(try profile.netCashFlow == Money(5_500, currency: .cny))
    }

    @Test("Cash flow computed properties propagate Money arithmetic failures")
    func cashFlowPropagatesMoneyErrors() throws {
        let maximum = try Money(.greatestFiniteMagnitude, currency: .cny)
        let profile = try cashFlowProfile(
            stableMonthlyIncome: maximum,
            variableMonthlyIncome: maximum
        )

        #expect(throws: MoneyError.overflow) {
            try profile.totalIncome
        }
    }

    @Test("Cash flow rejects every negative input")
    func cashFlowRejectsNegativeInputs() throws {
        #expect(throws: CashFlowProfileError.negativeStableMonthlyIncome) {
            try cashFlowProfile(stableMonthlyIncome: Money(-1, currency: .cny))
        }
        #expect(throws: CashFlowProfileError.negativeVariableMonthlyIncome) {
            try cashFlowProfile(variableMonthlyIncome: Money(-1, currency: .cny))
        }
        #expect(throws: CashFlowProfileError.negativeFixedMonthlyExpenses) {
            try cashFlowProfile(fixedMonthlyExpenses: Money(-1, currency: .cny))
        }
        #expect(throws: CashFlowProfileError.negativeVariableMonthlyExpenses) {
            try cashFlowProfile(variableMonthlyExpenses: Money(-1, currency: .cny))
        }
        #expect(throws: CashFlowProfileError.negativeMonthlyDebtPayments) {
            try cashFlowProfile(monthlyDebtPayments: Money(-1, currency: .cny))
        }
    }

    @Test("Cash flow rejects every mismatched currency")
    func cashFlowRejectsMismatchedCurrencies() throws {
        #expect(throws: CashFlowProfileError.stableMonthlyIncomeCurrencyMismatch(expected: .cny, actual: .usd)) {
            try cashFlowProfile(stableMonthlyIncome: Money(1, currency: .usd))
        }
        #expect(throws: CashFlowProfileError.variableMonthlyIncomeCurrencyMismatch(expected: .cny, actual: .usd)) {
            try cashFlowProfile(variableMonthlyIncome: Money(1, currency: .usd))
        }
        #expect(throws: CashFlowProfileError.fixedMonthlyExpensesCurrencyMismatch(expected: .cny, actual: .usd)) {
            try cashFlowProfile(fixedMonthlyExpenses: Money(1, currency: .usd))
        }
        #expect(throws: CashFlowProfileError.variableMonthlyExpensesCurrencyMismatch(expected: .cny, actual: .usd)) {
            try cashFlowProfile(variableMonthlyExpenses: Money(1, currency: .usd))
        }
        #expect(throws: CashFlowProfileError.monthlyDebtPaymentsCurrencyMismatch(expected: .cny, actual: .usd)) {
            try cashFlowProfile(monthlyDebtPayments: Money(1, currency: .usd))
        }
    }

    @Test("Cash flow rejects non-finite as-of dates")
    func cashFlowRejectsNonFiniteDates() {
        #expect(throws: CashFlowProfileError.invalidAsOf) {
            try cashFlowProfile(asOf: Date(timeIntervalSinceReferenceDate: .nan))
        }
        #expect(throws: CashFlowProfileError.invalidAsOf) {
            try cashFlowProfile(asOf: Date(timeIntervalSinceReferenceDate: .infinity))
        }
    }

    @Test("Cash flow Codable reuses validation")
    func cashFlowDecodingRejectsInvalidRawData() {
        let negative = Data(#"{"currency":"CNY","stableMonthlyIncome":{"amount":-1,"currency":"CNY"},"variableMonthlyIncome":{"amount":0,"currency":"CNY"},"fixedMonthlyExpenses":{"amount":0,"currency":"CNY"},"variableMonthlyExpenses":{"amount":0,"currency":"CNY"},"monthlyDebtPayments":{"amount":0,"currency":"CNY"},"asOf":0}"#.utf8)
        let mismatch = Data(#"{"currency":"CNY","stableMonthlyIncome":{"amount":1,"currency":"USD"},"variableMonthlyIncome":{"amount":0,"currency":"CNY"},"fixedMonthlyExpenses":{"amount":0,"currency":"CNY"},"variableMonthlyExpenses":{"amount":0,"currency":"CNY"},"monthlyDebtPayments":{"amount":0,"currency":"CNY"},"asOf":0}"#.utf8)

        #expect(throws: CashFlowProfileError.negativeStableMonthlyIncome) {
            try JSONDecoder().decode(CashFlowProfile.self, from: negative)
        }
        #expect(throws: CashFlowProfileError.stableMonthlyIncomeCurrencyMismatch(expected: .cny, actual: .usd)) {
            try JSONDecoder().decode(CashFlowProfile.self, from: mismatch)
        }
    }

    @Test("Cash flow survives a Codable round trip")
    func cashFlowCodableRoundTrip() throws {
        let original = try cashFlowProfile()

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(CashFlowProfile.self, from: data)

        #expect(decoded == original)
    }

    @Test("Financial goals normalize names and expose deterministic progress")
    func goalComputesProgress() throws {
        let referenceDate = Date(timeIntervalSinceReferenceDate: 0)
        let goal = try financialGoal(
            name: "  Emergency fund \n",
            targetDate: Date(timeIntervalSinceReferenceDate: 10 * 86_400)
        )

        #expect(goal.name == "Emergency fund")
        #expect(try goal.remainingAmount == Money(75_000, currency: .cny))
        #expect(goal.progressRatio == Decimal(string: "0.25"))
        #expect(try goal.daysRemaining(relativeTo: referenceDate) == 10)
    }

    @Test("Financial goals reject empty names")
    func goalRejectsEmptyName() {
        #expect(throws: FinancialGoalError.emptyName) {
            try financialGoal(name: " \n\t")
        }
    }

    @Test("Financial goals require a positive target")
    func goalRejectsNonPositiveTarget() throws {
        #expect(throws: FinancialGoalError.invalidTargetAmount) {
            try financialGoal(targetAmount: Money(0, currency: .cny))
        }
        #expect(throws: FinancialGoalError.invalidTargetAmount) {
            try financialGoal(targetAmount: Money(-1, currency: .cny))
        }
    }

    @Test("Financial goals reject a negative prepared amount")
    func goalRejectsNegativePreparedAmount() throws {
        #expect(throws: FinancialGoalError.invalidPreparedAmount) {
            try financialGoal(preparedAmount: Money(-1, currency: .cny))
        }
    }

    @Test("Financial goals reject a prepared amount in another currency")
    func goalRejectsMismatchedPreparedCurrency() throws {
        #expect(throws: FinancialGoalError.preparedAmountCurrencyMismatch(expected: .cny, actual: .usd)) {
            try financialGoal(preparedAmount: Money(1, currency: .usd))
        }
    }

    @Test("Financial goals bound acceptable delay")
    func goalRejectsDelayOutsideRange() {
        #expect(throws: FinancialGoalError.invalidAcceptableDelayDays(-1)) {
            try financialGoal(acceptableDelayDays: -1)
        }
        #expect(throws: FinancialGoalError.invalidAcceptableDelayDays(3_651)) {
            try financialGoal(acceptableDelayDays: 3_651)
        }
    }

    @Test("Financial goals reject non-finite dates")
    func goalRejectsNonFiniteDates() {
        #expect(throws: FinancialGoalError.invalidTargetDate) {
            try financialGoal(targetDate: Date(timeIntervalSinceReferenceDate: .nan))
        }
        #expect(throws: FinancialGoalError.invalidTargetDate) {
            try financialGoal(targetDate: Date(timeIntervalSinceReferenceDate: -.infinity))
        }
    }

    @Test("Overfunded goals floor remaining amount and preserve progress above one")
    func overfundedGoal() throws {
        let goal = try financialGoal(
            targetAmount: Money(100, currency: .hkd),
            preparedAmount: Money(150, currency: .hkd)
        )

        #expect(try goal.remainingAmount == Money.zero(currency: .hkd))
        #expect(goal.progressRatio == Decimal(string: "1.5"))
    }

    @Test("Past target dates produce negative days remaining")
    func overdueGoal() throws {
        let referenceDate = Date(timeIntervalSinceReferenceDate: 20 * 86_400)
        let goal = try financialGoal(targetDate: Date(timeIntervalSinceReferenceDate: 15 * 86_400))

        #expect(try goal.daysRemaining(relativeTo: referenceDate) == -5)
    }

    @Test("Days remaining is stable across a daylight-saving transition")
    func goalDaysRemainingIsDSTStable() throws {
        var pacificCalendar = Calendar(identifier: .gregorian)
        pacificCalendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let referenceDate = try #require(pacificCalendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12)))
        let targetDate = try #require(pacificCalendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 12)))
        let goal = try financialGoal(targetDate: targetDate)

        #expect(try goal.daysRemaining(relativeTo: referenceDate) == 2)
    }

    @Test("Days remaining rejects a non-finite explicit reference date")
    func goalRejectsInvalidReferenceDate() throws {
        let goal = try financialGoal()

        #expect(throws: FinancialGoalError.invalidReferenceDate) {
            try goal.daysRemaining(relativeTo: Date(timeIntervalSinceReferenceDate: .nan))
        }
    }

    @Test("Financial goal Codable reuses validation")
    func goalDecodingRejectsInvalidRawData() {
        let invalid = Data(#"{"id":"00000000-0000-0000-0000-000000000101","name":"Goal","kind":"housing","targetAmount":{"amount":0,"currency":"CNY"},"preparedAmount":{"amount":0,"currency":"CNY"},"targetDate":0,"priority":"high","acceptableDelayDays":0,"isArchived":false}"#.utf8)

        #expect(throws: FinancialGoalError.invalidTargetAmount) {
            try JSONDecoder().decode(FinancialGoal.self, from: invalid)
        }
    }

    @Test("Financial goals and their enums survive a Codable round trip")
    func goalCodableRoundTrip() throws {
        let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000102"))
        let original = try FinancialGoal(
            id: id,
            name: "Retire",
            kind: .retirement,
            targetAmount: Money(9_000_000, currency: .hkd),
            preparedAmount: Money(2_000_000, currency: .hkd),
            targetDate: Date(timeIntervalSinceReferenceDate: 1_000_000),
            priority: .critical,
            acceptableDelayDays: 3_650,
            isArchived: true
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(FinancialGoal.self, from: data)

        #expect(decoded == original)
        #expect(Set(GoalKind.allCases) == Set([.emergencyFund, .housing, .education, .retirement, .majorPurchase, .custom]))
        #expect(Set(GoalPriority.allCases) == Set([.low, .medium, .high, .critical]))
    }

    @Test("Financial health input accepts coherent same-currency values")
    func healthInputAcceptsValidValues() throws {
        let cashFlow = try cashFlowProfile(currency: .usd)
        let referenceDate = Date(timeIntervalSinceReferenceDate: 2_000)
        let input = try FinancialHealthInput(
            cashFlow: cashFlow,
            liquidAssets: Money(20_000, currency: .usd),
            totalAssets: Money(100_000, currency: .usd),
            totalLiabilities: Money(30_000, currency: .usd),
            referenceDate: referenceDate
        )
        let expectedLiquidAssets = try Money(20_000, currency: .usd)
        let expectedTotalAssets = try Money(100_000, currency: .usd)
        let expectedTotalLiabilities = try Money(30_000, currency: .usd)

        #expect(input.cashFlow == cashFlow)
        #expect(input.liquidAssets == expectedLiquidAssets)
        #expect(input.totalAssets == expectedTotalAssets)
        #expect(input.totalLiabilities == expectedTotalLiabilities)
        #expect(input.referenceDate == referenceDate)
    }

    @Test("Financial health input rejects every negative balance")
    func healthInputRejectsNegativeBalances() throws {
        let cashFlow = try cashFlowProfile()

        #expect(throws: FinancialHealthInputError.negativeLiquidAssets) {
            try FinancialHealthInput(cashFlow: cashFlow, liquidAssets: Money(-1, currency: .cny), totalAssets: Money(1, currency: .cny), totalLiabilities: Money(1, currency: .cny), referenceDate: Date(timeIntervalSinceReferenceDate: 0))
        }
        #expect(throws: FinancialHealthInputError.negativeTotalAssets) {
            try FinancialHealthInput(cashFlow: cashFlow, liquidAssets: Money(1, currency: .cny), totalAssets: Money(-1, currency: .cny), totalLiabilities: Money(1, currency: .cny), referenceDate: Date(timeIntervalSinceReferenceDate: 0))
        }
        #expect(throws: FinancialHealthInputError.negativeTotalLiabilities) {
            try FinancialHealthInput(cashFlow: cashFlow, liquidAssets: Money(1, currency: .cny), totalAssets: Money(1, currency: .cny), totalLiabilities: Money(-1, currency: .cny), referenceDate: Date(timeIntervalSinceReferenceDate: 0))
        }
    }

    @Test("Financial health input rejects every mismatched currency")
    func healthInputRejectsMismatchedCurrencies() throws {
        let cashFlow = try cashFlowProfile()

        #expect(throws: FinancialHealthInputError.liquidAssetsCurrencyMismatch(expected: .cny, actual: .usd)) {
            try FinancialHealthInput(cashFlow: cashFlow, liquidAssets: Money(1, currency: .usd), totalAssets: Money(1, currency: .cny), totalLiabilities: Money(1, currency: .cny), referenceDate: Date(timeIntervalSinceReferenceDate: 0))
        }
        #expect(throws: FinancialHealthInputError.totalAssetsCurrencyMismatch(expected: .cny, actual: .usd)) {
            try FinancialHealthInput(cashFlow: cashFlow, liquidAssets: Money(1, currency: .cny), totalAssets: Money(1, currency: .usd), totalLiabilities: Money(1, currency: .cny), referenceDate: Date(timeIntervalSinceReferenceDate: 0))
        }
        #expect(throws: FinancialHealthInputError.totalLiabilitiesCurrencyMismatch(expected: .cny, actual: .usd)) {
            try FinancialHealthInput(cashFlow: cashFlow, liquidAssets: Money(1, currency: .cny), totalAssets: Money(1, currency: .cny), totalLiabilities: Money(1, currency: .usd), referenceDate: Date(timeIntervalSinceReferenceDate: 0))
        }
    }

    @Test("Financial health input rejects non-finite reference dates")
    func healthInputRejectsNonFiniteReferenceDate() throws {
        let cashFlow = try cashFlowProfile()

        #expect(throws: FinancialHealthInputError.invalidReferenceDate) {
            try FinancialHealthInput(cashFlow: cashFlow, liquidAssets: Money(1, currency: .cny), totalAssets: Money(1, currency: .cny), totalLiabilities: Money(1, currency: .cny), referenceDate: Date(timeIntervalSinceReferenceDate: .nan))
        }
    }

    @Test("Financial health Codable reuses validation")
    func healthInputDecodingRejectsInvalidRawData() throws {
        let cashFlowData = try JSONEncoder().encode(cashFlowProfile())
        let rawCashFlowObject = try JSONSerialization.jsonObject(with: cashFlowData)
        let cashFlowObject = try #require(rawCashFlowObject as? [String: Any])
        let invalidObject: [String: Any] = [
            "cashFlow": cashFlowObject,
            "liquidAssets": ["amount": 1, "currency": "USD"],
            "totalAssets": ["amount": 1, "currency": "CNY"],
            "totalLiabilities": ["amount": 1, "currency": "CNY"],
            "referenceDate": 0
        ]
        let invalid = try JSONSerialization.data(withJSONObject: invalidObject)

        #expect(throws: FinancialHealthInputError.liquidAssetsCurrencyMismatch(expected: .cny, actual: .usd)) {
            try JSONDecoder().decode(FinancialHealthInput.self, from: invalid)
        }
    }

    @Test("Financial health input survives a Codable round trip")
    func healthInputCodableRoundTrip() throws {
        let original = try FinancialHealthInput(
            cashFlow: cashFlowProfile(currency: .hkd),
            liquidAssets: Money(50, currency: .hkd),
            totalAssets: Money(100, currency: .hkd),
            totalLiabilities: Money(25, currency: .hkd),
            referenceDate: Date(timeIntervalSinceReferenceDate: 2_000)
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(FinancialHealthInput.self, from: data)

        #expect(decoded == original)
    }
}
