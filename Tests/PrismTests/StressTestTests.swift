import Foundation
import Testing
@testable import Prism

private let stressAsOf = Date(timeIntervalSince1970: 1_767_225_600)

private let stressCashID = UUID(uuidString: "30000000-0000-0000-0000-000000000001")!
private let stressStockID = UUID(uuidString: "30000000-0000-0000-0000-000000000002")!
private let stressRealEstateID = UUID(uuidString: "30000000-0000-0000-0000-000000000003")!
private let stressLiabilityID = UUID(uuidString: "30000000-0000-0000-0000-000000000004")!

private func stressDecimal(_ value: String) throws -> Decimal {
    try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
}

private func stressMoney(
    _ value: String,
    currency: Currency = .cny
) throws -> Money {
    try Money(stressDecimal(value), currency: currency)
}

private func stressAsset(
    id: UUID,
    value: String,
    category: AssetCategory,
    market: Market = .mainlandChina,
    currency: Currency = .cny,
    liquidity: LiquidityLevel,
    industry: String? = nil
) throws -> StressAssetExposure {
    try StressAssetExposure(
        assetID: id,
        category: category,
        market: market,
        industry: industry,
        currency: currency,
        liquidity: liquidity,
        currentValue: stressMoney(value, currency: currency),
        valuationAsOf: stressAsOf
    )
}

private func stressLiability(
    id: UUID,
    balance: String,
    currency: Currency = .cny,
    monthlyPayment: String? = nil,
    rateBehavior: StressDebtRateBehavior? = .fixed
) throws -> StressLiabilityExposure {
    try StressLiabilityExposure(
        liabilityID: id,
        kind: .mortgage,
        balance: stressMoney(balance, currency: currency),
        currentAnnualInterestRate: stressDecimal("0.04"),
        contractualMonthlyPayment: try monthlyPayment.map {
            try stressMoney($0, currency: currency)
        },
        rateBehavior: rateBehavior
    )
}

private func stressCashFlow(
    stableIncome: String = "30000",
    variableIncome: String = "5000",
    necessaryFixed: String = "8000",
    discretionaryFixed: String = "2000",
    necessaryVariable: String = "4000",
    discretionaryVariable: String = "3000",
    debtPayments: String = "5000",
    asOf: Date = stressAsOf
) throws -> CashFlowProfile {
    try CashFlowProfile(
        currency: .cny,
        stableMonthlyIncome: stressMoney(stableIncome),
        variableMonthlyIncome: stressMoney(variableIncome),
        necessaryFixedMonthlyExpenses: stressMoney(necessaryFixed),
        discretionaryFixedMonthlyExpenses: stressMoney(discretionaryFixed),
        necessaryVariableMonthlyExpenses: stressMoney(necessaryVariable),
        discretionaryVariableMonthlyExpenses: stressMoney(discretionaryVariable),
        monthlyDebtPayments: stressMoney(debtPayments),
        asOf: asOf
    )
}

private func stressInput(
    assets: [StressAssetExposure],
    liabilities: [StressLiabilityExposure] = [],
    cashFlow: CashFlowProfile? = nil,
    goals: [StressGoalInput] = [],
    fxRates: [StressFXRateEvidence] = [],
    scenario: StressScenario
) throws -> StressTestInput {
    try StressTestInput(
        reportingCurrency: .cny,
        referenceDate: stressAsOf,
        assets: assets,
        liabilities: liabilities,
        cashFlow: cashFlow,
        goals: goals,
        fxRates: fxRates,
        scenario: scenario
    )
}

private func requireStressMoney(_ value: StressMoneyValue) throws -> Money {
    guard case let .available(money) = value else {
        Issue.record("Expected an available stress-test money value")
        throw StressTestFailure.expectedAvailable
    }
    return money
}

private func requireStressRatio(_ value: StressRatioValue) throws -> Decimal {
    guard case let .available(ratio) = value else {
        Issue.record("Expected an available stress-test ratio")
        throw StressTestFailure.expectedAvailable
    }
    return ratio
}

private func requireStressDuration(_ value: StressDurationValue) throws -> Decimal {
    guard case let .finite(months) = value else {
        Issue.record("Expected a finite stress-test duration")
        throw StressTestFailure.expectedFiniteDuration
    }
    return months
}

