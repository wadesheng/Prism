import Foundation

public enum StressTestValidationError: Error, Equatable, Sendable {
    case invalidReferenceDate
    case invalidAssetValue(UUID)
    case assetValueCurrencyMismatch(UUID)
    case invalidAssetValuationDate(UUID)
    case invalidLiabilityBalance(UUID)
    case invalidLiabilityInterestRate(UUID)
    case invalidLiabilityPayment(UUID)
    case liabilityPaymentCurrencyMismatch(UUID)
    case invalidDebtTerms(UUID)
    case invalidExchangeRate
    case invalidExchangeRateDate
    case emptyExchangeRateSource
    case invalidMarketScope
    case invalidShockRate
    case invalidScenarioDuration
    case invalidImmediateExpense
    case duplicateAssetID(UUID)
    case duplicateLiabilityID(UUID)
    case duplicateGoalID(UUID)
    case duplicateExchangeRate(Currency)
    case duplicateFXShock(Currency)
    case exchangeRateReportingCurrencyMismatch
    case cashFlowCurrencyMismatch
    case cashFlowAfterReferenceDate
    case goalPlanMismatch(UUID)
    case goalPlanCurrencyMismatch(UUID)
    case reportingCurrencyFXShock
    case invalidAvailableValue
    case tooManyAssets(maximum: Int, actual: Int)
    case tooManyLiabilities(maximum: Int, actual: Int)
    case tooManyGoals(maximum: Int, actual: Int)
    case tooManyExchangeRates(maximum: Int, actual: Int)
    case tooManyFXShocks(maximum: Int, actual: Int)
    case tooManyIndustries(maximum: Int, actual: Int)
    case tooManyImmediateExpenses(maximum: Int, actual: Int)
}

public struct StressAssetExposure: Codable, Equatable, Sendable {
    public let assetID: UUID
    public let category: AssetCategory
    public let market: Market
    public let industry: String?
    public let currency: Currency
    public let liquidity: LiquidityLevel
    public let currentValue: Money?
    public let valuationAsOf: Date?

    public init(
        assetID: UUID,
        category: AssetCategory,
        market: Market,
        industry: String? = nil,
        currency: Currency,
        liquidity: LiquidityLevel,
        currentValue: Money?,
        valuationAsOf: Date?
    ) throws {
        if let currentValue {
            guard currentValue.amount >= .zero else {
                throw StressTestValidationError.invalidAssetValue(assetID)
            }
            guard currentValue.currency == currency else {
                throw StressTestValidationError.assetValueCurrencyMismatch(assetID)
            }
        }
        if let valuationAsOf,
           !BusinessDateValidator.isSupportedUTCInstant(valuationAsOf) {
            throw StressTestValidationError.invalidAssetValuationDate(assetID)
        }

        let normalizedIndustry = industry?.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        self.assetID = assetID
        self.category = category
        self.market = market
        self.industry = normalizedIndustry?.isEmpty == false ? normalizedIndustry : nil
        self.currency = currency
        self.liquidity = liquidity
        self.currentValue = currentValue
        self.valuationAsOf = valuationAsOf
    }

    private enum CodingKeys: String, CodingKey {
        case assetID
        case category
        case market
        case industry
        case currency
        case liquidity
        case currentValue
        case valuationAsOf
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            assetID: container.decode(UUID.self, forKey: .assetID),
            category: container.decode(AssetCategory.self, forKey: .category),
            market: container.decode(Market.self, forKey: .market),
            industry: container.decodeIfPresent(String.self, forKey: .industry),
            currency: container.decode(Currency.self, forKey: .currency),
            liquidity: container.decode(LiquidityLevel.self, forKey: .liquidity),
            currentValue: container.decodeIfPresent(Money.self, forKey: .currentValue),
            valuationAsOf: container.decodeIfPresent(Date.self, forKey: .valuationAsOf)
        )
    }
}

public enum StressDebtRateBehavior: Codable, Equatable, Sendable {
    case fixed
    case floatingFullyAmortizing(remainingPayments: Int)
}

public struct StressLiabilityExposure: Codable, Equatable, Sendable {
    public let liabilityID: UUID
    public let kind: LiabilityKind
    public let balance: Money
    public let currentAnnualInterestRate: Decimal
    public let contractualMonthlyPayment: Money?
    public let rateBehavior: StressDebtRateBehavior?

    public init(
        liabilityID: UUID,
        kind: LiabilityKind,
        balance: Money,
        currentAnnualInterestRate: Decimal,
        contractualMonthlyPayment: Money?,
        rateBehavior: StressDebtRateBehavior?
    ) throws {
        guard balance.amount >= .zero else {
            throw StressTestValidationError.invalidLiabilityBalance(liabilityID)
        }
        guard stressValidRate(currentAnnualInterestRate, upperBound: Decimal(1)) else {
            throw StressTestValidationError.invalidLiabilityInterestRate(liabilityID)
        }
        if let contractualMonthlyPayment {
            guard contractualMonthlyPayment.amount >= .zero else {
                throw StressTestValidationError.invalidLiabilityPayment(liabilityID)
            }
            guard contractualMonthlyPayment.currency == balance.currency else {
                throw StressTestValidationError.liabilityPaymentCurrencyMismatch(
                    liabilityID
                )
            }
        }
        if case let .floatingFullyAmortizing(remainingPayments)? = rateBehavior,
           !(1...1_200).contains(remainingPayments) {
            throw StressTestValidationError.invalidDebtTerms(liabilityID)
        }

        self.liabilityID = liabilityID
        self.kind = kind
        self.balance = balance
        self.currentAnnualInterestRate = currentAnnualInterestRate
        self.contractualMonthlyPayment = contractualMonthlyPayment
        self.rateBehavior = rateBehavior
    }

    private enum CodingKeys: String, CodingKey {
        case liabilityID
        case kind
        case balance
        case currentAnnualInterestRate
        case contractualMonthlyPayment
        case rateBehavior
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            liabilityID: container.decode(UUID.self, forKey: .liabilityID),
            kind: container.decode(LiabilityKind.self, forKey: .kind),
            balance: container.decode(Money.self, forKey: .balance),
            currentAnnualInterestRate: container.decode(
                Decimal.self,
                forKey: .currentAnnualInterestRate
            ),
            contractualMonthlyPayment: container.decodeIfPresent(
                Money.self,
                forKey: .contractualMonthlyPayment
            ),
            rateBehavior: container.decodeIfPresent(
                StressDebtRateBehavior.self,
                forKey: .rateBehavior
            )
        )
    }
}

public struct StressFXRateEvidence: Codable, Equatable, Sendable {
    public let sourceCurrency: Currency
    public let reportingCurrency: Currency
    public let reportingCurrencyPerSourceUnit: Decimal
    public let asOf: Date
    public let source: String

    public init(
        sourceCurrency: Currency,
        reportingCurrency: Currency,
        reportingCurrencyPerSourceUnit: Decimal,
        asOf: Date,
        source: String
    ) throws {
        let normalizedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sourceCurrency != reportingCurrency,
              !reportingCurrencyPerSourceUnit.isNaN,
              reportingCurrencyPerSourceUnit > .zero else {
            throw StressTestValidationError.invalidExchangeRate
        }
        guard BusinessDateValidator.isSupportedUTCInstant(asOf) else {
            throw StressTestValidationError.invalidExchangeRateDate
        }
        guard !normalizedSource.isEmpty else {
            throw StressTestValidationError.emptyExchangeRateSource
        }

        self.sourceCurrency = sourceCurrency
        self.reportingCurrency = reportingCurrency
        self.reportingCurrencyPerSourceUnit = reportingCurrencyPerSourceUnit
        self.asOf = asOf
        self.source = normalizedSource
    }

    private enum CodingKeys: String, CodingKey {
        case sourceCurrency
        case reportingCurrency
        case reportingCurrencyPerSourceUnit
        case asOf
        case source
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sourceCurrency: container.decode(Currency.self, forKey: .sourceCurrency),
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
            reportingCurrencyPerSourceUnit: container.decode(
                Decimal.self,
                forKey: .reportingCurrencyPerSourceUnit
            ),
            asOf: container.decode(Date.self, forKey: .asOf),
            source: container.decode(String.self, forKey: .source)
        )
    }
}

public struct StressGoalInput: Codable, Equatable, Sendable {
    public let goal: FinancialGoal
    public let plan: GoalFundingPlan?

    public init(goal: FinancialGoal, plan: GoalFundingPlan?) {
        self.goal = goal
        self.plan = plan
    }
}

public struct MarketShockScope: Codable, Equatable, Sendable {
    public static let maximumIndustryCount = 256

    public let categories: [AssetCategory]
    public let markets: [Market]?
    public let industries: [String]?

    public init(
        categories: [AssetCategory],
        markets: [Market]?,
        industries: [String]?
    ) throws {
        guard categories.count <= AssetCategory.allCases.count,
              (markets?.count ?? 0) <= Market.allCases.count else {
            throw StressTestValidationError.invalidMarketScope
        }
        if let industries,
           industries.count > Self.maximumIndustryCount {
            throw StressTestValidationError.tooManyIndustries(
                maximum: Self.maximumIndustryCount,
                actual: industries.count
            )
        }
        guard !categories.isEmpty,
              Set(categories).count == categories.count else {
            throw StressTestValidationError.invalidMarketScope
        }
        if let markets {
            guard !markets.isEmpty, Set(markets).count == markets.count else {
                throw StressTestValidationError.invalidMarketScope
            }
        }
        let normalizedIndustries = industries?.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let normalizedIndustries {
            guard !normalizedIndustries.isEmpty,
                  normalizedIndustries.allSatisfy({ !$0.isEmpty }),
                  Set(normalizedIndustries).count == normalizedIndustries.count else {
                throw StressTestValidationError.invalidMarketScope
            }
        }

        self.categories = categories.sorted { $0.rawValue < $1.rawValue }
        self.markets = markets?.sorted { $0.rawValue < $1.rawValue }
        self.industries = normalizedIndustries?.sorted()
    }

