import Foundation

public enum RebalancingValidationError: Error, Equatable, Sendable {
    case invalidAsOf
    case invalidRateEvidence
    case invalidCategoryMetric
    case invalidMetrics
}

public struct RebalancingInput: Codable, Equatable, Sendable {
    public let portfolio: Portfolio
    public let policy: AllocationPolicy
    public let reportingCurrency: Currency
    public let exchangeRateBook: ExchangeRateBook
    public let asOf: Date

    public init(
        portfolio: Portfolio,
        policy: AllocationPolicy,
        reportingCurrency: Currency,
        exchangeRateBook: ExchangeRateBook,
        asOf: Date
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(asOf) else {
            throw RebalancingValidationError.invalidAsOf
        }

        self.portfolio = try Portfolio(
            assets: portfolio.assets.sorted {
                $0.id.uuidString < $1.id.uuidString
            },
            liabilities: portfolio.liabilities.sorted {
                $0.id.uuidString < $1.id.uuidString
            },
            valuations: portfolio.valuations.sorted(by: rebalancingValuationPrecedes)
        )
        self.policy = policy
        self.reportingCurrency = reportingCurrency
        self.exchangeRateBook = try ExchangeRateBook(
            rates: exchangeRateBook.rates.sorted(by: rebalancingRatePrecedes),
            snapshotDate: exchangeRateBook.snapshotDate
        )
        self.asOf = asOf
    }

    private enum CodingKeys: String, CodingKey {
        case portfolio
        case policy
        case reportingCurrency
        case exchangeRateBook
        case asOf
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            portfolio: container.decode(Portfolio.self, forKey: .portfolio),
            policy: container.decode(AllocationPolicy.self, forKey: .policy),
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
            exchangeRateBook: container.decode(
                ExchangeRateBook.self,
                forKey: .exchangeRateBook
            ),
            asOf: container.decode(Date.self, forKey: .asOf)
        )
    }
}

public enum AllocationRangeStatus: String, CaseIterable, Codable, Hashable, Sendable {
    case belowMinimum
    case withinRange
    case aboveMaximum
}

public enum AppliedRateDirection: String, CaseIterable, Codable, Hashable, Sendable {
    case identity
    case direct
    case inverse
}

public struct AppliedExchangeRateEvidence: Codable, Equatable, Hashable, Sendable {
    public let sourceCurrency: Currency
    public let reportingCurrency: Currency
    public let direction: AppliedRateDirection
    public let quotedRate: Decimal?
    public let quotedBase: Currency?
    public let quotedQuote: Currency?
    public let asOf: Date?
    public let source: String?

    public init(
        sourceCurrency: Currency,
        reportingCurrency: Currency,
        direction: AppliedRateDirection,
        quotedRate: Decimal? = nil,
        quotedBase: Currency? = nil,
        quotedQuote: Currency? = nil,
        asOf: Date? = nil,
        source: String? = nil
    ) throws {
        switch direction {
        case .identity:
            guard sourceCurrency == reportingCurrency,
                  quotedRate == nil,
                  quotedBase == nil,
                  quotedQuote == nil,
                  asOf == nil,
                  source == nil else {
                throw RebalancingValidationError.invalidRateEvidence
            }
        case .direct, .inverse:
            guard sourceCurrency != reportingCurrency,
                  let quotedRate,
                  !quotedRate.isNaN,
                  quotedRate > .zero,
                  let quotedBase,
                  let quotedQuote,
                  quotedBase != quotedQuote,
                  let asOf,
                  BusinessDateValidator.isSupportedUTCInstant(asOf),
                  let source,
                  !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw RebalancingValidationError.invalidRateEvidence
            }
            switch direction {
            case .direct:
                guard quotedBase == sourceCurrency,
                      quotedQuote == reportingCurrency else {
                    throw RebalancingValidationError.invalidRateEvidence
                }
            case .inverse:
                guard quotedBase == reportingCurrency,
                      quotedQuote == sourceCurrency else {
                    throw RebalancingValidationError.invalidRateEvidence
                }
            case .identity:
                break
            }
        }

        self.sourceCurrency = sourceCurrency
        self.reportingCurrency = reportingCurrency
        self.direction = direction
        self.quotedRate = quotedRate
        self.quotedBase = quotedBase
        self.quotedQuote = quotedQuote
        self.asOf = asOf
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case sourceCurrency
        case reportingCurrency
        case direction
        case quotedRate
        case quotedBase
        case quotedQuote
        case asOf
        case source
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sourceCurrency: container.decode(Currency.self, forKey: .sourceCurrency),
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
            direction: container.decode(AppliedRateDirection.self, forKey: .direction),
            quotedRate: container.decodeIfPresent(Decimal.self, forKey: .quotedRate),
            quotedBase: container.decodeIfPresent(Currency.self, forKey: .quotedBase),
            quotedQuote: container.decodeIfPresent(Currency.self, forKey: .quotedQuote),
            asOf: container.decodeIfPresent(Date.self, forKey: .asOf),
            source: container.decodeIfPresent(String.self, forKey: .source)
        )
    }
}

