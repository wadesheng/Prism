import Foundation

public enum AnalysisSnapshotError: Error, Equatable, Sendable {
    case invalidReferenceDate
    case referencePredatesLedger
    case invalidStaleAfterDays
    case futureEvidence
    case stressReferenceMismatch
    case stressCurrencyMismatch
    case invalidFormulaManifest
}

public enum AnalysisEvidenceInputError: Error, Equatable, Sendable {
    case tooManyTimeWeightedPeriods(maximum: Int, actual: Int)
    case tooManyMoneyWeightedCashFlows(maximum: Int, actual: Int)
    case tooManyVolatilityObservations(maximum: Int, actual: Int)
    case tooManyDrawdownObservations(maximum: Int, actual: Int)
}

public struct VolatilityEvidenceInput: Codable, Equatable, Sendable {
    public let observations: [PeriodReturnObservation]
    public let frequency: RiskSamplingFrequency
    public let scope: RiskSeriesScope

    public init(
        observations: [PeriodReturnObservation],
        frequency: RiskSamplingFrequency,
        scope: RiskSeriesScope
    ) {
        self.observations = observations.sorted(by: analysisReturnObservationPrecedes)
        self.frequency = frequency
        self.scope = scope
    }

    private enum CodingKeys: String, CodingKey { case observations, frequency, scope }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            observations: try analysisSnapshotDecodeBoundedArray(
                PeriodReturnObservation.self,
                from: container,
                forKey: .observations,
                maximumCount: AnalysisEvidenceInput.maximumRiskObservationCount
            ),
            frequency: try container.decode(
                RiskSamplingFrequency.self,
                forKey: .frequency
            ),
            scope: try container.decode(RiskSeriesScope.self, forKey: .scope)
        )
    }
}

public struct DrawdownEvidenceInput: Codable, Equatable, Sendable {
    public let observations: [PortfolioNetValueObservation]
    public let scope: RiskSeriesScope

    public init(
        observations: [PortfolioNetValueObservation],
        scope: RiskSeriesScope
    ) {
        self.observations = observations.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            return $0.netValue < $1.netValue
        }
        self.scope = scope
    }

    private enum CodingKeys: String, CodingKey { case observations, scope }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            observations: try analysisSnapshotDecodeBoundedArray(
                PortfolioNetValueObservation.self,
                from: container,
                forKey: .observations,
                maximumCount: AnalysisEvidenceInput.maximumRiskObservationCount
            ),
            scope: try container.decode(RiskSeriesScope.self, forKey: .scope)
        )
    }
}

public struct AnalysisEvidenceInput: Codable, Equatable, Sendable {
    public static let maximumTimeWeightedPeriodCount =
        ReturnEngine.maximumTimeWeightedPeriodCount
    public static let maximumMoneyWeightedCashFlowCount =
        ReturnEngine.maximumMoneyWeightedCashFlowCount
    public static let maximumRiskObservationCount = RiskEngine.maximumObservationCount
    public static let empty = AnalysisEvidenceInput()

    public let timeWeightedPeriods: [ReturnSubperiod]?
    public let moneyWeightedCashFlows: [DatedCashFlow]?
    public let volatility: VolatilityEvidenceInput?
    public let drawdown: DrawdownEvidenceInput?
    public let riskContribution: RiskContributionInput?
    public let stressTest: StressTestInput?