    private enum CodingKeys: String, CodingKey {
        case categories
        case markets
        case industries
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            categories: stressDecodeBoundedArray(
                AssetCategory.self,
                forKey: .categories,
                from: container,
                maximum: AssetCategory.allCases.count
            ),
            markets: stressDecodeOptionalBoundedArray(
                Market.self,
                forKey: .markets,
                from: container,
                maximum: Market.allCases.count
            ),
            industries: stressDecodeOptionalBoundedArray(
                String.self,
                forKey: .industries,
                from: container,
                maximum: Self.maximumIndustryCount
            )
        )
    }
}

public struct MarketShock: Codable, Equatable, Sendable {
    public let declineRate: Decimal
    public let scope: MarketShockScope

    public init(declineRate: Decimal, scope: MarketShockScope) throws {
        guard stressValidRate(declineRate, upperBound: Decimal(1)) else {
            throw StressTestValidationError.invalidShockRate
        }
        self.declineRate = declineRate
        self.scope = scope
    }

    private enum CodingKeys: String, CodingKey { case declineRate, scope }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            declineRate: container.decode(Decimal.self, forKey: .declineRate),
            scope: container.decode(MarketShockScope.self, forKey: .scope)
        )
    }
}

public struct FXShock: Codable, Equatable, Sendable {
    public let currency: Currency
    public let reportingValueChangeRate: Decimal

    public init(currency: Currency, reportingValueChangeRate: Decimal) throws {
        guard !reportingValueChangeRate.isNaN,
              reportingValueChangeRate >= Decimal(-1),
              reportingValueChangeRate <= Decimal(10) else {
            throw StressTestValidationError.invalidShockRate
        }
        self.currency = currency
        self.reportingValueChangeRate = reportingValueChangeRate
    }

    private enum CodingKeys: String, CodingKey {
        case currency
        case reportingValueChangeRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            currency: container.decode(Currency.self, forKey: .currency),
            reportingValueChangeRate: container.decode(
                Decimal.self,
                forKey: .reportingValueChangeRate
            )
        )
    }
}

public struct IncomeShock: Codable, Equatable, Sendable {
    public let stableIncomeReductionRate: Decimal
    public let variableIncomeReductionRate: Decimal

    public init(
        stableIncomeReductionRate: Decimal,
        variableIncomeReductionRate: Decimal
    ) throws {
        guard stressValidRate(stableIncomeReductionRate, upperBound: Decimal(1)),
              stressValidRate(variableIncomeReductionRate, upperBound: Decimal(1)) else {
            throw StressTestValidationError.invalidShockRate
        }
        self.stableIncomeReductionRate = stableIncomeReductionRate
        self.variableIncomeReductionRate = variableIncomeReductionRate
    }

    private enum CodingKeys: String, CodingKey {
        case stableIncomeReductionRate
        case variableIncomeReductionRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            stableIncomeReductionRate: container.decode(
                Decimal.self,
                forKey: .stableIncomeReductionRate
            ),
            variableIncomeReductionRate: container.decode(
                Decimal.self,
                forKey: .variableIncomeReductionRate
            )
        )
    }
}

public struct ExpenseShock: Codable, Equatable, Sendable {
    public let necessaryFixedIncreaseRate: Decimal
    public let discretionaryFixedIncreaseRate: Decimal
    public let necessaryVariableIncreaseRate: Decimal
    public let discretionaryVariableIncreaseRate: Decimal

    public init(
        necessaryFixedIncreaseRate: Decimal,
        discretionaryFixedIncreaseRate: Decimal,
        necessaryVariableIncreaseRate: Decimal,
        discretionaryVariableIncreaseRate: Decimal
    ) throws {
        let rates = [
            necessaryFixedIncreaseRate,
            discretionaryFixedIncreaseRate,
            necessaryVariableIncreaseRate,
            discretionaryVariableIncreaseRate
        ]
        guard rates.allSatisfy({ stressValidRate($0, upperBound: Decimal(10)) }) else {
            throw StressTestValidationError.invalidShockRate
        }
        self.necessaryFixedIncreaseRate = necessaryFixedIncreaseRate
        self.discretionaryFixedIncreaseRate = discretionaryFixedIncreaseRate
        self.necessaryVariableIncreaseRate = necessaryVariableIncreaseRate
        self.discretionaryVariableIncreaseRate = discretionaryVariableIncreaseRate
    }

    private enum CodingKeys: String, CodingKey {
        case necessaryFixedIncreaseRate
        case discretionaryFixedIncreaseRate
        case necessaryVariableIncreaseRate
        case discretionaryVariableIncreaseRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            necessaryFixedIncreaseRate: container.decode(
                Decimal.self,
                forKey: .necessaryFixedIncreaseRate
            ),
            discretionaryFixedIncreaseRate: container.decode(
                Decimal.self,
                forKey: .discretionaryFixedIncreaseRate
            ),
            necessaryVariableIncreaseRate: container.decode(
                Decimal.self,
                forKey: .necessaryVariableIncreaseRate
            ),
            discretionaryVariableIncreaseRate: container.decode(
                Decimal.self,
                forKey: .discretionaryVariableIncreaseRate
            )
        )
    }
}

public struct InterestRateShock: Codable, Equatable, Sendable {
    public let annualRateDeltaBasisPoints: Int

    public init(annualRateDeltaBasisPoints: Int) throws {
        guard (-10_000...10_000).contains(annualRateDeltaBasisPoints) else {
            throw StressTestValidationError.invalidShockRate
        }
        self.annualRateDeltaBasisPoints = annualRateDeltaBasisPoints
    }

    private enum CodingKeys: String, CodingKey { case annualRateDeltaBasisPoints }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            annualRateDeltaBasisPoints: container.decode(
                Int.self,
                forKey: .annualRateDeltaBasisPoints
            )
        )
    }
}

public struct RealEstateShock: Codable, Equatable, Sendable {
    public let declineRate: Decimal

    public init(declineRate: Decimal) throws {
        guard stressValidRate(declineRate, upperBound: Decimal(1)) else {
            throw StressTestValidationError.invalidShockRate
        }
        self.declineRate = declineRate
    }

    private enum CodingKeys: String, CodingKey { case declineRate }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            declineRate: container.decode(Decimal.self, forKey: .declineRate)
        )
    }
}

public struct StressScenario: Codable, Equatable, Sendable {
    public static let maximumImmediateExpenseCount = 1_000

    public let durationMonths: Int
    public let marketShock: MarketShock?
    public let fxShocks: [FXShock]
    public let incomeShock: IncomeShock?
    public let expenseShock: ExpenseShock?
    public let interestRateShock: InterestRateShock?
    public let realEstateShock: RealEstateShock?
    public let immediateExpenses: [Money]

    public init(
        durationMonths: Int,
        marketShock: MarketShock?,
        fxShocks: [FXShock],
        incomeShock: IncomeShock?,
        expenseShock: ExpenseShock?,
        interestRateShock: InterestRateShock?,
        realEstateShock: RealEstateShock?,
        immediateExpenses: [Money]
    ) throws {
        guard fxShocks.count <= Currency.allCases.count else {
            throw StressTestValidationError.tooManyFXShocks(
                maximum: Currency.allCases.count,
                actual: fxShocks.count
            )
        }
        guard immediateExpenses.count <= Self.maximumImmediateExpenseCount else {
            throw StressTestValidationError.tooManyImmediateExpenses(
                maximum: Self.maximumImmediateExpenseCount,
                actual: immediateExpenses.count
            )
        }
        guard (1...600).contains(durationMonths) else {
            throw StressTestValidationError.invalidScenarioDuration
        }
        let shockCurrencies = fxShocks.map(\.currency)
        guard Set(shockCurrencies).count == shockCurrencies.count else {
            let duplicate = shockCurrencies.first { candidate in
                shockCurrencies.filter { $0 == candidate }.count > 1
            } ?? shockCurrencies[0]
            throw StressTestValidationError.duplicateFXShock(duplicate)
        }
        guard immediateExpenses.allSatisfy({ $0.amount >= .zero }) else {
            throw StressTestValidationError.invalidImmediateExpense
        }

        self.durationMonths = durationMonths
        self.marketShock = marketShock
        self.fxShocks = fxShocks.sorted {
            $0.currency.rawValue < $1.currency.rawValue
        }
        self.incomeShock = incomeShock
        self.expenseShock = expenseShock
        self.interestRateShock = interestRateShock
        self.realEstateShock = realEstateShock
        self.immediateExpenses = immediateExpenses.sorted(by: stressMoneyPrecedes)
    }