private func requireStressBoolean(_ value: StressBooleanValue) throws -> Bool {
    guard case let .available(boolean) = value else {
        Issue.record("Expected an available stress-test boolean")
        throw StressTestFailure.expectedAvailable
    }
    return boolean
}

private func requireMissingDebtTerms(
    _ value: StressMoneyValue,
    liabilityID: UUID
) throws {
    guard case let .unavailable(reason) = value,
          case let .missingDebtTerms(missingID) = reason,
          missingID == liabilityID else {
        Issue.record("Expected missing debt terms for \(liabilityID)")
        throw StressTestFailure.expectedMissingDebtTerms
    }
}

private func requireMissingDebtTerms(
    _ value: StressRatioValue,
    liabilityID: UUID
) throws {
    guard case let .unavailable(reason) = value,
          case let .missingDebtTerms(missingID) = reason,
          missingID == liabilityID else {
        Issue.record("Expected missing debt terms for \(liabilityID)")
        throw StressTestFailure.expectedMissingDebtTerms
    }
}

private func requireMissingDebtTerms(
    _ value: StressDurationValue,
    liabilityID: UUID
) throws {
    guard case let .unavailable(reason) = value,
          case let .missingDebtTerms(missingID) = reason,
          missingID == liabilityID else {
        Issue.record("Expected missing debt terms for \(liabilityID)")
        throw StressTestFailure.expectedMissingDebtTerms
    }
}

private func expectStressClose(
    _ actual: Decimal,
    _ expected: String,
    tolerance: Decimal = Decimal(string: "0.000001")!
) throws {
    let expected = try stressDecimal(expected)
    let difference = actual >= expected ? actual - expected : expected - actual
    #expect(difference <= tolerance)
}

private enum StressTestFailure: Error {
    case expectedAvailable
    case expectedFiniteDuration
    case expectedMissingDebtTerms
}

@Suite("Household stress-test engine")
struct StressTestEngineTests {
    @Test("Combined CNY scenario produces the agreed household golden metrics")
    func combinedCNYGolden() throws {
        let assets = [
            try stressAsset(
                id: stressCashID,
                value: "100000",
                category: .cash,
                liquidity: .high
            ),
            try stressAsset(
                id: stressStockID,
                value: "200000",
                category: .stock,
                liquidity: .medium
            ),
            try stressAsset(
                id: stressRealEstateID,
                value: "1000000",
                category: .realEstate,
                liquidity: .illiquid
            )
        ]
        let liability = try stressLiability(
            id: stressLiabilityID,
            balance: "400000",
            monthlyPayment: "5000"
        )
        let goal = try FinancialGoal(
            id: UUID(uuidString: "30000000-0000-0000-0000-000000000005")!,
            name: "安全储备",
            kind: .emergencyFund,
            targetAmount: stressMoney("100000"),
            preparedAmount: stressMoney("20000"),
            targetDate: FinancialDate(year: 2027, month: 1, day: 1),
            priority: .critical,
            acceptableDelayDays: 0
        )
        let scenario = try StressScenario(
            durationMonths: 6,
            marketShock: MarketShock(
                declineRate: stressDecimal("0.25"),
                scope: MarketShockScope(
                    categories: [.stock],
                    markets: nil,
                    industries: nil
                )
            ),
            fxShocks: [],
            incomeShock: IncomeShock(
                stableIncomeReductionRate: stressDecimal("0.50"),
                variableIncomeReductionRate: stressDecimal("1")
            ),
            expenseShock: ExpenseShock(
                necessaryFixedIncreaseRate: stressDecimal("0.25"),
                discretionaryFixedIncreaseRate: .zero,
                necessaryVariableIncreaseRate: .zero,
                discretionaryVariableIncreaseRate: .zero
            ),
            interestRateShock: nil,
            realEstateShock: RealEstateShock(
                declineRate: stressDecimal("0.20")
            ),
            immediateExpenses: [stressMoney("30000")]
        )

        let result = StressTestEngine().analyze(
            try stressInput(
                assets: assets,
                liabilities: [liability],
                cashFlow: stressCashFlow(),
                goals: [StressGoalInput(goal: goal, plan: nil)],
                scenario: scenario
            )
        )

        #expect(try requireStressMoney(result.baseline.netWorth) == stressMoney("900000"))
        #expect(try requireStressMoney(result.stressed.totalAssets) == stressMoney("1020000"))
        #expect(try requireStressMoney(result.stressed.totalLiabilities) == stressMoney("400000"))
        #expect(try requireStressMoney(result.stressed.netWorth) == stressMoney("620000"))
        #expect(try requireStressMoney(result.impact.netWorthChange) == stressMoney("-280000"))
        #expect(try requireStressMoney(result.stressed.liquidAssets) == stressMoney("70000"))
        #expect(try requireStressMoney(result.stressed.monthlyIncome) == stressMoney("15000"))
        #expect(try requireStressMoney(result.stressed.necessaryExpenses) == stressMoney("19000"))
        #expect(try requireStressMoney(result.stressed.lifestyleExpenses) == stressMoney("24000"))
        #expect(try requireStressMoney(result.stressed.monthlyDebtPayments) == stressMoney("5000"))
        try expectStressClose(
            requireStressRatio(result.stressed.debtServicePressure),
            "0.3333333333333333"
        )
        #expect(try requireStressDuration(result.impact.maximumSustainableDuration) == stressDecimal("17.5"))
        try expectStressClose(
            requireStressDuration(result.impact.lifestyleRunway),
            "7.777777777777778"
        )
        #expect(try requireStressMoney(result.impact.nominalGoalGap) == stressMoney("80000"))
        #expect(try requireStressBoolean(result.impact.survivesScenarioDuration))
    }