public struct CategoryRebalancingMetric: Codable, Equatable, Sendable {
    public let category: AssetCategory
    public let currentValue: Money
    public let currentWeight: Decimal
    public let minimumWeight: Decimal
    public let targetWeight: Decimal
    public let maximumWeight: Decimal
    public let minimumValue: Money
    public let targetValue: Money
    public let maximumValue: Money
    public let status: AllocationRangeStatus
    public let weightDeviationFromTarget: Decimal
    public let adjustmentToNearestBoundary: Money
    public let adjustmentToTarget: Money

    fileprivate init(
        category: AssetCategory,
        currentValue: Money,
        currentWeight: Decimal,
        minimumWeight: Decimal,
        targetWeight: Decimal,
        maximumWeight: Decimal,
        minimumValue: Money,
        targetValue: Money,
        maximumValue: Money,
        status: AllocationRangeStatus,
        weightDeviationFromTarget: Decimal,
        adjustmentToNearestBoundary: Money,
        adjustmentToTarget: Money
    ) throws {
        let currency = currentValue.currency
        guard currentValue.amount >= .zero,
              minimumValue.amount >= .zero,
              targetValue.amount >= .zero,
              maximumValue.amount >= .zero,
              minimumValue.currency == currency,
              targetValue.currency == currency,
              maximumValue.currency == currency,
              adjustmentToNearestBoundary.currency == currency,
              adjustmentToTarget.currency == currency,
              rebalancingValidWeight(currentWeight),
              rebalancingValidWeight(minimumWeight),
              rebalancingValidWeight(targetWeight),
              rebalancingValidWeight(maximumWeight),
              minimumWeight <= targetWeight,
              targetWeight <= maximumWeight,
              minimumValue.amount <= targetValue.amount,
              targetValue.amount <= maximumValue.amount,
              status == rebalancingStatus(
                  currentWeight: currentWeight,
                  minimumWeight: minimumWeight,
                  maximumWeight: maximumWeight
              ),
              weightDeviationFromTarget == rebalancingSubtract(
                  currentWeight,
                  targetWeight
              ),
              adjustmentToTarget == (try? targetValue.subtracting(currentValue)) else {
            throw RebalancingValidationError.invalidCategoryMetric
        }

        let expectedBoundary: Money
        switch status {
        case .belowMinimum:
            guard let value = try? minimumValue.subtracting(currentValue) else {
                throw RebalancingValidationError.invalidCategoryMetric
            }
            expectedBoundary = value
        case .withinRange:
            expectedBoundary = .zero(currency: currency)
        case .aboveMaximum:
            guard let value = try? maximumValue.subtracting(currentValue) else {
                throw RebalancingValidationError.invalidCategoryMetric
            }
            expectedBoundary = value
        }
        guard adjustmentToNearestBoundary == expectedBoundary else {
            throw RebalancingValidationError.invalidCategoryMetric
        }

        self.category = category
        self.currentValue = currentValue
        self.currentWeight = currentWeight
        self.minimumWeight = minimumWeight
        self.targetWeight = targetWeight
        self.maximumWeight = maximumWeight
        self.minimumValue = minimumValue
        self.targetValue = targetValue
        self.maximumValue = maximumValue
        self.status = status
        self.weightDeviationFromTarget = weightDeviationFromTarget
        self.adjustmentToNearestBoundary = adjustmentToNearestBoundary
        self.adjustmentToTarget = adjustmentToTarget
    }

    private enum CodingKeys: String, CodingKey {
        case category
        case currentValue
        case currentWeight
        case minimumWeight
        case targetWeight
        case maximumWeight
        case minimumValue
        case targetValue
        case maximumValue
        case status
        case weightDeviationFromTarget
        case adjustmentToNearestBoundary
        case adjustmentToTarget
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            category: container.decode(AssetCategory.self, forKey: .category),
            currentValue: container.decode(Money.self, forKey: .currentValue),
            currentWeight: container.decode(Decimal.self, forKey: .currentWeight),
            minimumWeight: container.decode(Decimal.self, forKey: .minimumWeight),
            targetWeight: container.decode(Decimal.self, forKey: .targetWeight),
            maximumWeight: container.decode(Decimal.self, forKey: .maximumWeight),
            minimumValue: container.decode(Money.self, forKey: .minimumValue),
            targetValue: container.decode(Money.self, forKey: .targetValue),
            maximumValue: container.decode(Money.self, forKey: .maximumValue),
            status: container.decode(AllocationRangeStatus.self, forKey: .status),
            weightDeviationFromTarget: container.decode(
                Decimal.self,
                forKey: .weightDeviationFromTarget
            ),
            adjustmentToNearestBoundary: container.decode(
                Money.self,
                forKey: .adjustmentToNearestBoundary
            ),
            adjustmentToTarget: container.decode(Money.self, forKey: .adjustmentToTarget)
        )
    }
}

public struct RebalancingMetrics: Codable, Equatable, Sendable {
    public let totalAssetValue: Money
    public let selectedValuations: [Valuation]
    public let appliedExchangeRates: [AppliedExchangeRateEvidence]
    public let categories: [CategoryRebalancingMetric]
    public let targetAdjustmentSum: Money
    public let targetReconciliationResidual: Money