    public init(
        timeWeightedPeriods: [ReturnSubperiod]?,
        moneyWeightedCashFlows: [DatedCashFlow]?,
        volatility: VolatilityEvidenceInput?,
        drawdown: DrawdownEvidenceInput?,
        riskContribution: RiskContributionInput?,
        stressTest: StressTestInput?
    ) throws {
        if let count = timeWeightedPeriods?.count,
           count > Self.maximumTimeWeightedPeriodCount {
            throw AnalysisEvidenceInputError.tooManyTimeWeightedPeriods(
                maximum: Self.maximumTimeWeightedPeriodCount,
                actual: count
            )
        }
        if let count = moneyWeightedCashFlows?.count,
           count > Self.maximumMoneyWeightedCashFlowCount {
            throw AnalysisEvidenceInputError.tooManyMoneyWeightedCashFlows(
                maximum: Self.maximumMoneyWeightedCashFlowCount,
                actual: count
            )
        }
        if let count = volatility?.observations.count,
           count > Self.maximumRiskObservationCount {
            throw AnalysisEvidenceInputError.tooManyVolatilityObservations(
                maximum: Self.maximumRiskObservationCount,
                actual: count
            )
        }
        if let count = drawdown?.observations.count,
           count > Self.maximumRiskObservationCount {
            throw AnalysisEvidenceInputError.tooManyDrawdownObservations(
                maximum: Self.maximumRiskObservationCount,
                actual: count
            )
        }
        self.timeWeightedPeriods = timeWeightedPeriods?.sorted(
            by: analysisReturnSubperiodPrecedes
        )
        self.moneyWeightedCashFlows = moneyWeightedCashFlows?.enumerated().sorted {
            if $0.element.date != $1.element.date {
                return $0.element.date < $1.element.date
            }
            if $0.element.amount.currency != $1.element.amount.currency {
                return $0.element.amount.currency.rawValue
                    < $1.element.amount.currency.rawValue
            }
            if $0.element.amount.amount != $1.element.amount.amount {
                return $0.element.amount.amount < $1.element.amount.amount
            }
            return $0.offset < $1.offset
        }.map(\.element)
        self.volatility = volatility.map {
            VolatilityEvidenceInput(
                observations: $0.observations,
                frequency: $0.frequency,
                scope: $0.scope
            )
        }
        self.drawdown = drawdown.map {
            DrawdownEvidenceInput(observations: $0.observations, scope: $0.scope)
        }
        self.riskContribution = riskContribution
        self.stressTest = stressTest
    }

    private init() {
        timeWeightedPeriods = nil
        moneyWeightedCashFlows = nil
        volatility = nil
        drawdown = nil
        riskContribution = nil
        stressTest = nil
    }

    private enum CodingKeys: String, CodingKey {
        case timeWeightedPeriods
        case moneyWeightedCashFlows
        case volatility
        case drawdown
        case riskContribution
        case stressTest
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            timeWeightedPeriods: analysisSnapshotDecodeBoundedArrayIfPresent(
                ReturnSubperiod.self,
                from: container,
                forKey: .timeWeightedPeriods,
                maximumCount: Self.maximumTimeWeightedPeriodCount
            ),
            moneyWeightedCashFlows: analysisSnapshotDecodeBoundedArrayIfPresent(
                DatedCashFlow.self,
                from: container,
                forKey: .moneyWeightedCashFlows,
                maximumCount: Self.maximumMoneyWeightedCashFlowCount
            ),
            volatility: container.decodeIfPresent(
                VolatilityEvidenceInput.self,
                forKey: .volatility
            ),
            drawdown: container.decodeIfPresent(
                DrawdownEvidenceInput.self,
                forKey: .drawdown
            ),
            riskContribution: container.decodeIfPresent(
                RiskContributionInput.self,
                forKey: .riskContribution
            ),
            stressTest: container.decodeIfPresent(
                StressTestInput.self,
                forKey: .stressTest
            )
        )
    }
}

public enum AnalysisFormulaID: String, CaseIterable, Codable, Hashable, Sendable {
    case portfolioAnalysis
    case financialHealth
    case profitLoss
    case timeWeightedReturn
    case moneyWeightedReturn
    case volatility
    case drawdown
    case concentration
    case riskContribution
    case riskContributionAlignment
    case goalProjection
    case goalSchedule
    case rebalancing
    case rebalancingValuationSelection
    case rebalancingConversion
    case rebalancingRounding
    case stressTest
    case stressLiquidity
    case stressGoalGap
    case stressDebtPayment
}