    private enum CodingKeys: String, CodingKey {
        case durationMonths
        case marketShock
        case fxShocks
        case incomeShock
        case expenseShock
        case interestRateShock
        case realEstateShock
        case immediateExpenses
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            durationMonths: container.decode(Int.self, forKey: .durationMonths),
            marketShock: container.decodeIfPresent(MarketShock.self, forKey: .marketShock),
            fxShocks: stressDecodeBoundedArray(
                FXShock.self,
                forKey: .fxShocks,
                from: container,
                maximum: Currency.allCases.count
            ),
            incomeShock: container.decodeIfPresent(IncomeShock.self, forKey: .incomeShock),
            expenseShock: container.decodeIfPresent(ExpenseShock.self, forKey: .expenseShock),
            interestRateShock: container.decodeIfPresent(
                InterestRateShock.self,
                forKey: .interestRateShock
            ),
            realEstateShock: container.decodeIfPresent(
                RealEstateShock.self,
                forKey: .realEstateShock
            ),
            immediateExpenses: stressDecodeBoundedArray(
                Money.self,
                forKey: .immediateExpenses,
                from: container,
                maximum: Self.maximumImmediateExpenseCount
            )
        )
    }
}

public struct StressTestInput: Codable, Equatable, Sendable {
    public static let maximumAssetCount = 10_000
    public static let maximumLiabilityCount = 10_000
    public static let maximumGoalCount = AnalysisInputState.maximumGoalCount
    public static let maximumExchangeRateCount = Currency.allCases.count

    public let reportingCurrency: Currency
    public let referenceDate: Date
    public let assets: [StressAssetExposure]
    public let liabilities: [StressLiabilityExposure]
    public let cashFlow: CashFlowProfile?
    public let goals: [StressGoalInput]
    public let fxRates: [StressFXRateEvidence]
    public let scenario: StressScenario

    public init(
        reportingCurrency: Currency,
        referenceDate: Date,
        assets: [StressAssetExposure],
        liabilities: [StressLiabilityExposure],
        cashFlow: CashFlowProfile?,
        goals: [StressGoalInput],
        fxRates: [StressFXRateEvidence],
        scenario: StressScenario
    ) throws {
        guard assets.count <= Self.maximumAssetCount else {
            throw StressTestValidationError.tooManyAssets(
                maximum: Self.maximumAssetCount,
                actual: assets.count
            )
        }
        guard liabilities.count <= Self.maximumLiabilityCount else {
            throw StressTestValidationError.tooManyLiabilities(
                maximum: Self.maximumLiabilityCount,
                actual: liabilities.count
            )
        }
        guard goals.count <= Self.maximumGoalCount else {
            throw StressTestValidationError.tooManyGoals(
                maximum: Self.maximumGoalCount,
                actual: goals.count
            )
        }
        guard fxRates.count <= Self.maximumExchangeRateCount else {
            throw StressTestValidationError.tooManyExchangeRates(
                maximum: Self.maximumExchangeRateCount,
                actual: fxRates.count
            )
        }
        guard BusinessDateValidator.isSupportedUTCInstant(referenceDate) else {
            throw StressTestValidationError.invalidReferenceDate
        }
        try stressRequireUnique(
            assets.map(\.assetID),
            error: { StressTestValidationError.duplicateAssetID($0) }
        )
        try stressRequireUnique(
            liabilities.map(\.liabilityID),
            error: { StressTestValidationError.duplicateLiabilityID($0) }
        )
        try stressRequireUnique(
            goals.map(\.goal.id),
            error: { StressTestValidationError.duplicateGoalID($0) }
        )
        try stressRequireUnique(
            fxRates.map(\.sourceCurrency),
            error: { StressTestValidationError.duplicateExchangeRate($0) }
        )
        guard cashFlow?.currency == nil || cashFlow?.currency == reportingCurrency else {
            throw StressTestValidationError.cashFlowCurrencyMismatch
        }
        if let cashFlow, cashFlow.asOf > referenceDate {
            throw StressTestValidationError.cashFlowAfterReferenceDate
        }
        guard fxRates.allSatisfy({
            $0.reportingCurrency == reportingCurrency
                && $0.sourceCurrency != reportingCurrency
        }) else {
            throw StressTestValidationError.exchangeRateReportingCurrencyMismatch
        }
        guard scenario.fxShocks.allSatisfy({ $0.currency != reportingCurrency }) else {
            throw StressTestValidationError.reportingCurrencyFXShock
        }
        for item in goals {
            if let plan = item.plan {
                guard plan.goalID == item.goal.id else {
                    throw StressTestValidationError.goalPlanMismatch(item.goal.id)
                }
                guard plan.monthlyContribution.currency == item.goal.targetAmount.currency else {
                    throw StressTestValidationError.goalPlanCurrencyMismatch(item.goal.id)
                }
            }
        }

        self.reportingCurrency = reportingCurrency
        self.referenceDate = referenceDate
        self.assets = assets.sorted {
            $0.assetID.uuidString < $1.assetID.uuidString
        }
        self.liabilities = liabilities.sorted {
            $0.liabilityID.uuidString < $1.liabilityID.uuidString
        }
        self.cashFlow = cashFlow
        self.goals = goals.sorted {
            $0.goal.id.uuidString < $1.goal.id.uuidString
        }
        self.fxRates = fxRates.sorted {
            if $0.sourceCurrency != $1.sourceCurrency {
                return $0.sourceCurrency.rawValue < $1.sourceCurrency.rawValue
            }
            if $0.asOf != $1.asOf { return $0.asOf < $1.asOf }
            return $0.source < $1.source
        }
        self.scenario = scenario
    }

    private enum CodingKeys: String, CodingKey {
        case reportingCurrency
        case referenceDate
        case assets
        case liabilities
        case cashFlow
        case goals
        case fxRates
        case scenario
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
            referenceDate: container.decode(Date.self, forKey: .referenceDate),
            assets: stressDecodeBoundedArray(
                StressAssetExposure.self,
                forKey: .assets,
                from: container,
                maximum: Self.maximumAssetCount
            ),
            liabilities: stressDecodeBoundedArray(
                StressLiabilityExposure.self,
                forKey: .liabilities,
                from: container,
                maximum: Self.maximumLiabilityCount
            ),
            cashFlow: container.decodeIfPresent(CashFlowProfile.self, forKey: .cashFlow),
            goals: stressDecodeBoundedArray(
                StressGoalInput.self,
                forKey: .goals,
                from: container,
                maximum: Self.maximumGoalCount
            ),
            fxRates: stressDecodeBoundedArray(
                StressFXRateEvidence.self,
                forKey: .fxRates,
                from: container,
                maximum: Self.maximumExchangeRateCount
            ),
            scenario: container.decode(StressScenario.self, forKey: .scenario)
        )
    }
}

public enum StressUnavailableReason: Error, Codable, Equatable, Sendable {
    case missingAssetValue(UUID)
    case missingValuationDate(UUID)
    case futureValuation(UUID, Date)
    case missingExchangeRate(Currency, Currency)
    case futureExchangeRateEvidence(Currency, Date)
    case missingCashFlow
    case missingDebtTerms(UUID)
    case missingIndustryClassification(UUID)
    case shockedAnnualRateOutOfRange(UUID, Decimal)
    case zeroIncome
    case calculationFailure
}

public enum StressMoneyValue: Codable, Equatable, Sendable {
    case available(Money)
    case unavailable(reason: StressUnavailableReason)

