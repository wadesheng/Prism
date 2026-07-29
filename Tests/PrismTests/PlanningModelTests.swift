import Foundation
import Testing
@testable import Prism

private func planningMoney(_ amount: String, currency: Currency = .cny) throws -> Money {
    let decimal = try #require(Decimal(string: amount))
    return try Money(decimal, currency: currency)
}

private func gregorianCalendar(timeZone: TimeZone = .gmt) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
}

private func businessInstant(
    year: Int,
    month: Int,
    day: Int,
    hour: Int = 0,
    minute: Int = 0,
    timeZone: TimeZone = .gmt
) throws -> Date {
    let calendar = gregorianCalendar(timeZone: timeZone)
    return try #require(calendar.date(from: DateComponents(
        year: year,
        month: month,
        day: day,
        hour: hour,
        minute: minute
    )))
}

private func cashFlowProfile(
    currency: Currency = .cny,
    stableMonthlyIncome: Money? = nil,
    variableMonthlyIncome: Money? = nil,
    necessaryFixedMonthlyExpenses: Money? = nil,
    discretionaryFixedMonthlyExpenses: Money? = nil,
    necessaryVariableMonthlyExpenses: Money? = nil,
    discretionaryVariableMonthlyExpenses: Money? = nil,
    monthlyDebtPayments: Money? = nil,
    asOf: Date = Date(timeIntervalSinceReferenceDate: 1_000)
) throws -> CashFlowProfile {
    try CashFlowProfile(
        currency: currency,
        stableMonthlyIncome: stableMonthlyIncome ?? Money(10_000, currency: currency),
        variableMonthlyIncome: variableMonthlyIncome ?? Money(2_000, currency: currency),
        necessaryFixedMonthlyExpenses: necessaryFixedMonthlyExpenses ?? Money(2_000, currency: currency),
        discretionaryFixedMonthlyExpenses: discretionaryFixedMonthlyExpenses ?? Money(1_000, currency: currency),
        necessaryVariableMonthlyExpenses: necessaryVariableMonthlyExpenses ?? Money(500, currency: currency),
        discretionaryVariableMonthlyExpenses: discretionaryVariableMonthlyExpenses ?? Money(500, currency: currency),
        monthlyDebtPayments: monthlyDebtPayments ?? Money(2_500, currency: currency),
        asOf: asOf
    )
}

private func financialGoal(
    name: String = "Emergency fund",
    targetAmount: Money? = nil,
    preparedAmount: Money? = nil,
    targetDate: FinancialDate? = nil,
    acceptableDelayDays: Int = 30
) throws -> FinancialGoal {
    let id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000101"))
    let resolvedTargetDate: FinancialDate
    if let targetDate {
        resolvedTargetDate = targetDate
    } else {
        resolvedTargetDate = try FinancialDate(year: 2001, month: 1, day: 11)
    }
    return try FinancialGoal(
        id: id,
        name: name,
        kind: .emergencyFund,
        targetAmount: targetAmount ?? Money(100_000, currency: .cny),
        preparedAmount: preparedAmount ?? Money(25_000, currency: .cny),
        targetDate: resolvedTargetDate,
        priority: .high,
        acceptableDelayDays: acceptableDelayDays,
        isArchived: false
    )
}

@Suite("PlanningModelTests")
struct PlanningModelTests {
    @Test("Business dates preserve the user's local calendar day")
    func businessDateUsesExplicitTimeZone()
        throws
    {
        let shanghai = try #require(
            TimeZone(
                identifier: "Asia/Shanghai"
            )
        )
        let localInstant = try businessInstant(
            year: 2026,
            month: 6,
            day: 30,
            hour: 1,
            timeZone: shanghai
        )