public struct AnalysisFormulaBinding: Codable, Equatable, Hashable, Sendable {
    public let id: AnalysisFormulaID
    public let version: String
}

public struct AnalysisFormulaManifest: Codable, Equatable, Sendable {
    public let bindings: [AnalysisFormulaBinding]

    public static var current: Self {
        Self(validatedBindings: AnalysisFormulaID.allCases.map {
            AnalysisFormulaBinding(id: $0, version: $0.currentVersion)
        })
    }

    private init(validatedBindings: [AnalysisFormulaBinding]) {
        bindings = validatedBindings
    }

    public func version(for id: AnalysisFormulaID) -> String? {
        bindings.first { $0.id == id }?.version
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        if let count = container.count, count > AnalysisFormulaID.allCases.count {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: decoder.codingPath,
                    debugDescription: "The analysis formula manifest is oversized."
                )
            )
        }
        var encoded: [AnalysisFormulaBinding] = []
        encoded.reserveCapacity(
            min(container.count ?? 0, AnalysisFormulaID.allCases.count)
        )
        while !container.isAtEnd, encoded.count <= AnalysisFormulaID.allCases.count {
            encoded.append(try container.decode(AnalysisFormulaBinding.self))
        }
        guard encoded == Self.current.bindings else {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: decoder.codingPath,
                    debugDescription: "The analysis formula manifest is not current."
                )
            )
        }
        self = .current
    }

    public func encode(to encoder: Encoder) throws {
        guard self == .current else {
            throw AnalysisSnapshotError.invalidFormulaManifest
        }
        var container = encoder.unkeyedContainer()
        for binding in bindings {
            try container.encode(binding)
        }
    }
}