    @Test("An FX shock revalues foreign assets and liabilities symmetrically")
    func fxAffectsAssetsAndLiabilities() throws {
        let usdAsset = try stressAsset(
            id: stressStockID,
            value: "1000",
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .medium
        )
        let usdLiability = try stressLiability(
            id: stressLiabilityID,
            balance: "500",
            currency: .usd
        )
        let scenario = try StressScenario(
            durationMonths: 6,
            marketShock: nil,
            fxShocks: [
                FXShock(
                    currency: .usd,
                    reportingValueChangeRate: stressDecimal("-0.10")
                )
            ],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: []
        )
        let rate = try StressFXRateEvidence(
            sourceCurrency: .usd,
            reportingCurrency: .cny,
            reportingCurrencyPerSourceUnit: stressDecimal("7"),
            asOf: stressAsOf,
            source: "test"
        )

        let result = StressTestEngine().analyze(
            try stressInput(
                assets: [usdAsset],
                liabilities: [usdLiability],
                fxRates: [rate],
                scenario: scenario
            )
        )

        #expect(try requireStressMoney(result.baseline.totalAssets) == stressMoney("7000"))
        #expect(try requireStressMoney(result.baseline.totalLiabilities) == stressMoney("3500"))
        #expect(try requireStressMoney(result.baseline.netWorth) == stressMoney("3500"))
        #expect(try requireStressMoney(result.stressed.totalAssets) == stressMoney("6300"))
        #expect(try requireStressMoney(result.stressed.totalLiabilities) == stressMoney("3150"))
        #expect(try requireStressMoney(result.stressed.netWorth) == stressMoney("3150"))
        #expect(try requireStressMoney(result.impact.netWorthChange) == stressMoney("-350"))
    }

    @Test("Missing floating-rate terms make only payment-dependent fields unavailable")
    func missingInterestRateTermIsFieldLevelUnavailable() throws {
        let liability = try stressLiability(
            id: stressLiabilityID,
            balance: "200000",
            monthlyPayment: "4000",
            rateBehavior: nil
        )
        let scenario = try StressScenario(
            durationMonths: 6,
            marketShock: nil,
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: InterestRateShock(annualRateDeltaBasisPoints: 200),
            realEstateShock: nil,
            immediateExpenses: []
        )

        let result = StressTestEngine().analyze(
            try stressInput(
                assets: [
                    stressAsset(
                        id: stressCashID,
                        value: "100000",
                        category: .cash,
                        liquidity: .high
                    )
                ],
                liabilities: [liability],
                cashFlow: stressCashFlow(
                    stableIncome: "20000",
                    variableIncome: "0",
                    necessaryFixed: "5000",
                    discretionaryFixed: "0",
                    necessaryVariable: "0",
                    discretionaryVariable: "0",
                    debtPayments: "4000"
                ),
                scenario: scenario
            )
        )

        #expect(try requireStressMoney(result.stressed.netWorth) == stressMoney("-100000"))
        try requireMissingDebtTerms(
            result.stressed.monthlyDebtPayments,
            liabilityID: stressLiabilityID
        )
        try requireMissingDebtTerms(
            result.stressed.debtServicePressure,
            liabilityID: stressLiabilityID
        )
        try requireMissingDebtTerms(
            result.impact.maximumSustainableDuration,
            liabilityID: stressLiabilityID
        )
    }