        #expect(
            FinancialDate.businessDate(
                from: localInstant,
                timeZone: shanghai
            ) == (try FinancialDate(
                year: 2026,
                month: 6,
                day: 30
            ))
        )
        #expect(
            FinancialDate.businessDate(
                from: localInstant,
                timeZone: .gmt
            ) == (try FinancialDate(
                year: 2026,
                month: 6,
                day: 29
            ))
        )
    }

    @Test("Cash flow totals use Money arithmetic")
    func cashFlowComputesTotals() throws {
        let profile = try cashFlowProfile()

        #expect(try profile.totalIncome == Money(12_000, currency: .cny))
        #expect(try profile.totalExpenses == Money(6_500, currency: .cny))
        #expect(try profile.necessaryExpenses == Money(5_000, currency: .cny))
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
        #expect(throws: CashFlowProfileError.negativeNecessaryFixedMonthlyExpenses) {
            try cashFlowProfile(necessaryFixedMonthlyExpenses: Money(-1, currency: .cny))
        }
        #expect(throws: CashFlowProfileError.negativeDiscretionaryFixedMonthlyExpenses) {
            try cashFlowProfile(discretionaryFixedMonthlyExpenses: Money(-1, currency: .cny))
        }
        #expect(throws: CashFlowProfileError.negativeNecessaryVariableMonthlyExpenses) {
            try cashFlowProfile(necessaryVariableMonthlyExpenses: Money(-1, currency: .cny))
        }
        #expect(throws: CashFlowProfileError.negativeDiscretionaryVariableMonthlyExpenses) {
            try cashFlowProfile(discretionaryVariableMonthlyExpenses: Money(-1, currency: .cny))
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
        #expect(throws: CashFlowProfileError.necessaryFixedMonthlyExpensesCurrencyMismatch(expected: .cny, actual: .usd)) {
            try cashFlowProfile(necessaryFixedMonthlyExpenses: Money(1, currency: .usd))
        }
        #expect(throws: CashFlowProfileError.discretionaryFixedMonthlyExpensesCurrencyMismatch(expected: .cny, actual: .usd)) {
            try cashFlowProfile(discretionaryFixedMonthlyExpenses: Money(1, currency: .usd))
        }
        #expect(throws: CashFlowProfileError.necessaryVariableMonthlyExpensesCurrencyMismatch(expected: .cny, actual: .usd)) {
            try cashFlowProfile(necessaryVariableMonthlyExpenses: Money(1, currency: .usd))
        }
        #expect(throws: CashFlowProfileError.discretionaryVariableMonthlyExpensesCurrencyMismatch(expected: .cny, actual: .usd)) {
            try cashFlowProfile(discretionaryVariableMonthlyExpenses: Money(1, currency: .usd))
        }
        #expect(throws: CashFlowProfileError.monthlyDebtPaymentsCurrencyMismatch(expected: .cny, actual: .usd)) {
            try cashFlowProfile(monthlyDebtPayments: Money(1, currency: .usd))
        }
    }

    @Test("Cash flow rejects non-finite and out-of-range as-of dates")
    func cashFlowRejectsInvalidDates() throws {
        #expect(throws: CashFlowProfileError.invalidAsOf) {
            try cashFlowProfile(asOf: Date(timeIntervalSinceReferenceDate: .nan))
        }
        #expect(throws: CashFlowProfileError.invalidAsOf) {
            try cashFlowProfile(asOf: Date(timeIntervalSinceReferenceDate: .infinity))
        }
        #expect(throws: CashFlowProfileError.invalidAsOf) {
            try cashFlowProfile(asOf: businessInstant(year: 1899, month: 12, day: 31))
        }
        #expect(throws: CashFlowProfileError.invalidAsOf) {
            try cashFlowProfile(asOf: businessInstant(year: 2201, month: 1, day: 1))
        }
        #expect(throws: CashFlowProfileError.invalidAsOf) {
            try cashFlowProfile(asOf: Date(timeIntervalSinceReferenceDate: 1_000_000_000_000))
        }
    }

    @Test("Cash flow Codable reuses validation")
    func cashFlowDecodingRejectsInvalidRawData() {
        let negative = Data(#"{"currency":"CNY","stableMonthlyIncome":{"amount":-1,"currency":"CNY"},"variableMonthlyIncome":{"amount":0,"currency":"CNY"},"necessaryFixedMonthlyExpenses":{"amount":0,"currency":"CNY"},"discretionaryFixedMonthlyExpenses":{"amount":0,"currency":"CNY"},"necessaryVariableMonthlyExpenses":{"amount":0,"currency":"CNY"},"discretionaryVariableMonthlyExpenses":{"amount":0,"currency":"CNY"},"monthlyDebtPayments":{"amount":0,"currency":"CNY"},"asOf":0}"#.utf8)
        let mismatch = Data(#"{"currency":"CNY","stableMonthlyIncome":{"amount":1,"currency":"USD"},"variableMonthlyIncome":{"amount":0,"currency":"CNY"},"necessaryFixedMonthlyExpenses":{"amount":0,"currency":"CNY"},"discretionaryFixedMonthlyExpenses":{"amount":0,"currency":"CNY"},"necessaryVariableMonthlyExpenses":{"amount":0,"currency":"CNY"},"discretionaryVariableMonthlyExpenses":{"amount":0,"currency":"CNY"},"monthlyDebtPayments":{"amount":0,"currency":"CNY"},"asOf":0}"#.utf8)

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
            targetDate: FinancialDate(year: 2001, month: 1, day: 11)
        )

        #expect(goal.name == "Emergency fund")
        #expect(try goal.remainingAmount == Money(75_000, currency: .cny))
        #expect(try goal.progressRatio() == Decimal(string: "0.25"))
        #expect(try goal.daysRemaining(relativeTo: referenceDate, timeZone: .gmt) == 10)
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

    @Test("Financial dates accept real Gregorian days in the business range")
    func financialDateAcceptsValidLeapDay() throws {
        let date = try FinancialDate(year: 2024, month: 2, day: 29)

        #expect(date.year == 2024)
        #expect(date.month == 2)
        #expect(date.day == 29)
    }

    @Test("Financial dates reject years outside 1900 through 2200")
    func financialDateRejectsOutOfRangeYears() {
        #expect(throws: FinancialDateError.yearOutOfRange(1899)) {
            try FinancialDate(year: 1899, month: 12, day: 31)
        }
        #expect(throws: FinancialDateError.yearOutOfRange(2201)) {
            try FinancialDate(year: 2201, month: 1, day: 1)
        }
    }

    @Test("Financial dates reject normalized but nonexistent Gregorian days")
    func financialDateRejectsInvalidDay() {
        #expect(throws: FinancialDateError.invalidDate(year: 2026, month: 2, day: 30)) {
            try FinancialDate(year: 2026, month: 2, day: 30)
        }
    }

    @Test("Financial date Codable reuses validation")
    func financialDateDecodingRejectsInvalidRawData() {
        let invalid = Data(#"{"year":2026,"month":2,"day":30}"#.utf8)

        #expect(throws: FinancialDateError.invalidDate(year: 2026, month: 2, day: 30)) {
            try JSONDecoder().decode(FinancialDate.self, from: invalid)
        }
    }

    @Test("Overfunded goals floor remaining amount and preserve progress above one")
    func overfundedGoal() throws {
        let goal = try financialGoal(
            targetAmount: Money(100, currency: .hkd),
            preparedAmount: Money(150, currency: .hkd)
        )

        #expect(try goal.remainingAmount == Money.zero(currency: .hkd))
        #expect(try goal.progressRatio() == Decimal(string: "1.5"))
    }

    @Test("Financial goal progress reports Decimal overflow instead of returning NaN")
    func goalProgressReportsOverflow() throws {
        let goal = try financialGoal(
            targetAmount: planningMoney("0.01"),
            preparedAmount: Money(.greatestFiniteMagnitude, currency: .cny)
        )

        #expect(throws: FinancialGoalError.calculationFailed(.overflow)) {
            try goal.progressRatio()
        }
    }

    @Test("Financial goal progress accepts a finite Decimal approximation")
    func goalProgressAcceptsFiniteApproximation() throws {
        let goal = try financialGoal(
            targetAmount: Money(3, currency: .cny),
            preparedAmount: Money(1, currency: .cny)
        )
        let ratio = try goal.progressRatio()

        #expect(!ratio.isNaN)
        #expect(ratio > .zero)
        #expect(ratio < Decimal(1))
    }

    @Test("Past target dates produce negative days remaining")
    func overdueGoal() throws {
        let referenceDate = Date(timeIntervalSinceReferenceDate: 20 * 86_400)
        let goal = try financialGoal(targetDate: FinancialDate(year: 2001, month: 1, day: 16))

        #expect(try goal.daysRemaining(relativeTo: referenceDate, timeZone: .gmt) == -5)
    }

    @Test("Days remaining is stable across a daylight-saving transition")
    func goalDaysRemainingIsDSTStable() throws {
        let pacific = try #require(TimeZone(identifier: "America/Los_Angeles"))
        var pacificCalendar = Calendar(identifier: .gregorian)
        pacificCalendar.timeZone = pacific
        let referenceDate = try #require(pacificCalendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12)))
        let goal = try financialGoal(targetDate: FinancialDate(year: 2026, month: 3, day: 9))

        #expect(try goal.daysRemaining(relativeTo: referenceDate, timeZone: pacific) == 2)
    }

    @Test("Financial dates stay Gregorian at the caller's Shanghai civil-day boundary")
    func goalDaysRemainingKeepsGregorianSemantics() throws {
        let shanghai = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let beforeMidnight = try businessInstant(year: 2026, month: 1, day: 1, hour: 23, minute: 30, timeZone: shanghai)
        let afterMidnight = try businessInstant(year: 2026, month: 1, day: 2, hour: 0, minute: 30, timeZone: shanghai)
        let goal = try financialGoal(targetDate: FinancialDate(year: 2026, month: 1, day: 2))

        #expect(try goal.daysRemaining(relativeTo: beforeMidnight, timeZone: shanghai) == 1)
        #expect(try goal.daysRemaining(relativeTo: afterMidnight, timeZone: shanghai) == 0)
    }

    @Test("Days remaining rejects a non-finite explicit reference date")
    func goalRejectsInvalidReferenceDate() throws {
        let goal = try financialGoal()

        #expect(throws: FinancialGoalError.invalidReferenceDate) {
            try goal.daysRemaining(
                relativeTo: Date(timeIntervalSinceReferenceDate: .nan),
                timeZone: .gmt
            )
        }
        #expect(throws: FinancialGoalError.invalidReferenceDate) {
            try goal.daysRemaining(
                relativeTo: businessInstant(year: 2201, month: 1, day: 1),
                timeZone: .gmt
            )
        }
        #expect(throws: FinancialGoalError.invalidReferenceDate) {
            try goal.daysRemaining(
                relativeTo: Date(timeIntervalSinceReferenceDate: 1_000_000_000_000),
                timeZone: .gmt
            )
        }
    }

    @Test("Financial goal Codable reuses validation")
    func goalDecodingRejectsInvalidRawData() {
        let invalid = Data(#"{"id":"00000000-0000-0000-0000-000000000101","name":"Goal","kind":"housing","targetAmount":{"amount":0,"currency":"CNY"},"preparedAmount":{"amount":0,"currency":"CNY"},"targetDate":{"year":2026,"month":1,"day":1},"priority":"high","acceptableDelayDays":0,"isArchived":false}"#.utf8)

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
            targetDate: FinancialDate(year: 2050, month: 6, day: 30),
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
        let referenceDate = Date(timeIntervalSinceReferenceDate: 2_000)
        let cashFlow = try cashFlowProfile(currency: .usd, asOf: referenceDate)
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

    @Test("Financial health input rejects liquid assets above total assets")
    func healthInputRejectsLiquidAssetsAboveTotalAssets() throws {
        let cashFlow = try cashFlowProfile()

        #expect(throws: FinancialHealthInputError.liquidAssetsExceedTotalAssets) {
            try FinancialHealthInput(
                cashFlow: cashFlow,
                liquidAssets: Money(101, currency: .cny),
                totalAssets: Money(100, currency: .cny),
                totalLiabilities: Money(0, currency: .cny),
                referenceDate: Date(timeIntervalSinceReferenceDate: 2_000)
            )
        }
    }

    @Test("Financial health input rejects cash flow observations after the reference instant")
    func healthInputRejectsFutureCashFlow() throws {
        let cashFlow = try cashFlowProfile(asOf: Date(timeIntervalSinceReferenceDate: 2_001))

        #expect(throws: FinancialHealthInputError.cashFlowAsOfAfterReferenceDate) {
            try FinancialHealthInput(
                cashFlow: cashFlow,
                liquidAssets: Money(1, currency: .cny),
                totalAssets: Money(1, currency: .cny),
                totalLiabilities: Money(0, currency: .cny),
                referenceDate: Date(timeIntervalSinceReferenceDate: 2_000)
            )
        }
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

    @Test("Financial health input rejects non-finite and out-of-range reference dates")
    func healthInputRejectsInvalidReferenceDate() throws {
        let cashFlow = try cashFlowProfile()

        #expect(throws: FinancialHealthInputError.invalidReferenceDate) {
            try FinancialHealthInput(cashFlow: cashFlow, liquidAssets: Money(1, currency: .cny), totalAssets: Money(1, currency: .cny), totalLiabilities: Money(1, currency: .cny), referenceDate: Date(timeIntervalSinceReferenceDate: .nan))
        }
        #expect(throws: FinancialHealthInputError.invalidReferenceDate) {
            try FinancialHealthInput(cashFlow: cashFlow, liquidAssets: Money(1, currency: .cny), totalAssets: Money(1, currency: .cny), totalLiabilities: Money(1, currency: .cny), referenceDate: businessInstant(year: 2201, month: 1, day: 1))
        }
        #expect(throws: FinancialHealthInputError.invalidReferenceDate) {
            try FinancialHealthInput(cashFlow: cashFlow, liquidAssets: Money(1, currency: .cny), totalAssets: Money(1, currency: .cny), totalLiabilities: Money(1, currency: .cny), referenceDate: Date(timeIntervalSinceReferenceDate: 1_000_000_000_000))
        }
    }

    @Test("Financial health Codable reuses validation")
    func healthInputDecodingRejectsInvalidRawData() throws {
        let cashFlowData = try JSONEncoder().encode(cashFlowProfile())
        let rawCashFlowObject = try JSONSerialization.jsonObject(with: cashFlowData)
        let cashFlowObject = try #require(rawCashFlowObject as? [String: Any])
        let mismatchObject: [String: Any] = [
            "cashFlow": cashFlowObject,
            "liquidAssets": ["amount": 1, "currency": "USD"],
            "totalAssets": ["amount": 1, "currency": "CNY"],
            "totalLiabilities": ["amount": 1, "currency": "CNY"],
            "referenceDate": 2_000
        ]
        let liquidAssetsObject: [String: Any] = [
            "cashFlow": cashFlowObject,
            "liquidAssets": ["amount": 2, "currency": "CNY"],
            "totalAssets": ["amount": 1, "currency": "CNY"],
            "totalLiabilities": ["amount": 0, "currency": "CNY"],
            "referenceDate": 2_000
        ]
        let futureCashFlowObject: [String: Any] = [
            "cashFlow": cashFlowObject,
            "liquidAssets": ["amount": 1, "currency": "CNY"],
            "totalAssets": ["amount": 1, "currency": "CNY"],
            "totalLiabilities": ["amount": 0, "currency": "CNY"],
            "referenceDate": 0
        ]
        let mismatch = try JSONSerialization.data(withJSONObject: mismatchObject)
        let excessiveLiquidAssets = try JSONSerialization.data(withJSONObject: liquidAssetsObject)
        let futureCashFlow = try JSONSerialization.data(withJSONObject: futureCashFlowObject)

        #expect(throws: FinancialHealthInputError.liquidAssetsCurrencyMismatch(expected: .cny, actual: .usd)) {
            try JSONDecoder().decode(FinancialHealthInput.self, from: mismatch)
        }
        #expect(throws: FinancialHealthInputError.liquidAssetsExceedTotalAssets) {
            try JSONDecoder().decode(FinancialHealthInput.self, from: excessiveLiquidAssets)
        }
        #expect(throws: FinancialHealthInputError.cashFlowAsOfAfterReferenceDate) {
            try JSONDecoder().decode(FinancialHealthInput.self, from: futureCashFlow)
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