public struct AnalysisSnapshot: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public let formatVersion: Int
    public let ledgerRevision: Int
    public let ledgerUpdatedAt: Date
    public let referenceDate: Date
    public let staleAfterDays: Int
    public let portfolioInput: PortfolioAnalysisInput
    public let evidence: AnalysisEvidenceInput
    public let selectedExchangeRates: [AppliedExchangeRateEvidence]
    public let qualityIssues: [DataQualityIssue]
    public let formulaManifest: AnalysisFormulaManifest

    public var reportingCurrency: Currency { portfolioInput.reportingCurrency }

    public init(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        staleAfterDays: Int,
        evidence: AnalysisEvidenceInput
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(referenceDate) else {
            throw AnalysisSnapshotError.invalidReferenceDate
        }
        guard referenceDate >= ledger.updatedAt else {
            throw AnalysisSnapshotError.referencePredatesLedger
        }
        guard staleAfterDays >= 0 else {
            throw AnalysisSnapshotError.invalidStaleAfterDays
        }
        try Self.validateEvidence(
            evidence,
            referenceDate: referenceDate,
            reportingCurrency: ledger.reportingCurrency
        )

        let portfolioInput = try PortfolioAnalysisInput(
            portfolio: ledger.portfolio,
            analysisInputState: ledger.analysisInputState,
            reportingCurrency: ledger.reportingCurrency,
            exchangeRateBook: ledger.exchangeRateBook,
            asOf: referenceDate,
            reconciliationAdjustedAssetIDs: Set(
                ledger.positionReconciliationAdjustmentHistory
                    .positionAdjustments.filter {
                        let status = ledger
                            .reconciliationWorkflowHistory.status(
                                for: $0.reconciliationRecordID
                            )
                        return status != .undone
                            && status != .superseded
                    }.map(\.assetID)
                    + ledger.positionReconciliationAdjustmentHistory
                        .costBasisAdjustments.filter {
                            let status = ledger
                                .reconciliationWorkflowHistory.status(
                                    for: $0.reconciliationRecordID
                                )
                            return status != .undone
                                && status != .superseded
                        }.map(\.assetID)
            )
        )
        let qualityIssues = try DataQualityEvaluator(
            referenceDate: referenceDate,
            staleAfterDays: staleAfterDays
        ).evaluate(
            portfolio: portfolioInput.portfolio,
            reportingCurrency: ledger.reportingCurrency,
            exchangeRateBook: portfolioInput.exchangeRateBook
        )

        formatVersion = Self.currentFormatVersion
        ledgerRevision = ledger.revision
        ledgerUpdatedAt = ledger.updatedAt
        self.referenceDate = referenceDate
        self.staleAfterDays = staleAfterDays
        self.portfolioInput = portfolioInput
        self.evidence = try AnalysisEvidenceInput(
            timeWeightedPeriods: evidence.timeWeightedPeriods,
            moneyWeightedCashFlows: evidence.moneyWeightedCashFlows,
            volatility: evidence.volatility,
            drawdown: evidence.drawdown,
            riskContribution: evidence.riskContribution,
            stressTest: evidence.stressTest
        )
        selectedExchangeRates = try Self.selectedRates(for: portfolioInput)
        self.qualityIssues = qualityIssues
        formulaManifest = .current
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion
        case ledgerRevision
        case ledgerUpdatedAt
        case referenceDate
        case staleAfterDays
        case portfolioInput
        case evidence
        case selectedExchangeRates
        case qualityIssues
        case formulaManifest
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let formatVersion = try container.decode(Int.self, forKey: .formatVersion)
        guard formatVersion == Self.currentFormatVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .formatVersion,
                in: container,
                debugDescription: "Unsupported analysis snapshot version."
            )
        }
        let portfolioInput = try container.decode(
            PortfolioAnalysisInput.self,
            forKey: .portfolioInput
        )
        let ledger = try LedgerSnapshot(
            portfolio: portfolioInput.portfolio,
            exchangeRateBook: portfolioInput.exchangeRateBook,
            reportingCurrency: portfolioInput.reportingCurrency,
            analysisInputState: portfolioInput.analysisInputState,
            revision: container.decode(Int.self, forKey: .ledgerRevision),
            updatedAt: container.decode(Date.self, forKey: .ledgerUpdatedAt)
        )
        let derived = try Self(
            ledger: ledger,
            referenceDate: container.decode(Date.self, forKey: .referenceDate),
            staleAfterDays: container.decode(Int.self, forKey: .staleAfterDays),
            evidence: container.decode(AnalysisEvidenceInput.self, forKey: .evidence)
        )
        guard try analysisSnapshotDecodeBoundedArray(
            AppliedExchangeRateEvidence.self,
            from: container,
            forKey: .selectedExchangeRates,
            maximumCount: Currency.allCases.count
        ) == derived.selectedExchangeRates,
        try analysisSnapshotDecodeBoundedArray(
            DataQualityIssue.self,
            from: container,
            forKey: .qualityIssues,
            maximumCount: PortfolioAnalysisInput.maximumAssetCount * 3
                + PortfolioAnalysisInput.maximumLiabilityCount
        )
            == derived.qualityIssues,
        try container.decode(AnalysisFormulaManifest.self, forKey: .formulaManifest)
            == derived.formulaManifest else {
            throw DecodingError.dataCorruptedError(
                forKey: .formulaManifest,
                in: container,
                debugDescription: "Snapshot derived evidence was modified."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let ledger = try LedgerSnapshot(
            portfolio: portfolioInput.portfolio,
            exchangeRateBook: portfolioInput.exchangeRateBook,
            reportingCurrency: portfolioInput.reportingCurrency,
            analysisInputState: portfolioInput.analysisInputState,
            revision: ledgerRevision,
            updatedAt: ledgerUpdatedAt
        )
        guard self == (try Self(
            ledger: ledger,
            referenceDate: referenceDate,
            staleAfterDays: staleAfterDays,
            evidence: evidence
        )) else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "Snapshot does not match its ledger evidence."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(formatVersion, forKey: .formatVersion)
        try container.encode(ledgerRevision, forKey: .ledgerRevision)
        try container.encode(ledgerUpdatedAt, forKey: .ledgerUpdatedAt)
        try container.encode(referenceDate, forKey: .referenceDate)
        try container.encode(staleAfterDays, forKey: .staleAfterDays)
        try container.encode(portfolioInput, forKey: .portfolioInput)
        try container.encode(evidence, forKey: .evidence)
        try container.encode(selectedExchangeRates, forKey: .selectedExchangeRates)
        try container.encode(qualityIssues, forKey: .qualityIssues)
        try container.encode(formulaManifest, forKey: .formulaManifest)
    }

    private static func validateEvidence(
        _ evidence: AnalysisEvidenceInput,
        referenceDate: Date,
        reportingCurrency: Currency
    ) throws {
        if evidence.timeWeightedPeriods?.contains(where: { $0.end > referenceDate }) == true
            || evidence.moneyWeightedCashFlows?.contains(where: {
                $0.date > referenceDate
            }) == true
            || evidence.volatility?.observations.contains(where: {
                $0.end > referenceDate
            }) == true
            || evidence.drawdown?.observations.contains(where: {
                $0.date > referenceDate
            }) == true
            || (evidence.riskContribution?.asOf ?? referenceDate) > referenceDate
            || evidence.riskContribution?.series.contains(where: { series in
                series.observations.contains { $0.end > referenceDate }
            }) == true
            || evidence.stressTest?.assets.contains(where: {
                ($0.valuationAsOf ?? referenceDate) > referenceDate
            }) == true
            || evidence.stressTest?.fxRates.contains(where: {
                $0.asOf > referenceDate
            }) == true {
            throw AnalysisSnapshotError.futureEvidence
        }
        if let stress = evidence.stressTest {
            guard stress.referenceDate == referenceDate else {
                throw AnalysisSnapshotError.stressReferenceMismatch
            }
            guard stress.reportingCurrency == reportingCurrency else {
                throw AnalysisSnapshotError.stressCurrencyMismatch
            }
        }
    }

    private static func selectedRates(
        for input: PortfolioAnalysisInput
    ) throws -> [AppliedExchangeRateEvidence] {
        var currencies = Set(input.portfolio.activeAssets.map(\.currency))
        currencies.formUnion(
            input.portfolio.activeLiabilities.map(\.balance.currency)
        )
        currencies.insert(input.reportingCurrency)
        return try currencies.sorted { $0.rawValue < $1.rawValue }.compactMap { source in
            do {
                switch try input.exchangeRateBook.rateSelection(
                    from: source,
                    to: input.reportingCurrency
                ) {
                case .identity:
                    return try AppliedExchangeRateEvidence(
                        sourceCurrency: source,
                        reportingCurrency: input.reportingCurrency,
                        direction: .identity
                    )
                case let .direct(rate):
                    return try AppliedExchangeRateEvidence(
                        sourceCurrency: source,
                        reportingCurrency: input.reportingCurrency,
                        direction: .direct,
                        quotedRate: rate.rate,
                        quotedBase: rate.base,
                        quotedQuote: rate.quote,
                        asOf: rate.asOf,
                        source: rate.source
                    )
                case let .inverse(rate):
                    return try AppliedExchangeRateEvidence(
                        sourceCurrency: source,
                        reportingCurrency: input.reportingCurrency,
                        direction: .inverse,
                        quotedRate: rate.rate,
                        quotedBase: rate.base,
                        quotedQuote: rate.quote,
                        asOf: rate.asOf,
                        source: rate.source
                    )
                }
            } catch ExchangeRateBookError.missingRate {
                return nil
            }
        }
    }
}