    fileprivate init(
        totalAssetValue: Money,
        selectedValuations: [Valuation],
        appliedExchangeRates: [AppliedExchangeRateEvidence],
        categories: [CategoryRebalancingMetric],
        targetAdjustmentSum: Money,
        targetReconciliationResidual: Money
    ) throws {
        let currency = totalAssetValue.currency
        let expectedCategories = AssetCategory.allCases.sorted {
            $0.rawValue < $1.rawValue
        }
        guard totalAssetValue.amount > .zero,
              selectedValuations.map(\.assetID).count
                == Set(selectedValuations.map(\.assetID)).count,
              selectedValuations == selectedValuations.sorted(
                  by: rebalancingValuationPrecedes
              ),
              selectedValuations.allSatisfy({ $0.value.amount >= .zero }),
              appliedExchangeRates.map(\.sourceCurrency).count
                == Set(appliedExchangeRates.map(\.sourceCurrency)).count,
              appliedExchangeRates == appliedExchangeRates.sorted(by: {
                  $0.sourceCurrency.rawValue < $1.sourceCurrency.rawValue
              }),
              Set(appliedExchangeRates.map(\.sourceCurrency))
                == Set(selectedValuations.map(\.value.currency)),
              appliedExchangeRates.allSatisfy({
                  $0.reportingCurrency == currency
              }),
              categories.map(\.category) == expectedCategories,
              categories.allSatisfy({
                  $0.currentValue.currency == currency
                    && $0.minimumValue.currency == currency
                    && $0.targetValue.currency == currency
                    && $0.maximumValue.currency == currency
                    && $0.adjustmentToNearestBoundary.currency == currency
                    && $0.adjustmentToTarget.currency == currency
              }),
              targetAdjustmentSum.currency == currency,
              targetReconciliationResidual.currency == currency else {
            throw RebalancingValidationError.invalidMetrics
        }

        do {
            let currentSum = try rebalancingSum(
                categories.map(\.currentValue),
                currency: currency
            )
            let targetSum = try rebalancingSum(
                categories.map(\.targetValue),
                currency: currency
            )
            let adjustmentSum = try rebalancingSum(
                categories.map(\.adjustmentToTarget),
                currency: currency
            )
            let residual = try totalAssetValue.subtracting(targetSum)
            guard currentSum == totalAssetValue,
                  adjustmentSum == targetAdjustmentSum,
                  residual == targetReconciliationResidual,
                  targetAdjustmentSum.amount == .zero,
                  targetReconciliationResidual.amount == .zero else {
                throw RebalancingValidationError.invalidMetrics
            }
        } catch is RebalancingValidationError {
            throw RebalancingValidationError.invalidMetrics
        } catch {
            throw RebalancingValidationError.invalidMetrics
        }

        self.totalAssetValue = totalAssetValue
        self.selectedValuations = selectedValuations
        self.appliedExchangeRates = appliedExchangeRates
        self.categories = categories
        self.targetAdjustmentSum = targetAdjustmentSum
        self.targetReconciliationResidual = targetReconciliationResidual
    }

    private enum CodingKeys: String, CodingKey {
        case totalAssetValue
        case selectedValuations
        case appliedExchangeRates
        case categories
        case targetAdjustmentSum
        case targetReconciliationResidual
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            totalAssetValue: container.decode(Money.self, forKey: .totalAssetValue),
            selectedValuations: prismDecodeBoundedArray(
                Valuation.self,
                from: container,
                forKey: .selectedValuations,
                maximumCount: PortfolioAnalysisInput.maximumAssetCount,
                description: "The rebalancing valuation collection exceeds its limit."
            ),
            appliedExchangeRates: prismDecodeBoundedArray(
                AppliedExchangeRateEvidence.self,
                from: container,
                forKey: .appliedExchangeRates,
                maximumCount: Currency.allCases.count,
                description: "The rebalancing rate collection exceeds its limit."
            ),
            categories: prismDecodeBoundedArray(
                CategoryRebalancingMetric.self,
                from: container,
                forKey: .categories,
                maximumCount: AssetCategory.allCases.count,
                description: "The rebalancing category collection exceeds its limit."
            ),
            targetAdjustmentSum: container.decode(
                Money.self,
                forKey: .targetAdjustmentSum
            ),
            targetReconciliationResidual: container.decode(
                Money.self,
                forKey: .targetReconciliationResidual
            )
        )
    }
}

public enum RebalancingUnavailableReason: Error, Codable, Equatable, Sendable {
    case emptyPortfolio
    case policyNotEffective(effectiveAt: Date, asOf: Date)
    case futureExchangeRateSnapshot(snapshotDate: Date, asOf: Date)
    case missingValuation(assetID: UUID)
    case noValuationOnOrBefore(assetID: UUID, asOf: Date)
    case negativeValuation(assetID: UUID)
    case missingExchangeRate(base: Currency, quote: Currency)
    case conversionFailed
    case zeroTotalAssetValue
    case calculation(MoneyError)
    case reconciliationFailed(residual: Money)

