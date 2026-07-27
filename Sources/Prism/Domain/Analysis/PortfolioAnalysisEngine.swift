import Foundation

private enum PortfolioAnalysisPortfolioCodingKeys: String, CodingKey {
    case assets
    case liabilities
    case valuations
}

private enum PortfolioAnalysisRateBookCodingKeys: String, CodingKey {
    case rates
    case snapshotDate
}

private enum PortfolioAnalysisSectionKind: String, Codable {
    case available
    case unavailable
}

private enum PortfolioAnalysisSectionCodingKeys: String, CodingKey {
    case kind
    case value
    case reason
}

public enum PortfolioAnalysisInputError: Error, Equatable, Sendable {
    case invalidAsOf
    case missingAssetForTransaction(transactionID: UUID, assetID: UUID)
    case transactionCurrencyMismatch(
        transactionID: UUID,
        expected: Currency,
        actual: Currency
    )
    case missingAssetForHistoryCoverage(UUID)
    case tooManyAssets(maximum: Int, actual: Int)
    case tooManyLiabilities(maximum: Int, actual: Int)
    case tooManyValuations(maximum: Int, actual: Int)
    case tooManyExchangeRates(maximum: Int, actual: Int)
    case workLimitExceeded(maximum: Int, actual: Int?)
}

public struct PortfolioAnalysisInput: Codable, Equatable, Sendable {
    public static let maximumAssetCount = 10_000
    public static let maximumLiabilityCount = 10_000
    public static let maximumValuationCount = 50_000
    public static let maximumExchangeRateCount = 10_000
    public static let maximumRebalancingWorkUnits = 1_000_000

    public let portfolio: Portfolio
    public let analysisInputState: AnalysisInputState
    public let reportingCurrency: Currency
    public let exchangeRateBook: ExchangeRateBook
    public let asOf: Date
    public let reconciliationAdjustedAssetIDs: Set<UUID>