private extension AnalysisFormulaID {
    var currentVersion: String {
        switch self {
        case .portfolioAnalysis: PortfolioAnalysisEngine.formulaVersion
        case .financialHealth: FinancialHealthEngine.formulaVersion
        case .profitLoss: ProfitLossEngine.formulaVersion
        case .timeWeightedReturn: ReturnEngine.timeWeightedFormulaVersion
        case .moneyWeightedReturn: ReturnEngine.moneyWeightedFormulaVersion
        case .volatility: RiskEngine.volatilityFormulaVersion
        case .drawdown: RiskEngine.drawdownFormulaVersion
        case .concentration: RiskEngine.concentrationFormulaVersion
        case .riskContribution: RiskContributionEngine.formulaVersion
        case .riskContributionAlignment: RiskContributionEngine.alignmentPolicyVersion
        case .goalProjection: GoalProjectionEngine.formulaVersion
        case .goalSchedule: GoalProjectionEngine.schedulePolicyVersion
        case .rebalancing: RebalancingEngine.formulaVersion
        case .rebalancingValuationSelection:
            RebalancingEngine.valuationSelectionPolicyVersion
        case .rebalancingConversion: RebalancingEngine.conversionPolicyVersion
        case .rebalancingRounding: RebalancingEngine.roundingPolicyVersion
        case .stressTest: StressTestEngine.formulaVersion
        case .stressLiquidity: StressTestEngine.liquidityPolicyVersion
        case .stressGoalGap: StressTestEngine.goalGapPolicyVersion
        case .stressDebtPayment: StressTestEngine.debtPaymentPolicyVersion
        }
    }
}