    private enum Kind: String, Codable {
        case emptyPortfolio
        case policyNotEffective
        case futureExchangeRateSnapshot
        case missingValuation
        case noValuationOnOrBefore
        case negativeValuation
        case missingExchangeRate
        case conversionFailed
        case zeroTotalAssetValue
        case calculation
        case reconciliationFailed
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case effectiveAt
        case snapshotDate
        case asOf
        case assetID
        case base
        case quote
        case moneyError
        case residual
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .emptyPortfolio:
            self = .emptyPortfolio
        case .policyNotEffective:
            let effectiveAt = try container.decode(Date.self, forKey: .effectiveAt)
            let asOf = try container.decode(Date.self, forKey: .asOf)
            guard BusinessDateValidator.isSupportedUTCInstant(effectiveAt),
                  BusinessDateValidator.isSupportedUTCInstant(asOf),
                  effectiveAt > asOf else {
                throw DecodingError.dataCorruptedError(
                    forKey: .effectiveAt,
                    in: container,
                    debugDescription: "A future policy must be later than analysis as-of."
                )
            }
            self = .policyNotEffective(effectiveAt: effectiveAt, asOf: asOf)
        case .futureExchangeRateSnapshot:
            let snapshotDate = try container.decode(Date.self, forKey: .snapshotDate)
            let asOf = try container.decode(Date.self, forKey: .asOf)
            guard BusinessDateValidator.isSupportedUTCInstant(snapshotDate),
                  BusinessDateValidator.isSupportedUTCInstant(asOf),
                  snapshotDate > asOf else {
                throw DecodingError.dataCorruptedError(
                    forKey: .snapshotDate,
                    in: container,
                    debugDescription: "A future rate snapshot must be later than as-of."
                )
            }
            self = .futureExchangeRateSnapshot(snapshotDate: snapshotDate, asOf: asOf)
        case .missingValuation:
            self = .missingValuation(
                assetID: try container.decode(UUID.self, forKey: .assetID)
            )
        case .noValuationOnOrBefore:
            let asOf = try container.decode(Date.self, forKey: .asOf)
            guard BusinessDateValidator.isSupportedUTCInstant(asOf) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .asOf,
                    in: container,
                    debugDescription: "A valuation cutoff must be a supported instant."
                )
            }
            self = .noValuationOnOrBefore(
                assetID: try container.decode(UUID.self, forKey: .assetID),
                asOf: asOf
            )
        case .negativeValuation:
            self = .negativeValuation(
                assetID: try container.decode(UUID.self, forKey: .assetID)
            )
        case .missingExchangeRate:
            let base = try container.decode(Currency.self, forKey: .base)
            let quote = try container.decode(Currency.self, forKey: .quote)
            guard base != quote else {
                throw DecodingError.dataCorruptedError(
                    forKey: .quote,
                    in: container,
                    debugDescription: "A missing exchange rate needs two currencies."
                )
            }
            self = .missingExchangeRate(base: base, quote: quote)
        case .conversionFailed:
            self = .conversionFailed
        case .zeroTotalAssetValue:
            self = .zeroTotalAssetValue
        case .calculation:
            self = .calculation(
                try container.decode(
                    RebalancingMoneyErrorCode.self,
                    forKey: .moneyError
                ).moneyError
            )
        case .reconciliationFailed:
            let residual = try container.decode(Money.self, forKey: .residual)
            guard residual.amount != .zero else {
                throw DecodingError.dataCorruptedError(
                    forKey: .residual,
                    in: container,
                    debugDescription: "A reconciliation failure needs a nonzero residual."
                )
            }
            self = .reconciliationFailed(residual: residual)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .emptyPortfolio:
            try container.encode(Kind.emptyPortfolio, forKey: .kind)
        case let .policyNotEffective(effectiveAt, asOf):
            guard BusinessDateValidator.isSupportedUTCInstant(effectiveAt),
                  BusinessDateValidator.isSupportedUTCInstant(asOf),
                  effectiveAt > asOf else {
                throw EncodingError.invalidValue(
                    self,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "A future policy reason is incoherent."
                    )
                )
            }
            try container.encode(Kind.policyNotEffective, forKey: .kind)
            try container.encode(effectiveAt, forKey: .effectiveAt)
            try container.encode(asOf, forKey: .asOf)
        case let .futureExchangeRateSnapshot(snapshotDate, asOf):
            guard BusinessDateValidator.isSupportedUTCInstant(snapshotDate),
                  BusinessDateValidator.isSupportedUTCInstant(asOf),
                  snapshotDate > asOf else {
                throw EncodingError.invalidValue(
                    self,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "A future rate snapshot reason is incoherent."
                    )
                )
            }
            try container.encode(Kind.futureExchangeRateSnapshot, forKey: .kind)
            try container.encode(snapshotDate, forKey: .snapshotDate)
            try container.encode(asOf, forKey: .asOf)
        case let .missingValuation(assetID):
            try container.encode(Kind.missingValuation, forKey: .kind)
            try container.encode(assetID, forKey: .assetID)
        case let .noValuationOnOrBefore(assetID, asOf):
            guard BusinessDateValidator.isSupportedUTCInstant(asOf) else {
                throw EncodingError.invalidValue(
                    self,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "A valuation cutoff is invalid."
                    )
                )
            }
            try container.encode(Kind.noValuationOnOrBefore, forKey: .kind)
            try container.encode(assetID, forKey: .assetID)
            try container.encode(asOf, forKey: .asOf)
        case let .negativeValuation(assetID):
            try container.encode(Kind.negativeValuation, forKey: .kind)
            try container.encode(assetID, forKey: .assetID)
        case let .missingExchangeRate(base, quote):
            guard base != quote else {
                throw EncodingError.invalidValue(
                    self,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "A missing rate needs two currencies."
                    )
                )
            }
            try container.encode(Kind.missingExchangeRate, forKey: .kind)
            try container.encode(base, forKey: .base)
            try container.encode(quote, forKey: .quote)
        case .conversionFailed:
            try container.encode(Kind.conversionFailed, forKey: .kind)
        case .zeroTotalAssetValue:
            try container.encode(Kind.zeroTotalAssetValue, forKey: .kind)
        case let .calculation(error):
            try container.encode(Kind.calculation, forKey: .kind)
            try container.encode(RebalancingMoneyErrorCode(error), forKey: .moneyError)
        case let .reconciliationFailed(residual):
            guard residual.amount != .zero else {
                throw EncodingError.invalidValue(
                    self,
                    EncodingError.Context(
                        codingPath: encoder.codingPath,
                        debugDescription: "A reconciliation residual must be nonzero."
                    )
                )
            }
            try container.encode(Kind.reconciliationFailed, forKey: .kind)
            try container.encode(residual, forKey: .residual)
        }
    }
}