    public init(
        portfolio: Portfolio,
        analysisInputState: AnalysisInputState,
        reportingCurrency: Currency,
        exchangeRateBook: ExchangeRateBook,
        asOf: Date,
        reconciliationAdjustedAssetIDs: Set<UUID> = []
    ) throws {
        guard portfolio.assets.count <= Self.maximumAssetCount else {
            throw PortfolioAnalysisInputError.tooManyAssets(
                maximum: Self.maximumAssetCount,
                actual: portfolio.assets.count
            )
        }
        guard portfolio.liabilities.count <= Self.maximumLiabilityCount else {
            throw PortfolioAnalysisInputError.tooManyLiabilities(
                maximum: Self.maximumLiabilityCount,
                actual: portfolio.liabilities.count
            )
        }
        guard portfolio.valuations.count <= Self.maximumValuationCount else {
            throw PortfolioAnalysisInputError.tooManyValuations(
                maximum: Self.maximumValuationCount,
                actual: portfolio.valuations.count
            )
        }
        guard exchangeRateBook.rates.count <= Self.maximumExchangeRateCount else {
            throw PortfolioAnalysisInputError.tooManyExchangeRates(
                maximum: Self.maximumExchangeRateCount,
                actual: exchangeRateBook.rates.count
            )
        }
        let (workUnits, workOverflow) = portfolio.assets.count
            .multipliedReportingOverflow(by: portfolio.valuations.count)
        guard !workOverflow,
              workUnits <= Self.maximumRebalancingWorkUnits else {
            throw PortfolioAnalysisInputError.workLimitExceeded(
                maximum: Self.maximumRebalancingWorkUnits,
                actual: workOverflow ? nil : workUnits
            )
        }
        guard BusinessDateValidator.isSupportedUTCInstant(asOf) else {
            throw PortfolioAnalysisInputError.invalidAsOf
        }

        let assetsByID = Dictionary(
            uniqueKeysWithValues: portfolio.assets.map { ($0.id, $0) }
        )
        for transaction in analysisInputState.transactions {
            guard let asset = assetsByID[transaction.assetID] else {
                throw PortfolioAnalysisInputError.missingAssetForTransaction(
                    transactionID: transaction.id,
                    assetID: transaction.assetID
                )
            }
            guard transaction.currency == asset.currency else {
                throw PortfolioAnalysisInputError.transactionCurrencyMismatch(
                    transactionID: transaction.id,
                    expected: asset.currency,
                    actual: transaction.currency
                )
            }
        }
        for assetID in analysisInputState.completeTransactionHistoryAssetIDs
        where assetsByID[assetID] == nil {
            throw PortfolioAnalysisInputError.missingAssetForHistoryCoverage(assetID)
        }
        guard reconciliationAdjustedAssetIDs.isSubset(
            of: Set(assetsByID.keys)
        ) else {
            throw PortfolioAnalysisInputError
                .missingAssetForHistoryCoverage(
                    reconciliationAdjustedAssetIDs
                        .subtracting(assetsByID.keys).first!
                )
        }

        self.portfolio = try Portfolio(
            assets: portfolio.assets.sorted(by: portfolioAnalysisAssetPrecedes),
            liabilities: portfolio.liabilities.sorted(
                by: portfolioAnalysisLiabilityPrecedes
            ),
            valuations: portfolio.valuations.sorted(
                by: portfolioAnalysisValuationPrecedes
            )
        )
        self.analysisInputState = try AnalysisInputState(
            transactions: analysisInputState.transactions,
            voidedTransactionIDs: analysisInputState.voidedTransactionIDs,
            completeTransactionHistoryAssetIDs: analysisInputState
                .completeTransactionHistoryAssetIDs,
            cashFlowProfile: analysisInputState.cashFlowProfile,
            goals: analysisInputState.goals,
            allocationPolicy: analysisInputState.allocationPolicy,
            goalFundingPlans: analysisInputState.goalFundingPlans,
            riskProfileVersion: analysisInputState.riskProfileVersion
        )
        self.reportingCurrency = reportingCurrency
        self.exchangeRateBook = try ExchangeRateBook(
            rates: exchangeRateBook.rates.sorted(by: portfolioAnalysisRatePrecedes),
            snapshotDate: exchangeRateBook.snapshotDate
        )
        self.asOf = asOf
        self.reconciliationAdjustedAssetIDs =
            reconciliationAdjustedAssetIDs
    }