private func analysisReturnObservationPrecedes(
    _ lhs: PeriodReturnObservation,
    _ rhs: PeriodReturnObservation
) -> Bool {
    if lhs.start != rhs.start { return lhs.start < rhs.start }
    if lhs.end != rhs.end { return lhs.end < rhs.end }
    return lhs.returnRate < rhs.returnRate
}

private func analysisReturnSubperiodPrecedes(
    _ lhs: ReturnSubperiod,
    _ rhs: ReturnSubperiod
) -> Bool {
    if lhs.start != rhs.start { return lhs.start < rhs.start }
    if lhs.end != rhs.end { return lhs.end < rhs.end }
    if lhs.currency != rhs.currency {
        return lhs.currency.rawValue < rhs.currency.rawValue
    }
    if lhs.openingValue.amount != rhs.openingValue.amount {
        return lhs.openingValue.amount < rhs.openingValue.amount
    }
    if lhs.closingValue.amount != rhs.closingValue.amount {
        return lhs.closingValue.amount < rhs.closingValue.amount
    }
    return lhs.netExternalCashFlow.amount < rhs.netExternalCashFlow.amount
}

private func analysisSnapshotDecodeBoundedArrayIfPresent<
    Element: Decodable,
    Key: CodingKey
>(
    _ type: Element.Type,
    from container: KeyedDecodingContainer<Key>,
    forKey key: Key,
    maximumCount: Int
) throws -> [Element]? {
    guard container.contains(key), try !container.decodeNil(forKey: key) else {
        return nil
    }
    return try analysisSnapshotDecodeBoundedArray(
        type,
        from: container,
        forKey: key,
        maximumCount: maximumCount
    )
}

private func analysisSnapshotDecodeBoundedArray<Element: Decodable, Key: CodingKey>(
    _ type: Element.Type,
    from container: KeyedDecodingContainer<Key>,
    forKey key: Key,
    maximumCount: Int
) throws -> [Element] {
    let nestedDecoder = try container.superDecoder(forKey: key)
    var nested = try nestedDecoder.unkeyedContainer()
    if let count = nested.count, count > maximumCount {
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: container,
            debugDescription: "The analysis evidence collection exceeds its limit."
        )
    }
    var values: [Element] = []
    values.reserveCapacity(min(nested.count ?? 0, maximumCount))
    while !nested.isAtEnd, values.count <= maximumCount {
        values.append(try nested.decode(type))
    }
    guard nested.isAtEnd, values.count <= maximumCount else {
        throw DecodingError.dataCorruptedError(
            forKey: key,
            in: container,
            debugDescription: "The analysis evidence collection exceeds its limit."
        )
    }
    return values
}