    @Test("A floating-rate shock preserves the contract-versus-model payment difference")
    func floatingRatePaymentDelta() throws {
        let liability = try StressLiabilityExposure(
            liabilityID: stressLiabilityID,
            kind: .mortgage,
            balance: stressMoney("120000"),
            currentAnnualInterestRate: .zero,
            contractualMonthlyPayment: stressMoney("9000"),
            rateBehavior: .floatingFullyAmortizing(remainingPayments: 12)
        )
        let scenario = try StressScenario(
            durationMonths: 6,
            marketShock: nil,
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: InterestRateShock(
                annualRateDeltaBasisPoints: 1_200
            ),
            realEstateShock: nil,
            immediateExpenses: []
        )
        let result = StressTestEngine().analyze(
            try stressInput(
                assets: [],
                liabilities: [liability],
                cashFlow: stressCashFlow(
                    stableIncome: "20000",
                    variableIncome: "0",
                    necessaryFixed: "0",
                    discretionaryFixed: "0",
                    necessaryVariable: "0",
                    discretionaryVariable: "0",
                    debtPayments: "9000"
                ),
                scenario: scenario
            )
        )

        #expect(
            try requireStressMoney(result.stressed.monthlyDebtPayments)
                == stressMoney("9661.85")
        )
    }

    @Test("A shocked annual rate outside the supported range stays explicit")
    func shockedRateOutOfRange() throws {
        let liability = try StressLiabilityExposure(
            liabilityID: stressLiabilityID,
            kind: .mortgage,
            balance: stressMoney("120000"),
            currentAnnualInterestRate: stressDecimal("0.95"),
            contractualMonthlyPayment: stressMoney("10000"),
            rateBehavior: .floatingFullyAmortizing(remainingPayments: 12)
        )
        let scenario = try StressScenario(
            durationMonths: 6,
            marketShock: nil,
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: InterestRateShock(
                annualRateDeltaBasisPoints: 1_000
            ),
            realEstateShock: nil,
            immediateExpenses: []
        )
        let result = StressTestEngine().analyze(
            try stressInput(
                assets: [],
                liabilities: [liability],
                cashFlow: stressCashFlow(debtPayments: "10000"),
                scenario: scenario
            )
        )

        guard case let .unavailable(reason)
            = result.stressed.monthlyDebtPayments,
              case let .shockedAnnualRateOutOfRange(id, rate) = reason else {
            Issue.record("Expected a typed out-of-range shocked rate")
            return
        }
        #expect(id == stressLiabilityID)
        #expect(rate == (try stressDecimal("1.05")))
    }

    @Test("An industry-scoped shock cannot silently skip an unclassified candidate")
    func missingIndustryClassification() throws {
        let scenario = try StressScenario(
            durationMonths: 6,
            marketShock: MarketShock(
                declineRate: stressDecimal("0.25"),
                scope: MarketShockScope(
                    categories: [.stock],
                    markets: nil,
                    industries: ["Technology"]
                )
            ),
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: []
        )
        let result = StressTestEngine().analyze(
            try stressInput(
                assets: [
                    stressAsset(
                        id: stressStockID,
                        value: "100",
                        category: .stock,
                        liquidity: .medium
                    )
                ],
                scenario: scenario
            )
        )

        #expect(
            try requireStressMoney(result.baseline.totalAssets)
                == stressMoney("100")
        )
        guard case let .unavailable(reason) = result.stressed.totalAssets,
              reason == .missingIndustryClassification(stressStockID) else {
            Issue.record("Expected a missing industry classification gap")
            return
        }
    }

    @Test("A cash-flow snapshot after the reference date is rejected")
    func futureCashFlowIsRejected() throws {
        let future = stressAsOf.addingTimeInterval(86_400)
        let scenario = try StressScenario(
            durationMonths: 1,
            marketShock: nil,
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: []
        )

        #expect(throws: StressTestValidationError.cashFlowAfterReferenceDate) {
            try stressInput(
                assets: [],
                cashFlow: stressCashFlow(asOf: future),
                scenario: scenario
            )
        }
    }

    @Test("A one-hundred-percent decline floors the scoped asset at zero")
    func totalMarketDecline() throws {
        let scenario = try StressScenario(
            durationMonths: 6,
            marketShock: MarketShock(
                declineRate: Decimal(1),
                scope: MarketShockScope(
                    categories: [.stock],
                    markets: nil,
                    industries: nil
                )
            ),
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: []
        )
        let result = StressTestEngine().analyze(
            try stressInput(
                assets: [
                    stressAsset(
                        id: stressStockID,
                        value: "100",
                        category: .stock,
                        liquidity: .medium
                    )
                ],
                scenario: scenario
            )
        )

        #expect(try requireStressMoney(result.stressed.totalAssets) == stressMoney("0"))
        #expect(try requireStressMoney(result.stressed.netWorth) == stressMoney("0"))
    }

    @Test("Immediate expense beyond liquidity becomes an explicit unfunded liability")
    func immediateExpenseBeyondLiquidAssets() throws {
        let scenario = try StressScenario(
            durationMonths: 1,
            marketShock: nil,
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: [stressMoney("30000")]
        )
        let result = StressTestEngine().analyze(
            try stressInput(
                assets: [
                    stressAsset(
                        id: stressCashID,
                        value: "10000",
                        category: .cash,
                        liquidity: .high
                    )
                ],
                scenario: scenario
            )
        )

        #expect(try requireStressMoney(result.stressed.liquidAssets) == stressMoney("0"))
        #expect(try requireStressMoney(result.impact.immediateLiquidityShortfall) == stressMoney("20000"))
        #expect(try requireStressMoney(result.stressed.totalAssets) == stressMoney("0"))
        #expect(try requireStressMoney(result.stressed.totalLiabilities) == stressMoney("20000"))
        #expect(try requireStressMoney(result.stressed.netWorth) == stressMoney("-20000"))
    }

    @Test("Every collection input is canonicalized before analysis")
    func inputOrderDoesNotChangeResult() throws {
        let assets = [
            try stressAsset(
                id: stressCashID,
                value: "1000",
                category: .cash,
                liquidity: .high
            ),
            try stressAsset(
                id: stressStockID,
                value: "100",
                category: .stock,
                market: .unitedStates,
                currency: .usd,
                liquidity: .medium
            ),
            try stressAsset(
                id: stressRealEstateID,
                value: "200",
                category: .fund,
                market: .hongKong,
                currency: .hkd,
                liquidity: .low
            )
        ]
        let liabilities = [
            try stressLiability(
                id: stressLiabilityID,
                balance: "20",
                currency: .usd
            ),
            try stressLiability(
                id: UUID(uuidString: "30000000-0000-0000-0000-000000000006")!,
                balance: "30",
                currency: .hkd
            )
        ]
        let firstGoal = try FinancialGoal(
            id: UUID(uuidString: "30000000-0000-0000-0000-000000000007")!,
            name: "目标 A",
            kind: .majorPurchase,
            targetAmount: stressMoney("1000"),
            preparedAmount: stressMoney("200"),
            targetDate: FinancialDate(year: 2027, month: 6, day: 1),
            priority: .medium,
            acceptableDelayDays: 30
        )
        let secondGoal = try FinancialGoal(
            id: UUID(uuidString: "30000000-0000-0000-0000-000000000008")!,
            name: "目标 B",
            kind: .education,
            targetAmount: stressMoney("2000"),
            preparedAmount: stressMoney("500"),
            targetDate: FinancialDate(year: 2028, month: 6, day: 1),
            priority: .high,
            acceptableDelayDays: 30
        )
        let goals = [
            StressGoalInput(goal: firstGoal, plan: nil),
            StressGoalInput(goal: secondGoal, plan: nil)
        ]
        let rates = [
            try StressFXRateEvidence(
                sourceCurrency: .usd,
                reportingCurrency: .cny,
                reportingCurrencyPerSourceUnit: stressDecimal("7"),
                asOf: stressAsOf,
                source: "USD test"
            ),
            try StressFXRateEvidence(
                sourceCurrency: .hkd,
                reportingCurrency: .cny,
                reportingCurrencyPerSourceUnit: stressDecimal("0.9"),
                asOf: stressAsOf,
                source: "HKD test"
            )
        ]
        let forwardScenario = try StressScenario(
            durationMonths: 6,
            marketShock: MarketShock(
                declineRate: stressDecimal("0.1"),
                scope: MarketShockScope(
                    categories: [.stock, .fund],
                    markets: [.unitedStates, .hongKong],
                    industries: nil
                )
            ),
            fxShocks: [
                FXShock(currency: .usd, reportingValueChangeRate: stressDecimal("-0.1")),
                FXShock(currency: .hkd, reportingValueChangeRate: stressDecimal("0.05"))
            ],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: [stressMoney("100"), stressMoney("200")]
        )
        let reversedScenario = try StressScenario(
            durationMonths: 6,
            marketShock: MarketShock(
                declineRate: stressDecimal("0.1"),
                scope: MarketShockScope(
                    categories: [.fund, .stock],
                    markets: [.hongKong, .unitedStates],
                    industries: nil
                )
            ),
            fxShocks: [
                FXShock(currency: .hkd, reportingValueChangeRate: stressDecimal("0.05")),
                FXShock(currency: .usd, reportingValueChangeRate: stressDecimal("-0.1"))
            ],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: [stressMoney("200"), stressMoney("100")]
        )

        let forward = try stressInput(
            assets: assets,
            liabilities: liabilities,
            goals: goals,
            fxRates: rates,
            scenario: forwardScenario
        )
        let reversed = try stressInput(
            assets: Array(assets.reversed()),
            liabilities: Array(liabilities.reversed()),
            goals: Array(goals.reversed()),
            fxRates: Array(rates.reversed()),
            scenario: reversedScenario
        )

        #expect(
            StressTestEngine().analyze(forward)
                == StressTestEngine().analyze(reversed)
        )
    }

    @Test("Stress inputs reject collections beyond their synchronous work budget")
    func inputCollectionLimits() throws {
        let scenario = try StressScenario(
            durationMonths: 1,
            marketShock: nil,
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: []
        )
        let asset = try stressAsset(
            id: stressCashID,
            value: "1",
            category: .cash,
            liquidity: .high
        )
        #expect(
            throws: StressTestValidationError.tooManyAssets(
                maximum: StressTestInput.maximumAssetCount,
                actual: StressTestInput.maximumAssetCount + 1
            )
        ) {
            try stressInput(
                assets: Array(
                    repeating: asset,
                    count: StressTestInput.maximumAssetCount + 1
                ),
                scenario: scenario
            )
        }

        let liability = try stressLiability(
            id: stressLiabilityID,
            balance: "1"
        )
        #expect(
            throws: StressTestValidationError.tooManyLiabilities(
                maximum: StressTestInput.maximumLiabilityCount,
                actual: StressTestInput.maximumLiabilityCount + 1
            )
        ) {
            try stressInput(
                assets: [],
                liabilities: Array(
                    repeating: liability,
                    count: StressTestInput.maximumLiabilityCount + 1
                ),
                scenario: scenario
            )
        }

        let goal = try FinancialGoal(
            name: "边界目标",
            kind: .custom,
            targetAmount: stressMoney("1"),
            preparedAmount: Money.zero(currency: .cny),
            targetDate: FinancialDate(year: 2027, month: 1, day: 1),
            priority: .low,
            acceptableDelayDays: 0
        )
        #expect(
            throws: StressTestValidationError.tooManyGoals(
                maximum: StressTestInput.maximumGoalCount,
                actual: StressTestInput.maximumGoalCount + 1
            )
        ) {
            try stressInput(
                assets: [],
                goals: Array(
                    repeating: StressGoalInput(goal: goal, plan: nil),
                    count: StressTestInput.maximumGoalCount + 1
                ),
                scenario: scenario
            )
        }

        let rate = try StressFXRateEvidence(
            sourceCurrency: .usd,
            reportingCurrency: .cny,
            reportingCurrencyPerSourceUnit: stressDecimal("7"),
            asOf: stressAsOf,
            source: "limit"
        )
        #expect(
            throws: StressTestValidationError.tooManyExchangeRates(
                maximum: StressTestInput.maximumExchangeRateCount,
                actual: StressTestInput.maximumExchangeRateCount + 1
            )
        ) {
            try stressInput(
                assets: [],
                fxRates: Array(
                    repeating: rate,
                    count: StressTestInput.maximumExchangeRateCount + 1
                ),
                scenario: scenario
            )
        }
    }

    @Test("Scenario detail collections accept their boundary and reject one more item")
    func scenarioCollectionLimits() throws {
        let industries = (0..<MarketShockScope.maximumIndustryCount).map {
            "Industry-\($0)"
        }
        _ = try MarketShockScope(
            categories: [.stock],
            markets: nil,
            industries: industries
        )
        #expect(
            throws: StressTestValidationError.tooManyIndustries(
                maximum: MarketShockScope.maximumIndustryCount,
                actual: MarketShockScope.maximumIndustryCount + 1
            )
        ) {
            try MarketShockScope(
                categories: [.stock],
                markets: nil,
                industries: industries + ["Industry-overflow"]
            )
        }

        let expenses = Array(
            repeating: Money.zero(currency: .cny),
            count: StressScenario.maximumImmediateExpenseCount
        )
        _ = try StressScenario(
            durationMonths: 1,
            marketShock: nil,
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: expenses
        )
        #expect(
            throws: StressTestValidationError.tooManyImmediateExpenses(
                maximum: StressScenario.maximumImmediateExpenseCount,
                actual: StressScenario.maximumImmediateExpenseCount + 1
            )
        ) {
            try StressScenario(
                durationMonths: 1,
                marketShock: nil,
                fxShocks: [],
                incomeShock: nil,
                expenseShock: nil,
                interestRateShock: nil,
                realEstateShock: nil,
                immediateExpenses: expenses + [.zero(currency: .cny)]
            )
        }
    }

    @Test("Bounded decoders reject oversized input and derived-result arrays")
    func boundedDecoding() throws {
        let scenario = try StressScenario(
            durationMonths: 1,
            marketShock: nil,
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: []
        )
        let input = try stressInput(assets: [], scenario: scenario)
        var inputObject = try #require(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(input)
            ) as? [String: Any]
        )
        inputObject["assets"] = Array(
            repeating: NSNull(),
            count: StressTestInput.maximumAssetCount + 1
        )
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(
                StressTestInput.self,
                from: JSONSerialization.data(withJSONObject: inputObject)
            )
        }

        let oneAssetInput = try stressInput(
            assets: [
                stressAsset(
                    id: stressCashID,
                    value: "1",
                    category: .cash,
                    liquidity: .high
                )
            ],
            scenario: scenario
        )
        let result = StressTestEngine().analyze(oneAssetInput)
        var resultObject = try #require(
            JSONSerialization.jsonObject(
                with: JSONEncoder().encode(result)
            ) as? [String: Any]
        )
        let encodedAssets = try #require(resultObject["assets"] as? [Any])
        resultObject["assets"] = [encodedAssets[0], encodedAssets[0]]
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(
                StressTestResult.self,
                from: JSONSerialization.data(withJSONObject: resultObject)
            )
        }
    }

    @Test("Result Codable round trip rejects formula and derived-result tampering")
    func codableTamperResistance() throws {
        let scenario = try StressScenario(
            durationMonths: 6,
            marketShock: MarketShock(
                declineRate: stressDecimal("0.25"),
                scope: MarketShockScope(
                    categories: [.stock],
                    markets: nil,
                    industries: nil
                )
            ),
            fxShocks: [],
            incomeShock: nil,
            expenseShock: nil,
            interestRateShock: nil,
            realEstateShock: nil,
            immediateExpenses: []
        )
        let result = StressTestEngine().analyze(
            try stressInput(
                assets: [
                    stressAsset(
                        id: stressStockID,
                        value: "100",
                        category: .stock,
                        liquidity: .medium
                    )
                ],
                scenario: scenario
            )
        )
        let encoded = try JSONEncoder().encode(result)

        #expect(try JSONDecoder().decode(StressTestResult.self, from: encoded) == result)
        #expect(result.formulaVersion == StressTestEngine.formulaVersion)

        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object["formulaVersion"] = "tampered"
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                StressTestResult.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }

        object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object["stressed"] = object["baseline"]
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                StressTestResult.self,
                from: JSONSerialization.data(withJSONObject: object)
            )
        }
    }
}
