import Foundation
import Testing
@testable import Prism

private func stressSnapshot(dueDate: Date) throws -> LedgerSnapshot {
    let base = try PreviewData.sampleSnapshot()
    let liability = try Liability(
        name: "浮动利率贷款",
        kind: .mortgage,
        balance: Money(200_000, currency: .cny),
        annualInterestRate: Decimal(string: "0.035")!,
        monthlyPayment: Money(2_000, currency: .cny),
        dueDate: dueDate
    )
    return try LedgerSnapshot(
        portfolio: Portfolio(
            assets: base.portfolio.assets,
            liabilities: [liability],
            valuations: base.portfolio.valuations
        ),
        exchangeRateBook: base.exchangeRateBook,
        reportingCurrency: base.reportingCurrency,
        revision: base.revision,
        updatedAt: base.updatedAt
    )
}

private func stressFactoryInput(_ snapshot: LedgerSnapshot) throws -> StressTestInput {
    try StressInputFactory().make(
        snapshot: snapshot,
        referenceDate: snapshot.updatedAt,
        durationMonths: 12,
        marketDeclineRate: 0.2,
        incomeReductionRate: 0.1,
        expenseIncreaseRate: 0.1,
        foreignCurrencyChangeRate: 0,
        realEstateDeclineRate: 0.1,
        interestRateBasisPoints: 100,
        immediateExpenseText: "0"
    )
}

@Suite("Stress scenario presentation input")
struct StressInputFactoryTests {
    @Test("Builds bounded stress evidence from the current local ledger")
    func buildsEvidence() throws {
        let snapshot = try PreviewData.sampleSnapshot()
        let input = try StressInputFactory().make(
            snapshot: snapshot,
            referenceDate: snapshot.updatedAt,
            durationMonths: 18,
            marketDeclineRate: Decimal(string: "0.25")!,
            incomeReductionRate: Decimal(string: "0.10")!,
            expenseIncreaseRate: Decimal(string: "0.08")!,
            foreignCurrencyChangeRate: Decimal(string: "-0.12")!,
            realEstateDeclineRate: Decimal(string: "0.18")!,
            interestRateBasisPoints: 150,
            immediateExpenseText: "12000"
        )

        #expect(input.reportingCurrency == .cny)
        #expect(input.assets.count == 2)
        #expect(input.liabilities.count == 1)
        #expect(input.fxRates.count == 1)
        #expect(input.fxRates.first?.sourceCurrency == .usd)
        #expect(input.fxRates.first?.reportingCurrencyPerSourceUnit == Decimal(string: "7.18"))
        #expect(input.scenario.durationMonths == 18)
        #expect(input.scenario.marketShock?.declineRate == Decimal(string: "0.25"))
        #expect(input.scenario.fxShocks.first?.currency == .usd)
        #expect(
            input.scenario.fxShocks.first?.reportingValueChangeRate
                == Decimal(string: "-0.12")
        )
        #expect(input.scenario.realEstateShock?.declineRate == Decimal(string: "0.18"))
        #expect(input.scenario.interestRateShock?.annualRateDeltaBasisPoints == 150)
        #expect(input.scenario.immediateExpenses == [try Money(12_000, currency: .cny)])
    }

    @Test("Rejects malformed immediate expense text")
    func rejectsMalformedExpense() throws {
        let snapshot = try PreviewData.sampleSnapshot()

        #expect(throws: (any Error).self) {
            try StressInputFactory().make(
                snapshot: snapshot,
                referenceDate: snapshot.updatedAt,
                durationMonths: 12,
                marketDeclineRate: 0.2,
                incomeReductionRate: 0.1,
                expenseIncreaseRate: 0.1,
                foreignCurrencyChangeRate: 0,
                realEstateDeclineRate: 0.1,
                interestRateBasisPoints: nil,
                immediateExpenseText: "12,000"
            )
        }
    }

    @Test("Floating debt terms round a partial final month up to its payment date")
    func roundsDebtPaymentMonthsUp() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let dueDate = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 30))
        )
        let input = try stressFactoryInput(stressSnapshot(dueDate: dueDate))

        #expect(
            input.liabilities.first?.rateBehavior
                == .floatingFullyAmortizing(remainingPayments: 12)
        )
    }

    @Test("Non-future and over-1200-payment debt terms stay explicitly unavailable")
    func rejectsUnsupportedDebtTerms() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let base = try PreviewData.sampleSnapshot()
        let nonFuture = try stressFactoryInput(
            stressSnapshot(dueDate: base.updatedAt)
        )
        let distantDate = try #require(
            calendar.date(from: DateComponents(year: 2127, month: 1, day: 2))
        )
        let distant = try stressFactoryInput(stressSnapshot(dueDate: distantDate))

        #expect(nonFuture.liabilities.first?.rateBehavior == nil)
        #expect(distant.liabilities.first?.rateBehavior == nil)
    }
}