    private enum Kind: String, Codable { case available, unavailable }
    private enum CodingKeys: String, CodingKey { case kind, money, reason }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            self = .available(try container.decode(Money.self, forKey: .money))
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(
                    StressUnavailableReason.self,
                    forKey: .reason
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(money):
            try container.encode(Kind.available, forKey: .kind)
            try container.encode(money, forKey: .money)
        case let .unavailable(reason):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public enum StressRatioValue: Codable, Equatable, Sendable {
    case available(Decimal)
    case unavailable(reason: StressUnavailableReason)

    private enum Kind: String, Codable { case available, unavailable }
    private enum CodingKeys: String, CodingKey { case kind, value, reason }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            let value = try container.decode(Decimal.self, forKey: .value)
            guard !value.isNaN, value >= .zero else {
                throw DecodingError.dataCorruptedError(
                    forKey: .value,
                    in: container,
                    debugDescription: "An available stress ratio must be finite and nonnegative."
                )
            }
            self = .available(value)
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(
                    StressUnavailableReason.self,
                    forKey: .reason
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(value):
            guard !value.isNaN, value >= .zero else {
                throw EncodingError.invalidValue(
                    value,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "An available stress ratio must be finite and nonnegative."
                    )
                )
            }
            try container.encode(Kind.available, forKey: .kind)
            try container.encode(value, forKey: .value)
        case let .unavailable(reason):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public enum StressDurationValue: Codable, Equatable, Sendable {
    case finite(months: Decimal)
    case notDepleting
    case unavailable(reason: StressUnavailableReason)

    private enum Kind: String, Codable { case finite, notDepleting, unavailable }
    private enum CodingKeys: String, CodingKey { case kind, months, reason }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .finite:
            let months = try container.decode(Decimal.self, forKey: .months)
            guard !months.isNaN, months >= .zero else {
                throw DecodingError.dataCorruptedError(
                    forKey: .months,
                    in: container,
                    debugDescription: "A finite stress duration must be nonnegative."
                )
            }
            self = .finite(months: months)
        case .notDepleting:
            self = .notDepleting
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(
                    StressUnavailableReason.self,
                    forKey: .reason
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .finite(months):
            guard !months.isNaN, months >= .zero else {
                throw EncodingError.invalidValue(
                    months,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "A finite stress duration must be nonnegative."
                    )
                )
            }
            try container.encode(Kind.finite, forKey: .kind)
            try container.encode(months, forKey: .months)
        case .notDepleting:
            try container.encode(Kind.notDepleting, forKey: .kind)
        case let .unavailable(reason):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public enum StressBooleanValue: Codable, Equatable, Sendable {
    case available(Bool)
    case unavailable(reason: StressUnavailableReason)

    private enum Kind: String, Codable { case available, unavailable }
    private enum CodingKeys: String, CodingKey { case kind, value, reason }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            self = .available(try container.decode(Bool.self, forKey: .value))
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(
                    StressUnavailableReason.self,
                    forKey: .reason
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(value):
            try container.encode(Kind.available, forKey: .kind)
            try container.encode(value, forKey: .value)
        case let .unavailable(reason):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public struct StressHouseholdMetrics: Codable, Equatable, Sendable {
    public let totalAssets: StressMoneyValue
    public let totalLiabilities: StressMoneyValue
    public let netWorth: StressMoneyValue
    public let liquidAssets: StressMoneyValue
    public let monthlyIncome: StressMoneyValue
    public let necessaryExpenses: StressMoneyValue
    public let lifestyleExpenses: StressMoneyValue
    public let monthlyDebtPayments: StressMoneyValue
    public let debtServicePressure: StressRatioValue

    fileprivate init(
        totalAssets: StressMoneyValue,
        totalLiabilities: StressMoneyValue,
        netWorth: StressMoneyValue,
        liquidAssets: StressMoneyValue,
        monthlyIncome: StressMoneyValue,
        necessaryExpenses: StressMoneyValue,
        lifestyleExpenses: StressMoneyValue,
        monthlyDebtPayments: StressMoneyValue,
        debtServicePressure: StressRatioValue
    ) {
        self.totalAssets = totalAssets
        self.totalLiabilities = totalLiabilities
        self.netWorth = netWorth
        self.liquidAssets = liquidAssets
        self.monthlyIncome = monthlyIncome
        self.necessaryExpenses = necessaryExpenses
        self.lifestyleExpenses = lifestyleExpenses
        self.monthlyDebtPayments = monthlyDebtPayments
        self.debtServicePressure = debtServicePressure
    }
}

public struct StressImpactMetrics: Codable, Equatable, Sendable {
    public let netWorthChange: StressMoneyValue
    public let liquidityChange: StressMoneyValue
    public let immediateLiquidityShortfall: StressMoneyValue
    public let nominalGoalGap: StressMoneyValue
    public let maximumSustainableDuration: StressDurationValue
    public let lifestyleRunway: StressDurationValue
    public let survivesScenarioDuration: StressBooleanValue

    fileprivate init(
        netWorthChange: StressMoneyValue,
        liquidityChange: StressMoneyValue,
        immediateLiquidityShortfall: StressMoneyValue,
        nominalGoalGap: StressMoneyValue,
        maximumSustainableDuration: StressDurationValue,
        lifestyleRunway: StressDurationValue,
        survivesScenarioDuration: StressBooleanValue
    ) {
        self.netWorthChange = netWorthChange
        self.liquidityChange = liquidityChange
        self.immediateLiquidityShortfall = immediateLiquidityShortfall
        self.nominalGoalGap = nominalGoalGap
        self.maximumSustainableDuration = maximumSustainableDuration
        self.lifestyleRunway = lifestyleRunway
        self.survivesScenarioDuration = survivesScenarioDuration
    }
}

public struct StressAssetResult: Codable, Equatable, Sendable {
    public let assetID: UUID
    public let baselineValue: StressMoneyValue
    public let stressedValue: StressMoneyValue

    fileprivate init(
        assetID: UUID,
        baselineValue: StressMoneyValue,
        stressedValue: StressMoneyValue
    ) {
        self.assetID = assetID
        self.baselineValue = baselineValue
        self.stressedValue = stressedValue
    }
}

public struct StressLiabilityResult: Codable, Equatable, Sendable {
    public let liabilityID: UUID
    public let baselineValue: StressMoneyValue
    public let stressedValue: StressMoneyValue

    fileprivate init(
        liabilityID: UUID,
        baselineValue: StressMoneyValue,
        stressedValue: StressMoneyValue
    ) {
        self.liabilityID = liabilityID
        self.baselineValue = baselineValue
        self.stressedValue = stressedValue
    }
}

public struct StressGoalResult: Codable, Equatable, Sendable {
    public let goalID: UUID
    public let nominalGap: StressMoneyValue

    fileprivate init(goalID: UUID, nominalGap: StressMoneyValue) {
        self.goalID = goalID
        self.nominalGap = nominalGap
    }
}

public struct StressDataGap: Codable, Equatable, Sendable {
    public let field: String
    public let reason: StressUnavailableReason

    fileprivate init(field: String, reason: StressUnavailableReason) {
        self.field = field
        self.reason = reason
    }
}

public struct StressTestResult: Codable, Equatable, Sendable {
    public let canonicalInput: StressTestInput
    public let baseline: StressHouseholdMetrics
    public let stressed: StressHouseholdMetrics
    public let impact: StressImpactMetrics
    public let assets: [StressAssetResult]
    public let liabilities: [StressLiabilityResult]
    public let goals: [StressGoalResult]
    public let dataGaps: [StressDataGap]
    public let formulaVersion: String
    public let liquidityPolicyVersion: String
    public let goalGapPolicyVersion: String
    public let debtPaymentPolicyVersion: String

    fileprivate init(
        canonicalInput: StressTestInput,
        baseline: StressHouseholdMetrics,
        stressed: StressHouseholdMetrics,
        impact: StressImpactMetrics,
        assets: [StressAssetResult],
        liabilities: [StressLiabilityResult],
        goals: [StressGoalResult],
        dataGaps: [StressDataGap],
        formulaVersion: String,
        liquidityPolicyVersion: String,
        goalGapPolicyVersion: String,
        debtPaymentPolicyVersion: String
    ) {
        self.canonicalInput = canonicalInput
        self.baseline = baseline
        self.stressed = stressed
        self.impact = impact
        self.assets = assets
        self.liabilities = liabilities
        self.goals = goals
        self.dataGaps = dataGaps
        self.formulaVersion = formulaVersion
        self.liquidityPolicyVersion = liquidityPolicyVersion
        self.goalGapPolicyVersion = goalGapPolicyVersion
        self.debtPaymentPolicyVersion = debtPaymentPolicyVersion
    }

    private enum CodingKeys: String, CodingKey {
        case canonicalInput
        case baseline
        case stressed
        case impact
        case assets
        case liabilities
        case goals
        case dataGaps
        case formulaVersion
        case liquidityPolicyVersion
        case goalGapPolicyVersion
        case debtPaymentPolicyVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let canonicalInput = try container.decode(
            StressTestInput.self,
            forKey: .canonicalInput
        )
        let maximumDataGapCount = 25
            + 2 * canonicalInput.assets.count
            + 2 * canonicalInput.liabilities.count
            + canonicalInput.goals.count
        let encoded = Self(
            canonicalInput: canonicalInput,
            baseline: try container.decode(
                StressHouseholdMetrics.self,
                forKey: .baseline
            ),
            stressed: try container.decode(
                StressHouseholdMetrics.self,
                forKey: .stressed
            ),
            impact: try container.decode(StressImpactMetrics.self, forKey: .impact),
            assets: try stressDecodeBoundedArray(
                StressAssetResult.self,
                forKey: .assets,
                from: container,
                maximum: canonicalInput.assets.count
            ),
            liabilities: try stressDecodeBoundedArray(
                StressLiabilityResult.self,
                forKey: .liabilities,
                from: container,
                maximum: canonicalInput.liabilities.count
            ),
            goals: try stressDecodeBoundedArray(
                StressGoalResult.self,
                forKey: .goals,
                from: container,
                maximum: canonicalInput.goals.count
            ),
            dataGaps: try stressDecodeBoundedArray(
                StressDataGap.self,
                forKey: .dataGaps,
                from: container,
                maximum: maximumDataGapCount
            ),
            formulaVersion: try container.decode(String.self, forKey: .formulaVersion),
            liquidityPolicyVersion: try container.decode(
                String.self,
                forKey: .liquidityPolicyVersion
            ),
            goalGapPolicyVersion: try container.decode(
                String.self,
                forKey: .goalGapPolicyVersion
            ),
            debtPaymentPolicyVersion: try container.decode(
                String.self,
                forKey: .debtPaymentPolicyVersion
            )
        )
        let derived = StressTestEngine().analyze(encoded.canonicalInput)
        guard encoded == derived else {
            throw DecodingError.dataCorruptedError(
                forKey: .stressed,
                in: container,
                debugDescription: "The encoded stress-test result does not match its evidence."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let derived = StressTestEngine().analyze(canonicalInput)
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A stress-test result must match its input evidence."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(canonicalInput, forKey: .canonicalInput)
        try container.encode(baseline, forKey: .baseline)
        try container.encode(stressed, forKey: .stressed)
        try container.encode(impact, forKey: .impact)
        try container.encode(assets, forKey: .assets)
        try container.encode(liabilities, forKey: .liabilities)
        try container.encode(goals, forKey: .goals)
        try container.encode(dataGaps, forKey: .dataGaps)
        try container.encode(formulaVersion, forKey: .formulaVersion)
        try container.encode(liquidityPolicyVersion, forKey: .liquidityPolicyVersion)
        try container.encode(goalGapPolicyVersion, forKey: .goalGapPolicyVersion)
        try container.encode(debtPaymentPolicyVersion, forKey: .debtPaymentPolicyVersion)
    }
}

public struct StressTestEngine: Sendable {
    public static let formulaVersion = "stress-test-v1"
    public static let liquidityPolicyVersion = "high-liquidity-only-v1"
    public static let goalGapPolicyVersion =
        "declared-prepared-amount-nominal-v1"
    public static let debtPaymentPolicyVersion =
        "contractual-plus-annuity-delta-v1"

    public init() {}

    public func analyze(_ input: StressTestInput) -> StressTestResult {
        var assetResults = input.assets.map { assetResult($0, input: input) }
        let baselineTotalAssets = stressSum(
            assetResults.map(\.baselineValue),
            currency: input.reportingCurrency
        )
        let baselineLiquidAssets = stressSum(
            zip(input.assets, assetResults).compactMap { exposure, result in
                exposure.liquidity == .high ? result.baselineValue : nil
            },
            currency: input.reportingCurrency
        )
        let stressedLiquidBeforeExpense = stressSum(
            zip(input.assets, assetResults).compactMap { exposure, result in
                exposure.liquidity == .high ? result.stressedValue : nil
            },
            currency: input.reportingCurrency
        )
        let immediateExpense = stressSum(
            input.scenario.immediateExpenses.map {
                convert($0, input: input, applyFXShock: true)
            },
            currency: input.reportingCurrency
        )
        let settlement = settleImmediateExpense(
            immediateExpense,
            liquidAssets: stressedLiquidBeforeExpense,
            currency: input.reportingCurrency
        )
        assetResults = applyImmediateExpense(
            settlement.paid,
            to: assetResults,
            exposures: input.assets,
            currency: input.reportingCurrency
        )

        let stressedTotalAssets = stressSum(
            assetResults.map(\.stressedValue),
            currency: input.reportingCurrency
        )
        let stressedLiquidAssets = stressSum(
            zip(input.assets, assetResults).compactMap { exposure, result in
                exposure.liquidity == .high ? result.stressedValue : nil
            },
            currency: input.reportingCurrency
        )

        let liabilityResults = input.liabilities.map {
            liabilityResult($0, input: input)
        }
        let baselineTotalLiabilities = stressSum(
            liabilityResults.map(\.baselineValue),
            currency: input.reportingCurrency
        )
        let stressedContractualLiabilities = stressSum(
            liabilityResults.map(\.stressedValue),
            currency: input.reportingCurrency
        )
        let stressedTotalLiabilities = stressAdd(
            stressedContractualLiabilities,
            settlement.shortfall
        )

        let baselineCashFlow = cashFlowMetrics(input: input, stressed: false)
        let stressedCashFlow = cashFlowMetrics(input: input, stressed: true)
        let baselineNetWorth = stressSubtract(
            baselineTotalAssets,
            baselineTotalLiabilities
        )
        let stressedNetWorth = stressSubtract(
            stressedTotalAssets,
            stressedTotalLiabilities
        )

        let baseline = StressHouseholdMetrics(
            totalAssets: baselineTotalAssets,
            totalLiabilities: baselineTotalLiabilities,
            netWorth: baselineNetWorth,
            liquidAssets: baselineLiquidAssets,
            monthlyIncome: baselineCashFlow.monthlyIncome,
            necessaryExpenses: baselineCashFlow.necessaryExpenses,
            lifestyleExpenses: baselineCashFlow.lifestyleExpenses,
            monthlyDebtPayments: baselineCashFlow.monthlyDebtPayments,
            debtServicePressure: baselineCashFlow.debtServicePressure
        )
        let stressed = StressHouseholdMetrics(
            totalAssets: stressedTotalAssets,
            totalLiabilities: stressedTotalLiabilities,
            netWorth: stressedNetWorth,
            liquidAssets: stressedLiquidAssets,
            monthlyIncome: stressedCashFlow.monthlyIncome,
            necessaryExpenses: stressedCashFlow.necessaryExpenses,
            lifestyleExpenses: stressedCashFlow.lifestyleExpenses,
            monthlyDebtPayments: stressedCashFlow.monthlyDebtPayments,
            debtServicePressure: stressedCashFlow.debtServicePressure
        )

        let goalResults = input.goals.map { goalResult($0, input: input) }
        let nominalGoalGap = stressSum(
            goalResults.map(\.nominalGap),
            currency: input.reportingCurrency
        )
        let maximumSustainableDuration = stressRunway(
            liquidAssets: stressedLiquidAssets,
            expenses: stressedCashFlow.necessaryExpenses,
            income: stressedCashFlow.monthlyIncome
        )
        let lifestyleRunway = stressRunway(
            liquidAssets: stressedLiquidAssets,
            expenses: stressedCashFlow.lifestyleExpenses,
            income: stressedCashFlow.monthlyIncome
        )
        let impact = StressImpactMetrics(
            netWorthChange: stressSubtract(stressedNetWorth, baselineNetWorth),
            liquidityChange: stressSubtract(
                stressedLiquidAssets,
                baselineLiquidAssets
            ),
            immediateLiquidityShortfall: settlement.shortfall,
            nominalGoalGap: nominalGoalGap,
            maximumSustainableDuration: maximumSustainableDuration,
            lifestyleRunway: lifestyleRunway,
            survivesScenarioDuration: stressSurvival(
                maximumSustainableDuration,
                scenarioMonths: input.scenario.durationMonths
            )
        )
        let dataGaps = collectDataGaps(
            baseline: baseline,
            stressed: stressed,
            impact: impact,
            assets: assetResults,
            liabilities: liabilityResults,
            goals: goalResults
        )

        return StressTestResult(
            canonicalInput: input,
            baseline: baseline,
            stressed: stressed,
            impact: impact,
            assets: assetResults,
            liabilities: liabilityResults,
            goals: goalResults,
            dataGaps: dataGaps,
            formulaVersion: Self.formulaVersion,
            liquidityPolicyVersion: Self.liquidityPolicyVersion,
            goalGapPolicyVersion: Self.goalGapPolicyVersion,
            debtPaymentPolicyVersion: Self.debtPaymentPolicyVersion
        )
    }

    private func assetResult(
        _ asset: StressAssetExposure,
        input: StressTestInput
    ) -> StressAssetResult {
        guard let currentValue = asset.currentValue else {
            let value = StressMoneyValue.unavailable(
                reason: .missingAssetValue(asset.assetID)
            )
            return StressAssetResult(
                assetID: asset.assetID,
                baselineValue: value,
                stressedValue: value
            )
        }
        guard let valuationAsOf = asset.valuationAsOf else {
            let value = StressMoneyValue.unavailable(
                reason: .missingValuationDate(asset.assetID)
            )
            return StressAssetResult(
                assetID: asset.assetID,
                baselineValue: value,
                stressedValue: value
            )
        }
        guard valuationAsOf <= input.referenceDate else {
            let value = StressMoneyValue.unavailable(
                reason: .futureValuation(asset.assetID, valuationAsOf)
            )
            return StressAssetResult(
                assetID: asset.assetID,
                baselineValue: value,
                stressedValue: value
            )
        }

        let baseline = convert(currentValue, input: input, applyFXShock: false)
        let stressed: StressMoneyValue
        switch conversionRate(
            for: currentValue.currency,
            input: input,
            applyFXShock: true
        ) {
        case let .failure(reason):
            stressed = .unavailable(reason: reason)
        case let .success(rate):
            do {
                var factor = rate
                if let shock = input.scenario.marketShock {
                    switch marketShock(shock, appliesTo: asset) {
                    case let .failure(reason):
                        return StressAssetResult(
                            assetID: asset.assetID,
                            baselineValue: baseline,
                            stressedValue: .unavailable(reason: reason)
                        )
                    case .success(false):
                        break
                    case .success(true):
                        factor = try stressMultiply(
                            factor,
                            try stressSubtractDecimal(
                                Decimal(1),
                                shock.declineRate
                            )
                        )
                    }
                }
                if asset.category == .realEstate,
                   let shock = input.scenario.realEstateShock {
                    factor = try stressMultiply(
                        factor,
                        try stressSubtractDecimal(Decimal(1), shock.declineRate)
                    )
                }
                let amount = try stressMultiply(currentValue.amount, factor)
                stressed = .available(
                    try Money(amount, currency: input.reportingCurrency)
                )
            } catch {
                stressed = .unavailable(reason: .calculationFailure)
            }
        }
        return StressAssetResult(
            assetID: asset.assetID,
            baselineValue: baseline,
            stressedValue: stressed
        )
    }

    private func liabilityResult(
        _ liability: StressLiabilityExposure,
        input: StressTestInput
    ) -> StressLiabilityResult {
        StressLiabilityResult(
            liabilityID: liability.liabilityID,
            baselineValue: convert(
                liability.balance,
                input: input,
                applyFXShock: false
            ),
            stressedValue: convert(
                liability.balance,
                input: input,
                applyFXShock: true
            )
        )
    }

    private func goalResult(
        _ item: StressGoalInput,
        input: StressTestInput
    ) -> StressGoalResult {
        guard !item.goal.isArchived else {
            return StressGoalResult(
                goalID: item.goal.id,
                nominalGap: .available(.zero(currency: input.reportingCurrency))
            )
        }
        do {
            let localGap: Money
            if item.goal.preparedAmount.amount >= item.goal.targetAmount.amount {
                localGap = .zero(currency: item.goal.targetAmount.currency)
            } else {
                localGap = try item.goal.targetAmount.subtracting(
                    item.goal.preparedAmount
                )
            }
            return StressGoalResult(
                goalID: item.goal.id,
                nominalGap: convert(
                    localGap,
                    input: input,
                    applyFXShock: false
                )
            )
        } catch {
            return StressGoalResult(
                goalID: item.goal.id,
                nominalGap: .unavailable(reason: .calculationFailure)
            )
        }
    }

    private func cashFlowMetrics(
        input: StressTestInput,
        stressed: Bool
    ) -> StressCashFlowMetrics {
        guard let cashFlow = input.cashFlow else {
            let missing = StressMoneyValue.unavailable(reason: .missingCashFlow)
            return StressCashFlowMetrics(
                monthlyIncome: missing,
                necessaryExpenses: missing,
                lifestyleExpenses: missing,
                monthlyDebtPayments: missing,
                debtServicePressure: .unavailable(reason: .missingCashFlow)
            )
        }

        let stableIncome: StressMoneyValue
        let variableIncome: StressMoneyValue
        let necessaryFixed: StressMoneyValue
        let discretionaryFixed: StressMoneyValue
        let necessaryVariable: StressMoneyValue
        let discretionaryVariable: StressMoneyValue
        let debtPayments: StressMoneyValue

        if stressed {
            let incomeShock = input.scenario.incomeShock
            let expenseShock = input.scenario.expenseShock
            stableIncome = stressScale(
                cashFlow.stableMonthlyIncome,
                by: Decimal(1) - (incomeShock?.stableIncomeReductionRate ?? .zero)
            )
            variableIncome = stressScale(
                cashFlow.variableMonthlyIncome,
                by: Decimal(1) - (incomeShock?.variableIncomeReductionRate ?? .zero)
            )
            necessaryFixed = stressScale(
                cashFlow.necessaryFixedMonthlyExpenses,
                by: Decimal(1) + (expenseShock?.necessaryFixedIncreaseRate ?? .zero)
            )
            discretionaryFixed = stressScale(
                cashFlow.discretionaryFixedMonthlyExpenses,
                by: Decimal(1) + (expenseShock?.discretionaryFixedIncreaseRate ?? .zero)
            )
            necessaryVariable = stressScale(
                cashFlow.necessaryVariableMonthlyExpenses,
                by: Decimal(1) + (expenseShock?.necessaryVariableIncreaseRate ?? .zero)
            )
            discretionaryVariable = stressScale(
                cashFlow.discretionaryVariableMonthlyExpenses,
                by: Decimal(1) + (expenseShock?.discretionaryVariableIncreaseRate ?? .zero)
            )
            debtPayments = stressedDebtPayments(input: input, cashFlow: cashFlow)
        } else {
            stableIncome = .available(cashFlow.stableMonthlyIncome)
            variableIncome = .available(cashFlow.variableMonthlyIncome)
            necessaryFixed = .available(cashFlow.necessaryFixedMonthlyExpenses)
            discretionaryFixed = .available(cashFlow.discretionaryFixedMonthlyExpenses)
            necessaryVariable = .available(cashFlow.necessaryVariableMonthlyExpenses)
            discretionaryVariable = .available(
                cashFlow.discretionaryVariableMonthlyExpenses
            )
            debtPayments = .available(cashFlow.monthlyDebtPayments)
        }

        let monthlyIncome = stressSum(
            [stableIncome, variableIncome],
            currency: input.reportingCurrency
        )
        let necessaryExpenses = stressSum(
            [necessaryFixed, necessaryVariable, debtPayments],
            currency: input.reportingCurrency
        )
        let lifestyleExpenses = stressSum(
            [
                necessaryFixed,
                discretionaryFixed,
                necessaryVariable,
                discretionaryVariable,
                debtPayments
            ],
            currency: input.reportingCurrency
        )
        return StressCashFlowMetrics(
            monthlyIncome: monthlyIncome,
            necessaryExpenses: necessaryExpenses,
            lifestyleExpenses: lifestyleExpenses,
            monthlyDebtPayments: debtPayments,
            debtServicePressure: stressDebtPressure(
                debtPayments: debtPayments,
                income: monthlyIncome
            )
        )
    }

    private func stressedDebtPayments(
        input: StressTestInput,
        cashFlow: CashFlowProfile
    ) -> StressMoneyValue {
        guard let shock = input.scenario.interestRateShock,
              shock.annualRateDeltaBasisPoints != 0 else {
            return .available(cashFlow.monthlyDebtPayments)
        }

        var payment = cashFlow.monthlyDebtPayments
        for liability in input.liabilities where liability.balance.amount > .zero {
            guard let behavior = liability.rateBehavior else {
                return .unavailable(
                    reason: .missingDebtTerms(liability.liabilityID)
                )
            }
            switch behavior {
            case .fixed:
                continue
            case let .floatingFullyAmortizing(remainingPayments):
                guard liability.contractualMonthlyPayment != nil else {
                    return .unavailable(
                        reason: .missingDebtTerms(liability.liabilityID)
                    )
                }
                do {
                    let basisPointDelta = try stressDivide(
                        Decimal(shock.annualRateDeltaBasisPoints),
                        Decimal(10_000)
                    )
                    let adjustedAnnualRate = try stressAddDecimal(
                        liability.currentAnnualInterestRate,
                        basisPointDelta
                    )
                    guard adjustedAnnualRate >= .zero,
                          adjustedAnnualRate <= Decimal(1) else {
                        return .unavailable(
                            reason: .shockedAnnualRateOutOfRange(
                                liability.liabilityID,
                                adjustedAnnualRate
                            )
                        )
                    }
                    let currentLocalPayment = try stressAnnuityPayment(
                        principal: liability.balance.amount,
                        annualRate: liability.currentAnnualInterestRate,
                        remainingPayments: remainingPayments
                    )
                    let adjustedLocalPayment = try stressAnnuityPayment(
                        principal: liability.balance.amount,
                        annualRate: adjustedAnnualRate,
                        remainingPayments: remainingPayments
                    )
                    let localDelta = try stressSubtractDecimal(
                        adjustedLocalPayment,
                        currentLocalPayment
                    )
                    let convertedDelta = try convertedDecimal(
                        localDelta,
                        currency: liability.balance.currency,
                        input: input,
                        applyFXShock: false
                    )
                    let nextAmount = try stressAddDecimal(
                        payment.amount,
                        convertedDelta
                    )
                    guard nextAmount >= .zero else {
                        return .unavailable(reason: .calculationFailure)
                    }
                    payment = try Money(
                        nextAmount,
                        currency: input.reportingCurrency
                    )
                } catch let reason as StressUnavailableReason {
                    return .unavailable(reason: reason)
                } catch {
                    return .unavailable(reason: .calculationFailure)
                }
            }
        }
        return .available(payment)
    }

    private func convert(
        _ money: Money,
        input: StressTestInput,
        applyFXShock: Bool
    ) -> StressMoneyValue {
        do {
            return .available(
                try Money(
                    convertedDecimal(
                        money.amount,
                        currency: money.currency,
                        input: input,
                        applyFXShock: applyFXShock
                    ),
                    currency: input.reportingCurrency
                )
            )
        } catch let reason as StressUnavailableReason {
            return .unavailable(reason: reason)
        } catch {
            return .unavailable(reason: .calculationFailure)
        }
    }

    private func convertedDecimal(
        _ amount: Decimal,
        currency: Currency,
        input: StressTestInput,
        applyFXShock: Bool
    ) throws -> Decimal {
        switch conversionRate(
            for: currency,
            input: input,
            applyFXShock: applyFXShock
        ) {
        case let .success(rate):
            return try stressMultiply(amount, rate)
        case let .failure(reason):
            throw reason
        }
    }

    private func conversionRate(
        for currency: Currency,
        input: StressTestInput,
        applyFXShock: Bool
    ) -> Result<Decimal, StressUnavailableReason> {
        guard currency != input.reportingCurrency else {
            return .success(Decimal(1))
        }
        guard let evidence = input.fxRates.first(where: {
            $0.sourceCurrency == currency
                && $0.reportingCurrency == input.reportingCurrency
        }) else {
            return .failure(
                .missingExchangeRate(currency, input.reportingCurrency)
            )
        }
        guard evidence.asOf <= input.referenceDate else {
            return .failure(
                .futureExchangeRateEvidence(currency, evidence.asOf)
            )
        }
        guard applyFXShock,
              let shock = input.scenario.fxShocks.first(where: {
                  $0.currency == currency
              }) else {
            return .success(evidence.reportingCurrencyPerSourceUnit)
        }
        do {
            return .success(
                try stressMultiply(
                    evidence.reportingCurrencyPerSourceUnit,
                    try stressAddDecimal(
                        Decimal(1),
                        shock.reportingValueChangeRate
                    )
                )
            )
        } catch {
            return .failure(.calculationFailure)
        }
    }

    private func marketShock(
        _ shock: MarketShock,
        appliesTo asset: StressAssetExposure
    ) -> Result<Bool, StressUnavailableReason> {
        guard shock.scope.categories.contains(asset.category) else {
            return .success(false)
        }
        if let markets = shock.scope.markets,
           !markets.contains(asset.market) {
            return .success(false)
        }
        if let industries = shock.scope.industries {
            guard let industry = asset.industry else {
                return .failure(.missingIndustryClassification(asset.assetID))
            }
            return .success(industries.contains(industry))
        }
        return .success(true)
    }

    private func settleImmediateExpense(
        _ expense: StressMoneyValue,
        liquidAssets: StressMoneyValue,
        currency: Currency
    ) -> StressExpenseSettlement {
        switch expense {
        case let .unavailable(reason):
            let unavailable = StressMoneyValue.unavailable(reason: reason)
            return StressExpenseSettlement(
                paid: unavailable,
                shortfall: unavailable
            )
        case let .available(expenseMoney):
            if expenseMoney.amount == .zero {
                let zero = StressMoneyValue.available(.zero(currency: currency))
                return StressExpenseSettlement(paid: zero, shortfall: zero)
            }
            switch liquidAssets {
            case let .unavailable(reason):
                let unavailable = StressMoneyValue.unavailable(reason: reason)
                return StressExpenseSettlement(
                    paid: unavailable,
                    shortfall: unavailable
                )
            case let .available(liquidMoney):
                do {
                    let paidAmount = min(expenseMoney.amount, liquidMoney.amount)
                    let shortfallAmount = try stressSubtractDecimal(
                        expenseMoney.amount,
                        paidAmount
                    )
                    return StressExpenseSettlement(
                        paid: .available(try Money(paidAmount, currency: currency)),
                        shortfall: .available(
                            try Money(shortfallAmount, currency: currency)
                        )
                    )
                } catch {
                    let unavailable = StressMoneyValue.unavailable(
                        reason: .calculationFailure
                    )
                    return StressExpenseSettlement(
                        paid: unavailable,
                        shortfall: unavailable
                    )
                }
            }
        }
    }

    private func applyImmediateExpense(
        _ paid: StressMoneyValue,
        to results: [StressAssetResult],
        exposures: [StressAssetExposure],
        currency: Currency
    ) -> [StressAssetResult] {
        var updated = results
        switch paid {
        case let .unavailable(reason):
            for index in updated.indices where exposures[index].liquidity == .high {
                updated[index] = StressAssetResult(
                    assetID: updated[index].assetID,
                    baselineValue: updated[index].baselineValue,
                    stressedValue: .unavailable(reason: reason)
                )
            }
        case let .available(paidMoney):
            var remaining = paidMoney.amount
            for index in updated.indices
                where exposures[index].liquidity == .high && remaining > .zero {
                guard case let .available(current) = updated[index].stressedValue else {
                    continue
                }
                do {
                    let deduction = min(current.amount, remaining)
                    let nextAmount = try stressSubtractDecimal(
                        current.amount,
                        deduction
                    )
                    remaining = try stressSubtractDecimal(remaining, deduction)
                    updated[index] = StressAssetResult(
                        assetID: updated[index].assetID,
                        baselineValue: updated[index].baselineValue,
                        stressedValue: .available(
                            try Money(nextAmount, currency: currency)
                        )
                    )
                } catch {
                    updated[index] = StressAssetResult(
                        assetID: updated[index].assetID,
                        baselineValue: updated[index].baselineValue,
                        stressedValue: .unavailable(reason: .calculationFailure)
                    )
                }
            }
        }
        return updated
    }

    private func collectDataGaps(
        baseline: StressHouseholdMetrics,
        stressed: StressHouseholdMetrics,
        impact: StressImpactMetrics,
        assets: [StressAssetResult],
        liabilities: [StressLiabilityResult],
        goals: [StressGoalResult]
    ) -> [StressDataGap] {
        var gaps: [StressDataGap] = []
        stressAppendGap("baseline.totalAssets", baseline.totalAssets, to: &gaps)
        stressAppendGap("baseline.totalLiabilities", baseline.totalLiabilities, to: &gaps)
        stressAppendGap("baseline.netWorth", baseline.netWorth, to: &gaps)
        stressAppendGap("baseline.liquidAssets", baseline.liquidAssets, to: &gaps)
        stressAppendGap("baseline.monthlyIncome", baseline.monthlyIncome, to: &gaps)
        stressAppendGap("baseline.necessaryExpenses", baseline.necessaryExpenses, to: &gaps)
        stressAppendGap("baseline.lifestyleExpenses", baseline.lifestyleExpenses, to: &gaps)
        stressAppendGap("baseline.monthlyDebtPayments", baseline.monthlyDebtPayments, to: &gaps)
        stressAppendGap("baseline.debtServicePressure", baseline.debtServicePressure, to: &gaps)
        stressAppendGap("stressed.totalAssets", stressed.totalAssets, to: &gaps)
        stressAppendGap("stressed.totalLiabilities", stressed.totalLiabilities, to: &gaps)
        stressAppendGap("stressed.netWorth", stressed.netWorth, to: &gaps)
        stressAppendGap("stressed.liquidAssets", stressed.liquidAssets, to: &gaps)
        stressAppendGap("stressed.monthlyIncome", stressed.monthlyIncome, to: &gaps)
        stressAppendGap("stressed.necessaryExpenses", stressed.necessaryExpenses, to: &gaps)
        stressAppendGap("stressed.lifestyleExpenses", stressed.lifestyleExpenses, to: &gaps)
        stressAppendGap("stressed.monthlyDebtPayments", stressed.monthlyDebtPayments, to: &gaps)
        stressAppendGap("stressed.debtServicePressure", stressed.debtServicePressure, to: &gaps)
        stressAppendGap("impact.netWorthChange", impact.netWorthChange, to: &gaps)
        stressAppendGap("impact.liquidityChange", impact.liquidityChange, to: &gaps)
        stressAppendGap(
            "impact.immediateLiquidityShortfall",
            impact.immediateLiquidityShortfall,
            to: &gaps
        )
        stressAppendGap("impact.nominalGoalGap", impact.nominalGoalGap, to: &gaps)
        stressAppendGap(
            "impact.maximumSustainableDuration",
            impact.maximumSustainableDuration,
            to: &gaps
        )
        stressAppendGap("impact.lifestyleRunway", impact.lifestyleRunway, to: &gaps)
        stressAppendGap(
            "impact.survivesScenarioDuration",
            impact.survivesScenarioDuration,
            to: &gaps
        )
        for asset in assets {
            stressAppendGap(
                "assets.\(asset.assetID.uuidString).baselineValue",
                asset.baselineValue,
                to: &gaps
            )
            stressAppendGap(
                "assets.\(asset.assetID.uuidString).stressedValue",
                asset.stressedValue,
                to: &gaps
            )
        }
        for liability in liabilities {
            stressAppendGap(
                "liabilities.\(liability.liabilityID.uuidString).baselineValue",
                liability.baselineValue,
                to: &gaps
            )
            stressAppendGap(
                "liabilities.\(liability.liabilityID.uuidString).stressedValue",
                liability.stressedValue,
                to: &gaps
            )
        }
        for goal in goals {
            stressAppendGap(
                "goals.\(goal.goalID.uuidString).nominalGap",
                goal.nominalGap,
                to: &gaps
            )
        }
        return gaps.sorted {
            if $0.field != $1.field { return $0.field < $1.field }
            return stressReasonKey($0.reason) < stressReasonKey($1.reason)
        }
    }
}

private struct StressCashFlowMetrics {
    let monthlyIncome: StressMoneyValue
    let necessaryExpenses: StressMoneyValue
    let lifestyleExpenses: StressMoneyValue
    let monthlyDebtPayments: StressMoneyValue
    let debtServicePressure: StressRatioValue
}

private struct StressExpenseSettlement {
    let paid: StressMoneyValue
    let shortfall: StressMoneyValue
}

private func stressValidRate(_ value: Decimal, upperBound: Decimal) -> Bool {
    !value.isNaN && value >= .zero && value <= upperBound
}

private func stressDecodeBoundedArray<Element: Decodable, Key: CodingKey>(
    _ type: Element.Type,
    forKey key: Key,
    from container: KeyedDecodingContainer<Key>,
    maximum: Int
) throws -> [Element] {
    let nestedDecoder = try container.superDecoder(forKey: key)
    var nested = try nestedDecoder.unkeyedContainer()
    if let count = nested.count, count > maximum {
        throw DecodingError.dataCorrupted(
            DecodingError.Context(
                codingPath: nestedDecoder.codingPath,
                debugDescription: "Collection exceeds its maximum of \(maximum) items."
            )
        )
    }

    var result: [Element] = []
    result.reserveCapacity(min(nested.count ?? 0, maximum))
    while !nested.isAtEnd {
        guard result.count < maximum else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: nestedDecoder.codingPath,
                    debugDescription: "Collection exceeds its maximum of \(maximum) items."
                )
            )
        }
        result.append(try nested.decode(type))
    }
    return result
}

private func stressDecodeOptionalBoundedArray<
    Element: Decodable,
    Key: CodingKey
>(
    _ type: Element.Type,
    forKey key: Key,
    from container: KeyedDecodingContainer<Key>,
    maximum: Int
) throws -> [Element]? {
    guard container.contains(key) else { return nil }
    if try container.decodeNil(forKey: key) { return nil }
    return try stressDecodeBoundedArray(
        type,
        forKey: key,
        from: container,
        maximum: maximum
    )
}

private func stressMoneyPrecedes(_ lhs: Money, _ rhs: Money) -> Bool {
    if lhs.currency != rhs.currency {
        return lhs.currency.rawValue < rhs.currency.rawValue
    }
    return lhs.amount < rhs.amount
}

private func stressRequireUnique<Value: Hashable>(
    _ values: [Value],
    error: (Value) -> StressTestValidationError
) throws {
    var seen = Set<Value>()
    for value in values where !seen.insert(value).inserted {
        throw error(value)
    }
}

private func stressSum(
    _ values: [StressMoneyValue],
    currency: Currency
) -> StressMoneyValue {
    var total = Money.zero(currency: currency)
    for value in values {
        switch value {
        case let .unavailable(reason):
            return .unavailable(reason: reason)
        case let .available(money):
            guard money.currency == currency else {
                return .unavailable(reason: .calculationFailure)
            }
            do {
                total = try total.adding(money)
            } catch {
                return .unavailable(reason: .calculationFailure)
            }
        }
    }
    return .available(total)
}

private func stressAdd(
    _ lhs: StressMoneyValue,
    _ rhs: StressMoneyValue
) -> StressMoneyValue {
    switch lhs {
    case let .unavailable(reason):
        return .unavailable(reason: reason)
    case let .available(lhsMoney):
        switch rhs {
        case let .unavailable(reason):
            return .unavailable(reason: reason)
        case let .available(rhsMoney):
            do {
                return .available(try lhsMoney.adding(rhsMoney))
            } catch {
                return .unavailable(reason: .calculationFailure)
            }
        }
    }
}

private func stressSubtract(
    _ lhs: StressMoneyValue,
    _ rhs: StressMoneyValue
) -> StressMoneyValue {
    switch lhs {
    case let .unavailable(reason):
        return .unavailable(reason: reason)
    case let .available(lhsMoney):
        switch rhs {
        case let .unavailable(reason):
            return .unavailable(reason: reason)
        case let .available(rhsMoney):
            do {
                return .available(try lhsMoney.subtracting(rhsMoney))
            } catch {
                return .unavailable(reason: .calculationFailure)
            }
        }
    }
}

private func stressScale(_ money: Money, by factor: Decimal) -> StressMoneyValue {
    guard !factor.isNaN, factor >= .zero else {
        return .unavailable(reason: .calculationFailure)
    }
    do {
        return .available(
            try Money(
                stressMultiply(money.amount, factor),
                currency: money.currency
            )
        )
    } catch {
        return .unavailable(reason: .calculationFailure)
    }
}

private func stressDebtPressure(
    debtPayments: StressMoneyValue,
    income: StressMoneyValue
) -> StressRatioValue {
    switch debtPayments {
    case let .unavailable(reason):
        return .unavailable(reason: reason)
    case let .available(debt):
        switch income {
        case let .unavailable(reason):
            return .unavailable(reason: reason)
        case let .available(incomeMoney):
            guard debt.currency == incomeMoney.currency else {
                return .unavailable(reason: .calculationFailure)
            }
            guard incomeMoney.amount != .zero else {
                return .unavailable(reason: .zeroIncome)
            }
            do {
                return .available(
                    try stressDivide(debt.amount, incomeMoney.amount)
                )
            } catch {
                return .unavailable(reason: .calculationFailure)
            }
        }
    }
}

private func stressRunway(
    liquidAssets: StressMoneyValue,
    expenses: StressMoneyValue,
    income: StressMoneyValue
) -> StressDurationValue {
    switch liquidAssets {
    case let .unavailable(reason):
        return .unavailable(reason: reason)
    case let .available(liquid):
        switch expenses {
        case let .unavailable(reason):
            return .unavailable(reason: reason)
        case let .available(expenseMoney):
            switch income {
            case let .unavailable(reason):
                return .unavailable(reason: reason)
            case let .available(incomeMoney):
                guard liquid.currency == expenseMoney.currency,
                      expenseMoney.currency == incomeMoney.currency else {
                    return .unavailable(reason: .calculationFailure)
                }
                do {
                    let deficit = try stressSubtractDecimal(
                        expenseMoney.amount,
                        incomeMoney.amount
                    )
                    guard deficit > .zero else { return .notDepleting }
                    return .finite(
                        months: try stressDivide(liquid.amount, deficit)
                    )
                } catch {
                    return .unavailable(reason: .calculationFailure)
                }
            }
        }
    }
}

private func stressSurvival(
    _ duration: StressDurationValue,
    scenarioMonths: Int
) -> StressBooleanValue {
    switch duration {
    case .notDepleting:
        return .available(true)
    case let .finite(months):
        return .available(months >= Decimal(scenarioMonths))
    case let .unavailable(reason):
        return .unavailable(reason: reason)
    }
}

private func stressAppendGap(
    _ field: String,
    _ value: StressMoneyValue,
    to gaps: inout [StressDataGap]
) {
    guard case let .unavailable(reason) = value else { return }
    gaps.append(StressDataGap(field: field, reason: reason))
}

private func stressAppendGap(
    _ field: String,
    _ value: StressRatioValue,
    to gaps: inout [StressDataGap]
) {
    guard case let .unavailable(reason) = value else { return }
    gaps.append(StressDataGap(field: field, reason: reason))
}

private func stressAppendGap(
    _ field: String,
    _ value: StressDurationValue,
    to gaps: inout [StressDataGap]
) {
    guard case let .unavailable(reason) = value else { return }
    gaps.append(StressDataGap(field: field, reason: reason))
}

private func stressAppendGap(
    _ field: String,
    _ value: StressBooleanValue,
    to gaps: inout [StressDataGap]
) {
    guard case let .unavailable(reason) = value else { return }
    gaps.append(StressDataGap(field: field, reason: reason))
}

private func stressReasonKey(_ reason: StressUnavailableReason) -> String {
    switch reason {
    case let .missingAssetValue(id):
        return "missing-asset-value-\(id.uuidString)"
    case let .missingValuationDate(id):
        return "missing-valuation-date-\(id.uuidString)"
    case let .futureValuation(id, date):
        return "future-valuation-\(id.uuidString)-\(date.timeIntervalSince1970)"
    case let .missingExchangeRate(source, reporting):
        return "missing-rate-\(source.rawValue)-\(reporting.rawValue)"
    case let .futureExchangeRateEvidence(currency, date):
        return "future-rate-\(currency.rawValue)-\(date.timeIntervalSince1970)"
    case .missingCashFlow:
        return "missing-cash-flow"
    case let .missingDebtTerms(id):
        return "missing-debt-terms-\(id.uuidString)"
    case let .missingIndustryClassification(id):
        return "missing-industry-classification-\(id.uuidString)"
    case let .shockedAnnualRateOutOfRange(id, rate):
        return "shocked-rate-out-of-range-\(id.uuidString)-\(rate)"
    case .zeroIncome:
        return "zero-income"
    case .calculationFailure:
        return "calculation-failure"
    }
}

private func stressAnnuityPayment(
    principal: Decimal,
    annualRate: Decimal,
    remainingPayments: Int
) throws -> Decimal {
    guard principal >= .zero,
          annualRate >= .zero,
          (1...1_200).contains(remainingPayments) else {
        throw MoneyError.invalidAmount
    }
    guard principal != .zero else { return .zero }
    let monthlyRate = try stressDivide(annualRate, Decimal(12))
    guard monthlyRate != .zero else {
        return try stressDivide(principal, Decimal(remainingPayments))
    }
    let base = try stressAddDecimal(Decimal(1), monthlyRate)
    var power = Decimal(1)
    for _ in 0..<remainingPayments {
        power = try stressMultiply(power, base)
    }
    let numerator = try stressMultiply(
        try stressMultiply(principal, monthlyRate),
        power
    )
    let denominator = try stressSubtractDecimal(power, Decimal(1))
    return try stressDivide(numerator, denominator)
}

private func stressAddDecimal(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
    try stressCalculate(lhs, rhs, operation: NSDecimalAdd)
}

private func stressSubtractDecimal(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
    try stressCalculate(lhs, rhs, operation: NSDecimalSubtract)
}

private func stressMultiply(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
    try stressCalculate(
        lhs,
        rhs,
        operation: NSDecimalMultiply,
        acceptsLossOfPrecision: true
    )
}

private func stressDivide(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
    try stressCalculate(
        lhs,
        rhs,
        operation: NSDecimalDivide,
        acceptsLossOfPrecision: true
    )
}

private func stressCalculate(
    _ lhs: Decimal,
    _ rhs: Decimal,
    operation: (
        UnsafeMutablePointer<Decimal>,
        UnsafePointer<Decimal>,
        UnsafePointer<Decimal>,
        Decimal.RoundingMode
    ) -> Decimal.CalculationError,
    acceptsLossOfPrecision: Bool = false
) throws -> Decimal {
    var lhs = lhs
    var rhs = rhs
    var result = Decimal()
    switch operation(&result, &lhs, &rhs, .bankers) {
    case .noError:
        guard !result.isNaN else { throw MoneyError.invalidAmount }
        return result
    case .lossOfPrecision:
        guard acceptsLossOfPrecision, !result.isNaN else {
            throw MoneyError.lossOfPrecision
        }
        return result
    case .underflow:
        throw MoneyError.underflow
    case .overflow:
        throw MoneyError.overflow
    case .divideByZero:
        throw MoneyError.divideByZero
    @unknown default:
        throw MoneyError.invalidAmount
    }
}