    private enum CodingKeys: String, CodingKey {
        case portfolio
        case analysisInputState
        case reportingCurrency
        case exchangeRateBook
        case asOf
        case reconciliationAdjustedAssetIDs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let portfolioDecoder = try container.superDecoder(forKey: .portfolio)
        let portfolioContainer = try portfolioDecoder.container(
            keyedBy: PortfolioAnalysisPortfolioCodingKeys.self
        )
        let portfolio = try Portfolio(
            assets: portfolioAnalysisDecodeBoundedArray(
                Asset.self,
                forKey: .assets,
                from: portfolioContainer,
                maximum: Self.maximumAssetCount
            ),
            liabilities: portfolioAnalysisDecodeBoundedArray(
                Liability.self,
                forKey: .liabilities,
                from: portfolioContainer,
                maximum: Self.maximumLiabilityCount
            ),
            valuations: portfolioAnalysisDecodeBoundedArray(
                Valuation.self,
                forKey: .valuations,
                from: portfolioContainer,
                maximum: Self.maximumValuationCount
            )
        )
        let rateBookDecoder = try container.superDecoder(forKey: .exchangeRateBook)
        let rateBookContainer = try rateBookDecoder.container(
            keyedBy: PortfolioAnalysisRateBookCodingKeys.self
        )
        let exchangeRateBook = try ExchangeRateBook(
            rates: portfolioAnalysisDecodeBoundedArray(
                ExchangeRate.self,
                forKey: .rates,
                from: rateBookContainer,
                maximum: Self.maximumExchangeRateCount
            ),
            snapshotDate: rateBookContainer.decode(Date.self, forKey: .snapshotDate)
        )
        try self.init(
            portfolio: portfolio,
            analysisInputState: container.decode(
                AnalysisInputState.self,
                forKey: .analysisInputState
            ),
            reportingCurrency: container.decode(
                Currency.self,
                forKey: .reportingCurrency
            ),
            exchangeRateBook: exchangeRateBook,
            asOf: container.decode(Date.self, forKey: .asOf),
            reconciliationAdjustedAssetIDs:
                try container.decodeIfPresent(
                    Set<UUID>.self,
                    forKey: .reconciliationAdjustedAssetIDs
                ) ?? []
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(
            keyedBy: CodingKeys.self
        )
        try container.encode(portfolio, forKey: .portfolio)
        try container.encode(
            analysisInputState,
            forKey: .analysisInputState
        )
        try container.encode(
            reportingCurrency,
            forKey: .reportingCurrency
        )
        try container.encode(
            exchangeRateBook,
            forKey: .exchangeRateBook
        )
        try container.encode(asOf, forKey: .asOf)
        if !reconciliationAdjustedAssetIDs.isEmpty {
            try container.encode(
                reconciliationAdjustedAssetIDs,
                forKey: .reconciliationAdjustedAssetIDs
            )
        }
    }
}

public enum PortfolioAnalysisUnavailableReason: Error, Codable, Equatable, Sendable {
    case emptyPortfolio
    case noGoals
    case missingCashFlowProfile
    case missingAllocationPolicy
    case futureExchangeRateSnapshot(snapshotDate: Date, asOf: Date)
    case missingValuation(assetID: UUID)
    case noValuationOnOrBefore(assetID: UUID, asOf: Date)
    case negativeValuation(assetID: UUID)
    case missingExchangeRate(base: Currency, quote: Currency)
    case cashFlowCurrencyMismatch(expected: Currency, actual: Currency)
    case cashFlowAfterReferenceDate(cashFlowAsOf: Date, referenceDate: Date)
    case futureTransaction(
        transactionID: UUID,
        tradeDate: FinancialDate,
        analysisDate: FinancialDate
    )
    case calculationFailed
}

public enum PortfolioAnalysisSection<Value>: Codable, Equatable, Sendable
where Value: Codable & Equatable & Sendable {
    case available(Value)
    case unavailable(reason: PortfolioAnalysisUnavailableReason)

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: PortfolioAnalysisSectionCodingKeys.self
        )
        switch try container.decode(
            PortfolioAnalysisSectionKind.self,
            forKey: .kind
        ) {
        case .available:
            self = .available(try container.decode(Value.self, forKey: .value))
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(
                    PortfolioAnalysisUnavailableReason.self,
                    forKey: .reason
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(
            keyedBy: PortfolioAnalysisSectionCodingKeys.self
        )
        switch self {
        case let .available(value):
            try container.encode(PortfolioAnalysisSectionKind.available, forKey: .kind)
            try container.encode(value, forKey: .value)
        case let .unavailable(reason):
            try container.encode(PortfolioAnalysisSectionKind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public struct PortfolioAnalysisResult: Codable, Equatable, Sendable {
    public let input: PortfolioAnalysisInput
    public let financialHealth: PortfolioAnalysisSection<FinancialHealthReport>
    public let profitLoss: PortfolioAnalysisSection<[ProfitLossResult]>
    public let concentration: PortfolioAnalysisSection<ConcentrationResult>
    public let goals: PortfolioAnalysisSection<[GoalProjectionResult]>
    public let rebalancing: PortfolioAnalysisSection<RebalancingResult>
    public let formulaVersion: String

    fileprivate init(
        input: PortfolioAnalysisInput,
        financialHealth: PortfolioAnalysisSection<FinancialHealthReport>,
        profitLoss: PortfolioAnalysisSection<[ProfitLossResult]>,
        concentration: PortfolioAnalysisSection<ConcentrationResult>,
        goals: PortfolioAnalysisSection<[GoalProjectionResult]>,
        rebalancing: PortfolioAnalysisSection<RebalancingResult>,
        formulaVersion: String
    ) {
        self.input = input
        self.financialHealth = financialHealth
        self.profitLoss = profitLoss
        self.concentration = concentration
        self.goals = goals
        self.rebalancing = rebalancing
        self.formulaVersion = formulaVersion
    }

    private enum CodingKeys: String, CodingKey {
        case input
        case financialHealth
        case profitLoss
        case concentration
        case goals
        case rebalancing
        case formulaVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let input = try container.decode(
            PortfolioAnalysisInput.self,
            forKey: .input
        )
        let encoded = Self(
            input: input,
            financialHealth: try container.decode(
                PortfolioAnalysisSection<FinancialHealthReport>.self,
                forKey: .financialHealth
            ),
            profitLoss: try portfolioAnalysisDecodeProfitLossSection(
                forKey: .profitLoss,
                from: container,
                input: input
            ),
            concentration: try container.decode(
                PortfolioAnalysisSection<ConcentrationResult>.self,
                forKey: .concentration
            ),
            goals: try portfolioAnalysisDecodeBoundedSection(
                GoalProjectionResult.self,
                forKey: .goals,
                from: container,
                maximum: input.analysisInputState.goals.count
            ),
            rebalancing: try container.decode(
                PortfolioAnalysisSection<RebalancingResult>.self,
                forKey: .rebalancing
            ),
            formulaVersion: try container.decode(
                String.self,
                forKey: .formulaVersion
            )
        )
        let derived = PortfolioAnalysisEngine().analyze(encoded.input)
        guard encoded == derived else {
            throw DecodingError.dataCorruptedError(
                forKey: .formulaVersion,
                in: container,
                debugDescription: "The encoded portfolio analysis does not match its input."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let derived = PortfolioAnalysisEngine().analyze(input)
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A portfolio analysis must match its input."
                )
            )
        }

        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(input, forKey: .input)
        try container.encode(financialHealth, forKey: .financialHealth)
        try container.encode(profitLoss, forKey: .profitLoss)
        try container.encode(concentration, forKey: .concentration)
        try container.encode(goals, forKey: .goals)
        try container.encode(rebalancing, forKey: .rebalancing)
        try container.encode(formulaVersion, forKey: .formulaVersion)
    }
}

public struct PortfolioAnalysisEngine: Sendable {
    public static let formulaVersion = "portfolio-analysis-orchestration-v1"

    public init() {}

    public func analyze(_ input: PortfolioAnalysisInput) -> PortfolioAnalysisResult {
        let activeAssetFacts = activeAssetFactsResult(for: input)
        let activeLiabilities = activeLiabilitiesResult(for: input)
        return PortfolioAnalysisResult(
            input: input,
            financialHealth: financialHealthSection(
                for: input,
                activeAssetFacts: activeAssetFacts,
                activeLiabilities: activeLiabilities
            ),
            profitLoss: profitLossSection(for: input),
            concentration: concentrationSection(activeAssetFacts: activeAssetFacts),
            goals: goalsSection(for: input),
            rebalancing: rebalancingSection(for: input),
            formulaVersion: Self.formulaVersion
        )
    }

    private func financialHealthSection(
        for input: PortfolioAnalysisInput,
        activeAssetFacts: Result<ActiveAssetFacts, PortfolioAnalysisUnavailableReason>,
        activeLiabilities: Result<Money, PortfolioAnalysisUnavailableReason>
    ) -> PortfolioAnalysisSection<FinancialHealthReport> {
        guard let cashFlow = input.analysisInputState.cashFlowProfile else {
            return .unavailable(reason: .missingCashFlowProfile)
        }
        guard cashFlow.currency == input.reportingCurrency else {
            return .unavailable(
                reason: .cashFlowCurrencyMismatch(
                    expected: input.reportingCurrency,
                    actual: cashFlow.currency
                )
            )
        }
        guard cashFlow.asOf <= input.asOf else {
            return .unavailable(
                reason: .cashFlowAfterReferenceDate(
                    cashFlowAsOf: cashFlow.asOf,
                    referenceDate: input.asOf
                )
            )
        }
        switch activeAssetFacts {
        case let .failure(reason):
            return .unavailable(reason: reason)
        case let .success(facts):
            guard case let .success(totalLiabilities) = activeLiabilities else {
                guard case let .failure(reason) = activeLiabilities else {
                    return .unavailable(reason: .calculationFailed)
                }
                return .unavailable(reason: reason)
            }
            do {
                let healthInput = try FinancialHealthInput(
                    cashFlow: cashFlow,
                    liquidAssets: facts.liquidAssets,
                    totalAssets: facts.totalAssets,
                    totalLiabilities: totalLiabilities,
                    referenceDate: input.asOf
                )
                return .available(try FinancialHealthEngine().analyze(healthInput))
            } catch {
                return .unavailable(reason: .calculationFailed)
            }
        }
    }

    private func profitLossSection(
        for input: PortfolioAnalysisInput
    ) -> PortfolioAnalysisSection<[ProfitLossResult]> {
        guard !input.portfolio.assets.isEmpty else {
            return .unavailable(reason: .emptyPortfolio)
        }
        guard let asOfDate = portfolioAnalysisFinancialDate(from: input.asOf) else {
            return .unavailable(reason: .calculationFailed)
        }
        if let futureTransaction = input.analysisInputState.activeTransactions.first(
            where: { portfolioAnalysisDate($0.tradeDate, isAfter: asOfDate) }
        ) {
            return .unavailable(
                reason: .futureTransaction(
                    transactionID: futureTransaction.id,
                    tradeDate: futureTransaction.tradeDate,
                    analysisDate: asOfDate
                )
            )
        }
        let transactionsByAssetID = Dictionary(
            grouping: input.analysisInputState.activeTransactions,
            by: { $0.assetID }
        )
        let eligibleValuationsByAssetID = Dictionary(
            grouping: input.portfolio.valuations.filter { $0.asOf <= input.asOf },
            by: { $0.assetID }
        )
        let results = input.portfolio.assets.map { asset in
            ProfitLossEngine().analyze(
                asset: asset,
                historyCoverage: input
                    .reconciliationAdjustedAssetIDs
                    .contains(asset.id)
                        ? .incomplete
                        : input.analysisInputState
                            .historyCoverage(for: asset.id),
                transactions: transactionsByAssetID[asset.id] ?? [],
                currentValuation: eligibleValuationsByAssetID[asset.id]?
                    .max { $0.asOf < $1.asOf }
            )
        }
        return .available(results)
    }

    private func concentrationSection(
        activeAssetFacts: Result<ActiveAssetFacts, PortfolioAnalysisUnavailableReason>
    ) -> PortfolioAnalysisSection<ConcentrationResult> {
        switch activeAssetFacts {
        case let .failure(reason):
            return .unavailable(reason: reason)
        case let .success(facts):
            return .available(
                RiskEngine().concentration(for: facts.concentrationExposures)
            )
        }
    }

    private func goalsSection(
        for input: PortfolioAnalysisInput
    ) -> PortfolioAnalysisSection<[GoalProjectionResult]> {
        guard !input.analysisInputState.goals.isEmpty else {
            return .unavailable(reason: .noGoals)
        }
        let calendar = BusinessDateValidator.utcGregorianCalendar()
        guard let components = BusinessDateValidator.supportedComponents(
            for: input.asOf,
            calendar: calendar
        ),
        let referenceDate = try? FinancialDate(
            year: components.year,
            month: components.month,
            day: components.day
        ) else {
            return .unavailable(reason: .calculationFailed)
        }

        let plansByGoalID = Dictionary(
            uniqueKeysWithValues: input.analysisInputState.goalFundingPlans.map {
                ($0.goalID, $0)
            }
        )
        return .available(
            input.analysisInputState.goals.map { goal in
                GoalProjectionEngine().analyze(
                    GoalProjectionInput(
                        goal: goal,
                        fundingPlan: plansByGoalID[goal.id],
                        referenceDate: referenceDate
                    )
                )
            }
        )
    }

    private func rebalancingSection(
        for input: PortfolioAnalysisInput
    ) -> PortfolioAnalysisSection<RebalancingResult> {
        guard let policy = input.analysisInputState.allocationPolicy else {
            return .unavailable(reason: .missingAllocationPolicy)
        }
        do {
            return .available(
                RebalancingEngine().analyze(
                    try RebalancingInput(
                        portfolio: input.portfolio,
                        policy: policy,
                        reportingCurrency: input.reportingCurrency,
                        exchangeRateBook: input.exchangeRateBook,
                        asOf: input.asOf
                    )
                )
            )
        } catch {
            return .unavailable(reason: .calculationFailed)
        }
    }

    private func activeAssetFactsResult(
        for input: PortfolioAnalysisInput
    ) -> Result<ActiveAssetFacts, PortfolioAnalysisUnavailableReason> {
        do {
            return .success(try activeAssetFacts(for: input))
        } catch let reason as PortfolioAnalysisUnavailableReason {
            return .failure(reason)
        } catch let error as ExchangeRateBookError {
            if case let .missingRate(base, quote) = error {
                return .failure(.missingExchangeRate(base: base, quote: quote))
            }
            return .failure(.calculationFailed)
        } catch {
            return .failure(.calculationFailed)
        }
    }

    private func activeAssetFacts(
        for input: PortfolioAnalysisInput
    ) throws -> ActiveAssetFacts {
        guard input.exchangeRateBook.snapshotDate <= input.asOf else {
            throw PortfolioAnalysisUnavailableReason.futureExchangeRateSnapshot(
                snapshotDate: input.exchangeRateBook.snapshotDate,
                asOf: input.asOf
            )
        }
        let assets = input.portfolio.activeAssets
        guard !assets.isEmpty else {
            throw PortfolioAnalysisUnavailableReason.emptyPortfolio
        }

        let allValuationsByAssetID = Dictionary(
            grouping: input.portfolio.valuations,
            by: { $0.assetID }
        )
        var selectedValuations: [Valuation] = []
        selectedValuations.reserveCapacity(assets.count)
        for asset in assets {
            let valuations = allValuationsByAssetID[asset.id] ?? []
            guard !valuations.isEmpty else {
                throw PortfolioAnalysisUnavailableReason.missingValuation(
                    assetID: asset.id
                )
            }
            guard let selected = valuations
                .filter({ $0.asOf <= input.asOf })
                .max(by: { $0.asOf < $1.asOf }) else {
                throw PortfolioAnalysisUnavailableReason.noValuationOnOrBefore(
                    assetID: asset.id,
                    asOf: input.asOf
                )
            }
            guard selected.value.amount >= .zero else {
                throw PortfolioAnalysisUnavailableReason.negativeValuation(
                    assetID: asset.id
                )
            }
            selectedValuations.append(selected)
        }
        selectedValuations.sort(by: portfolioAnalysisValuationPrecedes)

        let activePortfolio = try Portfolio(
            assets: assets,
            valuations: selectedValuations
        )
        let totalAssets = try activePortfolio.assetsTotal(
            in: input.reportingCurrency,
            using: input.exchangeRateBook
        )
        let liquidAssets = assets.filter { $0.liquidity == .high }
        let liquidAssetIDs = Set(liquidAssets.map(\.id))
        let liquidPortfolio = try Portfolio(
            assets: liquidAssets,
            valuations: selectedValuations.filter {
                liquidAssetIDs.contains($0.assetID)
            }
        )
        let liquidAssetsValue = try liquidPortfolio.assetsTotal(
            in: input.reportingCurrency,
            using: input.exchangeRateBook
        )

        let valuationsByAssetID = Dictionary(
            uniqueKeysWithValues: selectedValuations.map { ($0.assetID, $0) }
        )
        let exposures = try assets.map { asset -> ConcentrationExposure in
            guard let valuation = valuationsByAssetID[asset.id] else {
                throw PortfolioAnalysisUnavailableReason.missingValuation(
                    assetID: asset.id
                )
            }
            let converted = try input.exchangeRateBook.convert(
                valuation.value,
                to: input.reportingCurrency
            )
            return try ConcentrationExposure(id: asset.id, value: converted)
        }

        return ActiveAssetFacts(
            liquidAssets: liquidAssetsValue,
            totalAssets: totalAssets,
            concentrationExposures: exposures
        )
    }

    private func activeLiabilitiesResult(
        for input: PortfolioAnalysisInput
    ) -> Result<Money, PortfolioAnalysisUnavailableReason> {
        guard input.exchangeRateBook.snapshotDate <= input.asOf else {
            return .failure(
                .futureExchangeRateSnapshot(
                    snapshotDate: input.exchangeRateBook.snapshotDate,
                    asOf: input.asOf
                )
            )
        }
        do {
            let liabilities = try Portfolio(
                liabilities: input.portfolio.activeLiabilities
            )
            return .success(
                try liabilities.liabilitiesTotal(
                    in: input.reportingCurrency,
                    using: input.exchangeRateBook
                )
            )
        } catch let error as ExchangeRateBookError {
            if case let .missingRate(base, quote) = error {
                return .failure(.missingExchangeRate(base: base, quote: quote))
            }
            return .failure(.calculationFailed)
        } catch {
            return .failure(.calculationFailed)
        }
    }

    private struct ActiveAssetFacts: Sendable {
        let liquidAssets: Money
        let totalAssets: Money
        let concentrationExposures: [ConcentrationExposure]
    }
}

private func portfolioAnalysisAssetPrecedes(_ lhs: Asset, _ rhs: Asset) -> Bool {
    lhs.id.uuidString < rhs.id.uuidString
}

private func portfolioAnalysisDecodeBoundedArray<
    Element: Decodable,
    Key: CodingKey
>(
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

private func portfolioAnalysisDecodeBoundedSection<
    Element: Codable & Equatable & Sendable,
    Key: CodingKey
>(
    _ type: Element.Type,
    forKey key: Key,
    from container: KeyedDecodingContainer<Key>,
    maximum: Int
) throws -> PortfolioAnalysisSection<[Element]> {
    let sectionDecoder = try container.superDecoder(forKey: key)
    let sectionContainer = try sectionDecoder.container(
        keyedBy: PortfolioAnalysisSectionCodingKeys.self
    )
    switch try sectionContainer.decode(
        PortfolioAnalysisSectionKind.self,
        forKey: .kind
    ) {
    case .available:
        return .available(
            try portfolioAnalysisDecodeBoundedArray(
                type,
                forKey: .value,
                from: sectionContainer,
                maximum: maximum
            )
        )
    case .unavailable:
        return .unavailable(
            reason: try sectionContainer.decode(
                PortfolioAnalysisUnavailableReason.self,
                forKey: .reason
            )
        )
    }
}

private func portfolioAnalysisDecodeProfitLossSection<Key: CodingKey>(
    forKey key: Key,
    from container: KeyedDecodingContainer<Key>,
    input: PortfolioAnalysisInput
) throws -> PortfolioAnalysisSection<[ProfitLossResult]> {
    let sectionDecoder = try container.superDecoder(forKey: key)
    let sectionContainer = try sectionDecoder.container(
        keyedBy: PortfolioAnalysisSectionCodingKeys.self
    )
    switch try sectionContainer.decode(
        PortfolioAnalysisSectionKind.self,
        forKey: .kind
    ) {
    case .available:
        let valuesDecoder = try sectionContainer.superDecoder(forKey: .value)
        var valuesContainer = try valuesDecoder.unkeyedContainer()
        let maximumResultCount = input.portfolio.assets.count
        if let count = valuesContainer.count, count > maximumResultCount {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: valuesDecoder.codingPath,
                    debugDescription: "The P&L result collection exceeds its limit."
                )
            )
        }
        var remainingByAsset = Dictionary(
            grouping: input.analysisInputState.activeTransactions,
            by: \.assetID
        ).mapValues(\.count)
        var remainingTotal = input.analysisInputState.activeTransactions.count
        var results: [ProfitLossResult] = []
        results.reserveCapacity(min(valuesContainer.count ?? 0, maximumResultCount))
        while !valuesContainer.isAtEnd {
            guard results.count < maximumResultCount else {
                throw DecodingError.dataCorrupted(
                    .init(
                        codingPath: valuesDecoder.codingPath,
                        debugDescription: "The P&L result collection exceeds its limit."
                    )
                )
            }
            let result = try ProfitLossResult(
                from: valuesContainer.superDecoder(),
                expectedTransactionCounts: remainingByAsset,
                remainingTransactionBudget: remainingTotal
            )
            let transactionCount = result.orderedTransactions.count
            remainingTotal -= transactionCount
            remainingByAsset[result.assetID, default: 0] -= transactionCount
            results.append(result)
        }
        return .available(results)
    case .unavailable:
        return .unavailable(
            reason: try sectionContainer.decode(
                PortfolioAnalysisUnavailableReason.self,
                forKey: .reason
            )
        )
    }
}

private func portfolioAnalysisFinancialDate(from date: Date) -> FinancialDate? {
    let calendar = BusinessDateValidator.utcGregorianCalendar()
    guard let components = BusinessDateValidator.supportedComponents(
        for: date,
        calendar: calendar
    ) else {
        return nil
    }
    return try? FinancialDate(
        year: components.year,
        month: components.month,
        day: components.day
    )
}

private func portfolioAnalysisDate(
    _ lhs: FinancialDate,
    isAfter rhs: FinancialDate
) -> Bool {
    if lhs.year != rhs.year { return lhs.year > rhs.year }
    if lhs.month != rhs.month { return lhs.month > rhs.month }
    return lhs.day > rhs.day
}

private func portfolioAnalysisLiabilityPrecedes(
    _ lhs: Liability,
    _ rhs: Liability
) -> Bool {
    lhs.id.uuidString < rhs.id.uuidString
}

private func portfolioAnalysisValuationPrecedes(
    _ lhs: Valuation,
    _ rhs: Valuation
) -> Bool {
    if lhs.assetID != rhs.assetID {
        return lhs.assetID.uuidString < rhs.assetID.uuidString
    }
    if lhs.asOf != rhs.asOf {
        return lhs.asOf < rhs.asOf
    }
    return lhs.id.uuidString < rhs.id.uuidString
}

private func portfolioAnalysisRatePrecedes(
    _ lhs: ExchangeRate,
    _ rhs: ExchangeRate
) -> Bool {
    if lhs.base != rhs.base {
        return lhs.base.rawValue < rhs.base.rawValue
    }
    if lhs.quote != rhs.quote {
        return lhs.quote.rawValue < rhs.quote.rawValue
    }
    if lhs.asOf != rhs.asOf {
        return lhs.asOf < rhs.asOf
    }
    if lhs.source != rhs.source {
        return lhs.source < rhs.source
    }
    return lhs.rate < rhs.rate
}