public enum RebalancingOutcome: Codable, Equatable, Sendable {
    case available(RebalancingMetrics)
    case unavailable(reason: RebalancingUnavailableReason)

    private enum Kind: String, Codable {
        case available
        case unavailable
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case metrics
        case reason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            self = .available(
                try container.decode(RebalancingMetrics.self, forKey: .metrics)
            )
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(
                    RebalancingUnavailableReason.self,
                    forKey: .reason
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(metrics):
            try container.encode(Kind.available, forKey: .kind)
            try container.encode(metrics, forKey: .metrics)
        case let .unavailable(reason):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public struct RebalancingResult: Codable, Equatable, Sendable {
    public let input: RebalancingInput
    public let outcome: RebalancingOutcome
    public let formulaVersion: String
    public let valuationSelectionPolicyVersion: String
    public let conversionPolicyVersion: String
    public let roundingPolicyVersion: String

    fileprivate init(
        input: RebalancingInput,
        outcome: RebalancingOutcome,
        formulaVersion: String,
        valuationSelectionPolicyVersion: String,
        conversionPolicyVersion: String,
        roundingPolicyVersion: String
    ) {
        self.input = input
        self.outcome = outcome
        self.formulaVersion = formulaVersion
        self.valuationSelectionPolicyVersion = valuationSelectionPolicyVersion
        self.conversionPolicyVersion = conversionPolicyVersion
        self.roundingPolicyVersion = roundingPolicyVersion
    }

    private enum CodingKeys: String, CodingKey {
        case input
        case outcome
        case formulaVersion
        case valuationSelectionPolicyVersion
        case conversionPolicyVersion
        case roundingPolicyVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let encoded = Self(
            input: try container.decode(RebalancingInput.self, forKey: .input),
            outcome: try container.decode(RebalancingOutcome.self, forKey: .outcome),
            formulaVersion: try container.decode(String.self, forKey: .formulaVersion),
            valuationSelectionPolicyVersion: try container.decode(
                String.self,
                forKey: .valuationSelectionPolicyVersion
            ),
            conversionPolicyVersion: try container.decode(
                String.self,
                forKey: .conversionPolicyVersion
            ),
            roundingPolicyVersion: try container.decode(
                String.self,
                forKey: .roundingPolicyVersion
            )
        )
        let derived = RebalancingEngine().analyze(encoded.input)
        guard encoded == derived else {
            throw DecodingError.dataCorruptedError(
                forKey: .outcome,
                in: container,
                debugDescription: "The encoded rebalancing result does not match its evidence."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let derived = RebalancingEngine().analyze(input)
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A rebalancing result must match its input evidence."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(input, forKey: .input)
        try container.encode(outcome, forKey: .outcome)
        try container.encode(formulaVersion, forKey: .formulaVersion)
        try container.encode(
            valuationSelectionPolicyVersion,
            forKey: .valuationSelectionPolicyVersion
        )
        try container.encode(conversionPolicyVersion, forKey: .conversionPolicyVersion)
        try container.encode(roundingPolicyVersion, forKey: .roundingPolicyVersion)
    }
}

public struct RebalancingEngine: Sendable {
    public static let formulaVersion = "category-rebalancing-v1"
    public static let valuationSelectionPolicyVersion =
        "latest-valuation-on-or-before-asof-v1"
    public static let conversionPolicyVersion = "category-currency-bucket-v1"
    public static let roundingPolicyVersion = "minor-unit-largest-remainder-v1"

    public init() {}

    public func analyze(_ input: RebalancingInput) -> RebalancingResult {
        if input.policy.effectiveAt > input.asOf {
            return unavailable(
                input,
                .policyNotEffective(
                    effectiveAt: input.policy.effectiveAt,
                    asOf: input.asOf
                )
            )
        }
        if input.exchangeRateBook.snapshotDate > input.asOf {
            return unavailable(
                input,
                .futureExchangeRateSnapshot(
                    snapshotDate: input.exchangeRateBook.snapshotDate,
                    asOf: input.asOf
                )
            )
        }

        let activeAssets = input.portfolio.activeAssets.sorted {
            $0.id.uuidString < $1.id.uuidString
        }
        guard !activeAssets.isEmpty else {
            return unavailable(input, .emptyPortfolio)
        }

        do {
            let metrics = try metrics(for: activeAssets, input: input)
            return result(input: input, outcome: .available(metrics))
        } catch let reason as RebalancingUnavailableReason {
            return unavailable(input, reason)
        } catch let error as MoneyError {
            return unavailable(input, .calculation(error))
        } catch {
            return unavailable(input, .conversionFailed)
        }
    }

    private func metrics(
        for assets: [Asset],
        input: RebalancingInput
    ) throws -> RebalancingMetrics {
        var selected: [Valuation] = []
        selected.reserveCapacity(assets.count)
        var assetsByID: [UUID: Asset] = [:]
        for asset in assets {
            assetsByID[asset.id] = asset
            let valuations = input.portfolio.valuations.filter {
                $0.assetID == asset.id
            }
            guard !valuations.isEmpty else {
                throw RebalancingUnavailableReason.missingValuation(assetID: asset.id)
            }
            guard let latest = valuations
                .filter({ $0.asOf <= input.asOf })
                .max(by: { $0.asOf < $1.asOf }) else {
                throw RebalancingUnavailableReason.noValuationOnOrBefore(
                    assetID: asset.id,
                    asOf: input.asOf
                )
            }
            guard latest.value.amount >= .zero else {
                throw RebalancingUnavailableReason.negativeValuation(assetID: asset.id)
            }
            selected.append(latest)
        }
        selected.sort(by: rebalancingValuationPrecedes)

        let sourceCurrencies = Set(selected.map(\.value.currency)).sorted {
            $0.rawValue < $1.rawValue
        }
        var evidence: [AppliedExchangeRateEvidence] = []
        evidence.reserveCapacity(sourceCurrencies.count)
        for sourceCurrency in sourceCurrencies {
            evidence.append(
                try rateEvidence(
                    sourceCurrency: sourceCurrency,
                    reportingCurrency: input.reportingCurrency,
                    book: input.exchangeRateBook
                )
            )
        }

        var sourceBuckets: [CategoryCurrencyBucketKey: Money] = [:]
        for valuation in selected {
            guard let asset = assetsByID[valuation.assetID] else {
                throw RebalancingUnavailableReason.conversionFailed
            }
            let key = CategoryCurrencyBucketKey(
                category: asset.category,
                currency: valuation.value.currency
            )
            let current = sourceBuckets[key]
                ?? .zero(currency: valuation.value.currency)
            sourceBuckets[key] = try current.adding(valuation.value)
        }

        var categoryValues: [AssetCategory: Money] = [:]
        let orderedBucketKeys = sourceBuckets.keys.sorted {
            if $0.category != $1.category {
                return $0.category.rawValue < $1.category.rawValue
            }
            return $0.currency.rawValue < $1.currency.rawValue
        }
        for key in orderedBucketKeys {
            guard let sourceValue = sourceBuckets[key] else {
                throw RebalancingUnavailableReason.conversionFailed
            }
            let converted: Money
            do {
                converted = try input.exchangeRateBook.convert(
                    sourceValue,
                    to: input.reportingCurrency
                )
            } catch let error as ExchangeRateBookError {
                switch error {
                case let .missingRate(base, quote):
                    throw RebalancingUnavailableReason.missingExchangeRate(
                        base: base,
                        quote: quote
                    )
                default:
                    throw RebalancingUnavailableReason.conversionFailed
                }
            } catch {
                throw RebalancingUnavailableReason.conversionFailed
            }
            let current = categoryValues[key.category]
                ?? .zero(currency: input.reportingCurrency)
            categoryValues[key.category] = try current.adding(converted)
        }

        let total = try rebalancingSum(
            Array(categoryValues.values),
            currency: input.reportingCurrency
        )
        guard total.amount > .zero else {
            throw RebalancingUnavailableReason.zeroTotalAssetValue
        }

        let targetValues = try largestRemainderTargets(
            total: total,
            ranges: input.policy.ranges
        )
        var categoryMetrics: [CategoryRebalancingMetric] = []
        categoryMetrics.reserveCapacity(input.policy.ranges.count)
        for range in input.policy.ranges {
            let currentValue = categoryValues[range.category]
                ?? .zero(currency: input.reportingCurrency)
            let currentWeight = try rebalancingDivide(
                currentValue.amount,
                total.amount
            )
            guard let targetValue = targetValues[range.category] else {
                throw RebalancingUnavailableReason.conversionFailed
            }
            let independentlyRoundedMinimum = try rebalancingRoundedMoney(
                try rebalancingMultiply(total.amount, range.minimumWeight),
                currency: total.currency,
                mode: .up
            )
            let minimumValue = independentlyRoundedMinimum.amount
                > targetValue.amount
                ? targetValue
                : independentlyRoundedMinimum
            let independentlyRoundedMaximum = try rebalancingRoundedMoney(
                try rebalancingMultiply(total.amount, range.maximumWeight),
                currency: total.currency,
                mode: .down
            )
            let maximumValue = independentlyRoundedMaximum.amount
                < targetValue.amount
                ? targetValue
                : independentlyRoundedMaximum
            let status = rebalancingStatus(
                currentWeight: currentWeight,
                minimumWeight: range.minimumWeight,
                maximumWeight: range.maximumWeight
            )
            let nearest: Money
            switch status {
            case .belowMinimum:
                nearest = try minimumValue.subtracting(currentValue)
            case .withinRange:
                nearest = .zero(currency: input.reportingCurrency)
            case .aboveMaximum:
                nearest = try maximumValue.subtracting(currentValue)
            }
            let adjustment = try targetValue.subtracting(currentValue)
            categoryMetrics.append(
                try CategoryRebalancingMetric(
                    category: range.category,
                    currentValue: currentValue,
                    currentWeight: currentWeight,
                    minimumWeight: range.minimumWeight,
                    targetWeight: range.targetWeight,
                    maximumWeight: range.maximumWeight,
                    minimumValue: minimumValue,
                    targetValue: targetValue,
                    maximumValue: maximumValue,
                    status: status,
                    weightDeviationFromTarget: try rebalancingSubtractChecked(
                        currentWeight,
                        range.targetWeight
                    ),
                    adjustmentToNearestBoundary: nearest,
                    adjustmentToTarget: adjustment
                )
            )
        }

        let adjustmentSum = try rebalancingSum(
            categoryMetrics.map(\.adjustmentToTarget),
            currency: input.reportingCurrency
        )
        let targetSum = try rebalancingSum(
            categoryMetrics.map(\.targetValue),
            currency: input.reportingCurrency
        )
        let residual = try total.subtracting(targetSum)
        if adjustmentSum.amount != .zero {
            throw RebalancingUnavailableReason.reconciliationFailed(
                residual: adjustmentSum
            )
        }
        if residual.amount != .zero {
            throw RebalancingUnavailableReason.reconciliationFailed(residual: residual)
        }

        return try RebalancingMetrics(
            totalAssetValue: total,
            selectedValuations: selected,
            appliedExchangeRates: evidence,
            categories: categoryMetrics,
            targetAdjustmentSum: adjustmentSum,
            targetReconciliationResidual: residual
        )
    }

    private func rateEvidence(
        sourceCurrency: Currency,
        reportingCurrency: Currency,
        book: ExchangeRateBook
    ) throws -> AppliedExchangeRateEvidence {
        do {
            switch try book.rateSelection(
                from: sourceCurrency,
                to: reportingCurrency
            ) {
            case .identity:
                return try AppliedExchangeRateEvidence(
                    sourceCurrency: sourceCurrency,
                    reportingCurrency: reportingCurrency,
                    direction: .identity
                )
            case let .direct(rate):
                return try AppliedExchangeRateEvidence(
                    sourceCurrency: sourceCurrency,
                    reportingCurrency: reportingCurrency,
                    direction: .direct,
                    quotedRate: rate.rate,
                    quotedBase: rate.base,
                    quotedQuote: rate.quote,
                    asOf: rate.asOf,
                    source: rate.source
                )
            case let .inverse(rate):
                return try AppliedExchangeRateEvidence(
                    sourceCurrency: sourceCurrency,
                    reportingCurrency: reportingCurrency,
                    direction: .inverse,
                    quotedRate: rate.rate,
                    quotedBase: rate.base,
                    quotedQuote: rate.quote,
                    asOf: rate.asOf,
                    source: rate.source
                )
            }
        } catch let error as ExchangeRateBookError {
            switch error {
            case let .missingRate(base, quote):
                throw RebalancingUnavailableReason.missingExchangeRate(
                    base: base,
                    quote: quote
                )
            default:
                throw RebalancingUnavailableReason.conversionFailed
            }
        } catch let error as RebalancingUnavailableReason {
            throw error
        } catch {
            throw RebalancingUnavailableReason.conversionFailed
        }
    }

    private func largestRemainderTargets(
        total: Money,
        ranges: [CategoryAllocationRange]
    ) throws -> [AssetCategory: Money] {
        let quantum = rebalancingMinorUnit(for: total.currency)
        var allocations: [TargetAllocation] = []
        allocations.reserveCapacity(ranges.count)
        var flooredTotal = Decimal.zero

        for range in ranges {
            let raw = try rebalancingMultiply(total.amount, range.targetWeight)
            var rawForRounding = raw
            var floored = Decimal()
            NSDecimalRound(
                &floored,
                &rawForRounding,
                total.currency.fractionDigits,
                .down
            )
            let remainder = try rebalancingSubtractChecked(raw, floored)
            flooredTotal = try rebalancingAdd(flooredTotal, floored)
            allocations.append(
                TargetAllocation(
                    category: range.category,
                    amount: floored,
                    remainder: remainder
                )
            )
        }

        var residual = try rebalancingSubtractChecked(total.amount, flooredTotal)
        let priority = allocations.indices.sorted { lhs, rhs in
            if allocations[lhs].remainder != allocations[rhs].remainder {
                return allocations[lhs].remainder > allocations[rhs].remainder
            }
            return allocations[lhs].category.rawValue
                < allocations[rhs].category.rawValue
        }
        for index in priority where residual >= quantum {
            allocations[index].amount = try rebalancingAdd(
                allocations[index].amount,
                quantum
            )
            residual = try rebalancingSubtractChecked(residual, quantum)
        }

        let normalizedResidual = try Money(residual, currency: total.currency)
        guard normalizedResidual.amount == .zero else {
            throw RebalancingUnavailableReason.reconciliationFailed(
                residual: normalizedResidual
            )
        }
        return try Dictionary(
            uniqueKeysWithValues: allocations.map {
                ($0.category, try Money($0.amount, currency: total.currency))
            }
        )
    }

    private func unavailable(
        _ input: RebalancingInput,
        _ reason: RebalancingUnavailableReason
    ) -> RebalancingResult {
        result(input: input, outcome: .unavailable(reason: reason))
    }

    private func result(
        input: RebalancingInput,
        outcome: RebalancingOutcome
    ) -> RebalancingResult {
        RebalancingResult(
            input: input,
            outcome: outcome,
            formulaVersion: Self.formulaVersion,
            valuationSelectionPolicyVersion: Self.valuationSelectionPolicyVersion,
            conversionPolicyVersion: Self.conversionPolicyVersion,
            roundingPolicyVersion: Self.roundingPolicyVersion
        )
    }
}

private struct TargetAllocation {
    let category: AssetCategory
    var amount: Decimal
    let remainder: Decimal
}

private struct CategoryCurrencyBucketKey: Hashable {
    let category: AssetCategory
    let currency: Currency
}

private enum RebalancingMoneyErrorCode: String, Codable {
    case currencyMismatch
    case invalidAmount
    case lossOfPrecision
    case underflow
    case overflow
    case divideByZero

    init(_ error: MoneyError) {
        switch error {
        case .currencyMismatch: self = .currencyMismatch
        case .invalidAmount: self = .invalidAmount
        case .lossOfPrecision: self = .lossOfPrecision
        case .underflow: self = .underflow
        case .overflow: self = .overflow
        case .divideByZero: self = .divideByZero
        }
    }

    var moneyError: MoneyError {
        switch self {
        case .currencyMismatch: .currencyMismatch
        case .invalidAmount: .invalidAmount
        case .lossOfPrecision: .lossOfPrecision
        case .underflow: .underflow
        case .overflow: .overflow
        case .divideByZero: .divideByZero
        }
    }
}

private func rebalancingValuationPrecedes(_ lhs: Valuation, _ rhs: Valuation) -> Bool {
    if lhs.assetID != rhs.assetID {
        return lhs.assetID.uuidString < rhs.assetID.uuidString
    }
    if lhs.asOf != rhs.asOf {
        return lhs.asOf < rhs.asOf
    }
    return lhs.id.uuidString < rhs.id.uuidString
}

private func rebalancingRatePrecedes(_ lhs: ExchangeRate, _ rhs: ExchangeRate) -> Bool {
    if lhs.base != rhs.base { return lhs.base.rawValue < rhs.base.rawValue }
    if lhs.quote != rhs.quote { return lhs.quote.rawValue < rhs.quote.rawValue }
    if lhs.asOf != rhs.asOf { return lhs.asOf < rhs.asOf }
    if lhs.source != rhs.source { return lhs.source < rhs.source }
    return lhs.rate.description < rhs.rate.description
}

private func rebalancingValidWeight(_ value: Decimal) -> Bool {
    !value.isNaN && value >= .zero && value <= Decimal(1)
}

private func rebalancingStatus(
    currentWeight: Decimal,
    minimumWeight: Decimal,
    maximumWeight: Decimal
) -> AllocationRangeStatus {
    if currentWeight < minimumWeight { return .belowMinimum }
    if currentWeight > maximumWeight { return .aboveMaximum }
    return .withinRange
}

private func rebalancingMinorUnit(for currency: Currency) -> Decimal {
    var value = Decimal(1)
    var ten = Decimal(10)
    for _ in 0..<currency.fractionDigits {
        var next = Decimal()
        _ = NSDecimalDivide(&next, &value, &ten, .bankers)
        value = next
    }
    return value
}

private func rebalancingRoundedMoney(
    _ amount: Decimal,
    currency: Currency,
    mode: Decimal.RoundingMode
) throws -> Money {
    guard !amount.isNaN else { throw MoneyError.invalidAmount }
    var source = amount
    var rounded = Decimal()
    NSDecimalRound(&rounded, &source, currency.fractionDigits, mode)
    return try Money(rounded, currency: currency)
}

private func rebalancingAdd(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
    try rebalancingCalculate(lhs, rhs, operation: NSDecimalAdd)
}

private func rebalancingSubtractChecked(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
    try rebalancingCalculate(lhs, rhs, operation: NSDecimalSubtract)
}

private func rebalancingSubtract(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
    try? rebalancingSubtractChecked(lhs, rhs)
}

private func rebalancingMultiply(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
    try rebalancingCalculate(
        lhs,
        rhs,
        operation: NSDecimalMultiply,
        acceptsLossOfPrecision: true
    )
}

private func rebalancingDivide(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
    try rebalancingCalculate(
        lhs,
        rhs,
        operation: NSDecimalDivide,
        acceptsLossOfPrecision: true
    )
}

private func rebalancingCalculate(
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

private func rebalancingSum(
    _ values: [Money],
    currency: Currency
) throws -> Money {
    var result = Money.zero(currency: currency)
    for value in values {
        result = try result.adding(value)
    }
    return result
}
