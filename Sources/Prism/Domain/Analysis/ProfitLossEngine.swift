import Foundation

public enum PositionHistoryCoverage: String, Codable, Hashable, Sendable {
    case completeFromInception
    case incomplete
}

public enum PositionCostBasisPolicy: String, Codable, Hashable, Sendable {
    case analyticsAverageCostV1 = "analytics-average-cost-v1"

    public var isSuitableForTaxReporting: Bool {
        false
    }
}

private enum ProfitLossMoneyErrorCode: String, Codable {
    case currencyMismatch
    case invalidAmount
    case lossOfPrecision
    case underflow
    case overflow
    case divideByZero

    init(_ error: MoneyError) {
        switch error {
        case .currencyMismatch:
            self = .currencyMismatch
        case .invalidAmount:
            self = .invalidAmount
        case .lossOfPrecision:
            self = .lossOfPrecision
        case .underflow:
            self = .underflow
        case .overflow:
            self = .overflow
        case .divideByZero:
            self = .divideByZero
        }
    }

    var moneyError: MoneyError {
        switch self {
        case .currencyMismatch:
            .currencyMismatch
        case .invalidAmount:
            .invalidAmount
        case .lossOfPrecision:
            .lossOfPrecision
        case .underflow:
            .underflow
        case .overflow:
            .overflow
        case .divideByZero:
            .divideByZero
        }
    }
}

public enum ProfitLossUnavailableReason: Codable, Equatable, Sendable {
    case incompleteTransactionHistory
    case missingCostBasis
    case invalidCostBasis
    case missingTransactionHistory
    case missingCurrentQuantity
    case invalidCurrentQuantity
    case duplicateTransactionID(UUID)
    case duplicateTransactionOrder(date: FinancialDate, sameDayOrder: UInt32)
    case transactionAssetMismatch(transactionID: UUID, expected: UUID, actual: UUID)
    case currencyMismatch(transactionID: UUID?, expected: Currency, actual: Currency)
    case oversell(transactionID: UUID, available: Decimal, attempted: Decimal)
    case quantityMismatch(recorded: Decimal, calculated: Decimal)
    case missingCurrentValuation
    case invalidCurrentValuationDate
    case invalidCurrentValuationValue
    case inconsistentRecordedPosition
    case valuationAssetMismatch(expected: UUID, actual: UUID)
    case valuationCurrencyMismatch(expected: Currency, actual: Currency)
    case valuationPredatesLatestTransaction
    case nonZeroValuationForClosedPosition
    case calculation(MoneyError)

    private enum Kind: String, Codable {
        case incompleteTransactionHistory
        case missingCostBasis
        case invalidCostBasis
        case missingTransactionHistory
        case missingCurrentQuantity
        case invalidCurrentQuantity
        case duplicateTransactionID
        case duplicateTransactionOrder
        case transactionAssetMismatch
        case currencyMismatch
        case oversell
        case quantityMismatch
        case missingCurrentValuation
        case invalidCurrentValuationDate
        case invalidCurrentValuationValue
        case inconsistentRecordedPosition
        case valuationAssetMismatch
        case valuationCurrencyMismatch
        case valuationPredatesLatestTransaction
        case nonZeroValuationForClosedPosition
        case calculation
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case transactionID
        case date
        case sameDayOrder
        case expectedID
        case actualID
        case expectedCurrency
        case actualCurrency
        case available
        case attempted
        case recorded
        case calculated
        case error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .incompleteTransactionHistory:
            self = .incompleteTransactionHistory
        case .missingCostBasis:
            self = .missingCostBasis
        case .invalidCostBasis:
            self = .invalidCostBasis
        case .missingTransactionHistory:
            self = .missingTransactionHistory
        case .missingCurrentQuantity:
            self = .missingCurrentQuantity
        case .invalidCurrentQuantity:
            self = .invalidCurrentQuantity
        case .duplicateTransactionID:
            self = .duplicateTransactionID(
                try container.decode(UUID.self, forKey: .transactionID)
            )
        case .duplicateTransactionOrder:
            self = .duplicateTransactionOrder(
                date: try container.decode(FinancialDate.self, forKey: .date),
                sameDayOrder: try container.decode(UInt32.self, forKey: .sameDayOrder)
            )
        case .transactionAssetMismatch:
            let expected = try container.decode(UUID.self, forKey: .expectedID)
            let actual = try container.decode(UUID.self, forKey: .actualID)
            guard expected != actual else {
                throw DecodingError.dataCorruptedError(
                    forKey: .actualID,
                    in: container,
                    debugDescription: "An asset mismatch must contain distinct identifiers."
                )
            }
            self = .transactionAssetMismatch(
                transactionID: try container.decode(UUID.self, forKey: .transactionID),
                expected: expected,
                actual: actual
            )
        case .currencyMismatch:
            let expected = try container.decode(Currency.self, forKey: .expectedCurrency)
            let actual = try container.decode(Currency.self, forKey: .actualCurrency)
            guard expected != actual else {
                throw DecodingError.dataCorruptedError(
                    forKey: .actualCurrency,
                    in: container,
                    debugDescription: "A currency mismatch must contain distinct currencies."
                )
            }
            self = .currencyMismatch(
                transactionID: try container.decodeIfPresent(UUID.self, forKey: .transactionID),
                expected: expected,
                actual: actual
            )
        case .oversell:
            let available = try container.decode(Decimal.self, forKey: .available)
            let attempted = try container.decode(Decimal.self, forKey: .attempted)
            guard !available.isNaN,
                  !attempted.isNaN,
                  available >= .zero,
                  attempted > available else {
                throw DecodingError.dataCorruptedError(
                    forKey: .attempted,
                    in: container,
                    debugDescription: "An oversell reason must contain coherent quantities."
                )
            }
            self = .oversell(
                transactionID: try container.decode(UUID.self, forKey: .transactionID),
                available: available,
                attempted: attempted
            )
        case .quantityMismatch:
            let recorded = try container.decode(Decimal.self, forKey: .recorded)
            let calculated = try container.decode(Decimal.self, forKey: .calculated)
            guard !recorded.isNaN,
                  !calculated.isNaN,
                  recorded >= .zero,
                  calculated >= .zero,
                  recorded != calculated else {
                throw DecodingError.dataCorruptedError(
                    forKey: .calculated,
                    in: container,
                    debugDescription: "A quantity mismatch must contain distinct valid quantities."
                )
            }
            self = .quantityMismatch(recorded: recorded, calculated: calculated)
        case .missingCurrentValuation:
            self = .missingCurrentValuation
        case .invalidCurrentValuationDate:
            self = .invalidCurrentValuationDate
        case .invalidCurrentValuationValue:
            self = .invalidCurrentValuationValue
        case .inconsistentRecordedPosition:
            self = .inconsistentRecordedPosition
        case .valuationAssetMismatch:
            let expected = try container.decode(UUID.self, forKey: .expectedID)
            let actual = try container.decode(UUID.self, forKey: .actualID)
            guard expected != actual else {
                throw DecodingError.dataCorruptedError(
                    forKey: .actualID,
                    in: container,
                    debugDescription: "A valuation mismatch must contain distinct identifiers."
                )
            }
            self = .valuationAssetMismatch(expected: expected, actual: actual)
        case .valuationCurrencyMismatch:
            let expected = try container.decode(Currency.self, forKey: .expectedCurrency)
            let actual = try container.decode(Currency.self, forKey: .actualCurrency)
            guard expected != actual else {
                throw DecodingError.dataCorruptedError(
                    forKey: .actualCurrency,
                    in: container,
                    debugDescription: "A valuation mismatch must contain distinct currencies."
                )
            }
            self = .valuationCurrencyMismatch(expected: expected, actual: actual)
        case .valuationPredatesLatestTransaction:
            self = .valuationPredatesLatestTransaction
        case .nonZeroValuationForClosedPosition:
            self = .nonZeroValuationForClosedPosition
        case .calculation:
            self = .calculation(
                try container.decode(ProfitLossMoneyErrorCode.self, forKey: .error).moneyError
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .incompleteTransactionHistory:
            try container.encode(Kind.incompleteTransactionHistory, forKey: .kind)
        case .missingCostBasis:
            try container.encode(Kind.missingCostBasis, forKey: .kind)
        case .invalidCostBasis:
            try container.encode(Kind.invalidCostBasis, forKey: .kind)
        case .missingTransactionHistory:
            try container.encode(Kind.missingTransactionHistory, forKey: .kind)
        case .missingCurrentQuantity:
            try container.encode(Kind.missingCurrentQuantity, forKey: .kind)
        case .invalidCurrentQuantity:
            try container.encode(Kind.invalidCurrentQuantity, forKey: .kind)
        case let .duplicateTransactionID(id):
            try container.encode(Kind.duplicateTransactionID, forKey: .kind)
            try container.encode(id, forKey: .transactionID)
        case let .duplicateTransactionOrder(date, order):
            try container.encode(Kind.duplicateTransactionOrder, forKey: .kind)
            try container.encode(date, forKey: .date)
            try container.encode(order, forKey: .sameDayOrder)
        case let .transactionAssetMismatch(transactionID, expected, actual):
            guard expected != actual else {
                throw Self.invalidEncoding(self, encoder: encoder)
            }
            try container.encode(Kind.transactionAssetMismatch, forKey: .kind)
            try container.encode(transactionID, forKey: .transactionID)
            try container.encode(expected, forKey: .expectedID)
            try container.encode(actual, forKey: .actualID)
        case let .currencyMismatch(transactionID, expected, actual):
            guard expected != actual else {
                throw Self.invalidEncoding(self, encoder: encoder)
            }
            try container.encode(Kind.currencyMismatch, forKey: .kind)
            try container.encodeIfPresent(transactionID, forKey: .transactionID)
            try container.encode(expected, forKey: .expectedCurrency)
            try container.encode(actual, forKey: .actualCurrency)
        case let .oversell(transactionID, available, attempted):
            guard !available.isNaN,
                  !attempted.isNaN,
                  available >= .zero,
                  attempted > available else {
                throw Self.invalidEncoding(self, encoder: encoder)
            }
            try container.encode(Kind.oversell, forKey: .kind)
            try container.encode(transactionID, forKey: .transactionID)
            try container.encode(available, forKey: .available)
            try container.encode(attempted, forKey: .attempted)
        case let .quantityMismatch(recorded, calculated):
            guard !recorded.isNaN,
                  !calculated.isNaN,
                  recorded >= .zero,
                  calculated >= .zero,
                  recorded != calculated else {
                throw Self.invalidEncoding(self, encoder: encoder)
            }
            try container.encode(Kind.quantityMismatch, forKey: .kind)
            try container.encode(recorded, forKey: .recorded)
            try container.encode(calculated, forKey: .calculated)
        case .missingCurrentValuation:
            try container.encode(Kind.missingCurrentValuation, forKey: .kind)
        case .invalidCurrentValuationDate:
            try container.encode(Kind.invalidCurrentValuationDate, forKey: .kind)
        case .invalidCurrentValuationValue:
            try container.encode(Kind.invalidCurrentValuationValue, forKey: .kind)
        case .inconsistentRecordedPosition:
            try container.encode(Kind.inconsistentRecordedPosition, forKey: .kind)
        case let .valuationAssetMismatch(expected, actual):
            guard expected != actual else {
                throw Self.invalidEncoding(self, encoder: encoder)
            }
            try container.encode(Kind.valuationAssetMismatch, forKey: .kind)
            try container.encode(expected, forKey: .expectedID)
            try container.encode(actual, forKey: .actualID)
        case let .valuationCurrencyMismatch(expected, actual):
            guard expected != actual else {
                throw Self.invalidEncoding(self, encoder: encoder)
            }
            try container.encode(Kind.valuationCurrencyMismatch, forKey: .kind)
            try container.encode(expected, forKey: .expectedCurrency)
            try container.encode(actual, forKey: .actualCurrency)
        case .valuationPredatesLatestTransaction:
            try container.encode(Kind.valuationPredatesLatestTransaction, forKey: .kind)
        case .nonZeroValuationForClosedPosition:
            try container.encode(Kind.nonZeroValuationForClosedPosition, forKey: .kind)
        case let .calculation(error):
            try container.encode(Kind.calculation, forKey: .kind)
            try container.encode(ProfitLossMoneyErrorCode(error), forKey: .error)
        }
    }

    private static func invalidEncoding(
        _ value: ProfitLossUnavailableReason,
        encoder: Encoder
    ) -> EncodingError {
        .invalidValue(
            value,
            EncodingError.Context(
                codingPath: encoder.codingPath,
                debugDescription: "The unavailable reason contains incoherent associated values."
            )
        )
    }
}

public enum ProfitLossMoneyValue: Codable, Equatable, Sendable {
    case available(Money)
    case unavailable(reason: ProfitLossUnavailableReason)

    private enum Kind: String, Codable {
        case available
        case unavailable
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case money
        case reason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            self = .available(try container.decode(Money.self, forKey: .money))
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(ProfitLossUnavailableReason.self, forKey: .reason)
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

public struct ProfitLossResult: Codable, Equatable, Sendable {
    public let assetID: UUID
    public let currency: Currency
    public let recordedQuantity: Decimal?
    public let recordedCostBasis: Money?
    public let historyCoverage: PositionHistoryCoverage
    public let orderedTransactions: [PositionTransaction]
    public let currentValuation: Valuation?
    public let costBasisPolicy: PositionCostBasisPolicy
    public let formulaVersion: String
    public let remainingQuantity: Decimal?
    public let remainingCostBasis: Money?
    public let costOfQuantitySold: ProfitLossMoneyValue
    public let realizedProfitLoss: ProfitLossMoneyValue
    public let unrealizedProfitLoss: ProfitLossMoneyValue
    public let totalProfitLoss: ProfitLossMoneyValue

    fileprivate init(
        assetID: UUID,
        currency: Currency,
        recordedQuantity: Decimal?,
        recordedCostBasis: Money?,
        historyCoverage: PositionHistoryCoverage,
        orderedTransactions: [PositionTransaction],
        currentValuation: Valuation?,
        costBasisPolicy: PositionCostBasisPolicy,
        formulaVersion: String,
        remainingQuantity: Decimal?,
        remainingCostBasis: Money?,
        costOfQuantitySold: ProfitLossMoneyValue,
        realizedProfitLoss: ProfitLossMoneyValue,
        unrealizedProfitLoss: ProfitLossMoneyValue,
        totalProfitLoss: ProfitLossMoneyValue
    ) {
        self.assetID = assetID
        self.currency = currency
        self.recordedQuantity = recordedQuantity
        self.recordedCostBasis = recordedCostBasis
        self.historyCoverage = historyCoverage
        self.orderedTransactions = orderedTransactions
        self.currentValuation = currentValuation
        self.costBasisPolicy = costBasisPolicy
        self.formulaVersion = formulaVersion
        self.remainingQuantity = remainingQuantity
        self.remainingCostBasis = remainingCostBasis
        self.costOfQuantitySold = costOfQuantitySold
        self.realizedProfitLoss = realizedProfitLoss
        self.unrealizedProfitLoss = unrealizedProfitLoss
        self.totalProfitLoss = totalProfitLoss
    }

    private enum CodingKeys: String, CodingKey {
        case assetID
        case currency
        case recordedQuantity
        case recordedCostBasis
        case historyCoverage
        case orderedTransactions
        case currentValuation
        case costBasisPolicy
        case formulaVersion
        case remainingQuantity
        case remainingCostBasis
        case costOfQuantitySold
        case realizedProfitLoss
        case unrealizedProfitLoss
        case totalProfitLoss
    }

    public init(from decoder: Decoder) throws {
        try self.init(
            from: decoder,
            maximumTransactionCountForAsset: { _ in
                ProfitLossEngine.maximumTransactionCount
            }
        )
    }

    init(
        from decoder: Decoder,
        expectedTransactionCounts: [UUID: Int],
        remainingTransactionBudget: Int
    ) throws {
        try self.init(
            from: decoder,
            maximumTransactionCountForAsset: { assetID in
                min(expectedTransactionCounts[assetID] ?? 0, remainingTransactionBudget)
            }
        )
    }

    private init(
        from decoder: Decoder,
        maximumTransactionCountForAsset: (UUID) -> Int
    ) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let assetID = try container.decode(UUID.self, forKey: .assetID)
        let encoded = Self(
            assetID: assetID,
            currency: try container.decode(Currency.self, forKey: .currency),
            recordedQuantity: try container.decodeIfPresent(Decimal.self, forKey: .recordedQuantity),
            recordedCostBasis: try container.decodeIfPresent(Money.self, forKey: .recordedCostBasis),
            historyCoverage: try container.decode(
                PositionHistoryCoverage.self,
                forKey: .historyCoverage
            ),
            orderedTransactions: try prismDecodeBoundedArray(
                PositionTransaction.self,
                from: container,
                forKey: .orderedTransactions,
                maximumCount: maximumTransactionCountForAsset(assetID),
                description: "The P&L transaction collection exceeds its limit."
            ),
            currentValuation: try container.decodeIfPresent(
                Valuation.self,
                forKey: .currentValuation
            ),
            costBasisPolicy: try container.decode(
                PositionCostBasisPolicy.self,
                forKey: .costBasisPolicy
            ),
            formulaVersion: try container.decode(String.self, forKey: .formulaVersion),
            remainingQuantity: try container.decodeIfPresent(
                Decimal.self,
                forKey: .remainingQuantity
            ),
            remainingCostBasis: try container.decodeIfPresent(
                Money.self,
                forKey: .remainingCostBasis
            ),
            costOfQuantitySold: try container.decode(
                ProfitLossMoneyValue.self,
                forKey: .costOfQuantitySold
            ),
            realizedProfitLoss: try container.decode(
                ProfitLossMoneyValue.self,
                forKey: .realizedProfitLoss
            ),
            unrealizedProfitLoss: try container.decode(
                ProfitLossMoneyValue.self,
                forKey: .unrealizedProfitLoss
            ),
            totalProfitLoss: try container.decode(
                ProfitLossMoneyValue.self,
                forKey: .totalProfitLoss
            )
        )
        let derived = ProfitLossEngine().analyzeSource(
            assetID: encoded.assetID,
            currency: encoded.currency,
            recordedQuantity: encoded.recordedQuantity,
            recordedCostBasis: encoded.recordedCostBasis,
            historyCoverage: encoded.historyCoverage,
            transactions: encoded.orderedTransactions,
            currentValuation: encoded.currentValuation
        )
        guard encoded == derived else {
            throw DecodingError.dataCorruptedError(
                forKey: .totalProfitLoss,
                in: container,
                debugDescription: "The encoded P&L result does not match its source facts."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let derived = ProfitLossEngine().analyzeSource(
            assetID: assetID,
            currency: currency,
            recordedQuantity: recordedQuantity,
            recordedCostBasis: recordedCostBasis,
            historyCoverage: historyCoverage,
            transactions: orderedTransactions,
            currentValuation: currentValuation
        )
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "A P&L result must match its source facts."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(assetID, forKey: .assetID)
        try container.encode(currency, forKey: .currency)
        try container.encodeIfPresent(recordedQuantity, forKey: .recordedQuantity)
        try container.encodeIfPresent(recordedCostBasis, forKey: .recordedCostBasis)
        try container.encode(historyCoverage, forKey: .historyCoverage)
        try container.encode(orderedTransactions, forKey: .orderedTransactions)
        try container.encodeIfPresent(currentValuation, forKey: .currentValuation)
        try container.encode(costBasisPolicy, forKey: .costBasisPolicy)
        try container.encode(formulaVersion, forKey: .formulaVersion)
        try container.encodeIfPresent(remainingQuantity, forKey: .remainingQuantity)
        try container.encodeIfPresent(remainingCostBasis, forKey: .remainingCostBasis)
        try container.encode(costOfQuantitySold, forKey: .costOfQuantitySold)
        try container.encode(realizedProfitLoss, forKey: .realizedProfitLoss)
        try container.encode(unrealizedProfitLoss, forKey: .unrealizedProfitLoss)
        try container.encode(totalProfitLoss, forKey: .totalProfitLoss)
    }
}

public struct ProfitLossEngine: Sendable {
    public static let maximumTransactionCount = AnalysisInputState.maximumTransactionCount
    public static let formulaVersion = "profit-loss-v1"
    public static let costBasisPolicy = PositionCostBasisPolicy.analyticsAverageCostV1

    private struct TransactionOrderKey: Hashable {
        let date: FinancialDate
        let sameDayOrder: UInt32
    }

    public init() {}

    public func analyze<S: Sequence>(
        asset: Asset,
        historyCoverage: PositionHistoryCoverage,
        transactions: S,
        currentValuation: Valuation?
    ) -> ProfitLossResult where S.Element == PositionTransaction {
        analyzeSource(
            assetID: asset.id,
            currency: asset.currency,
            recordedQuantity: asset.quantity,
            recordedCostBasis: asset.costBasis,
            historyCoverage: historyCoverage,
            transactions: Array(transactions),
            currentValuation: currentValuation
        )
    }

    fileprivate func analyzeSource(
        assetID: UUID,
        currency: Currency,
        recordedQuantity: Decimal?,
        recordedCostBasis: Money?,
        historyCoverage: PositionHistoryCoverage,
        transactions: [PositionTransaction],
        currentValuation: Valuation?
    ) -> ProfitLossResult {
        let ordered = Self.canonicalTransactions(transactions)
        switch historyCoverage {
        case .incomplete:
            return analyzeIncomplete(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                orderedTransactions: ordered,
                currentValuation: currentValuation
            )
        case .completeFromInception:
            return analyzeComplete(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                orderedTransactions: ordered,
                currentValuation: currentValuation
            )
        }
    }

    private func analyzeIncomplete(
        assetID: UUID,
        currency: Currency,
        recordedQuantity: Decimal?,
        recordedCostBasis: Money?,
        orderedTransactions: [PositionTransaction],
        currentValuation: Valuation?
    ) -> ProfitLossResult {
        let incomplete = ProfitLossMoneyValue.unavailable(
            reason: .incompleteTransactionHistory
        )

        if let reason = Self.transactionValidationFailure(
            orderedTransactions,
            assetID: assetID,
            currency: currency
        ) {
            return Self.partialResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .incomplete,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                remainingQuantity: nil,
                remainingCostBasis: nil,
                costOfQuantitySold: incomplete,
                realizedProfitLoss: incomplete,
                unrealizedProfitLoss: .unavailable(reason: reason),
                totalProfitLoss: incomplete
            )
        }

        guard let quantity = recordedQuantity else {
            return Self.partialResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: nil,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .incomplete,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                remainingQuantity: nil,
                remainingCostBasis: nil,
                costOfQuantitySold: incomplete,
                realizedProfitLoss: incomplete,
                unrealizedProfitLoss: .unavailable(reason: .missingCurrentQuantity),
                totalProfitLoss: incomplete
            )
        }
        guard !quantity.isNaN, quantity >= .zero else {
            return Self.partialResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .incomplete,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                remainingQuantity: nil,
                remainingCostBasis: nil,
                costOfQuantitySold: incomplete,
                realizedProfitLoss: incomplete,
                unrealizedProfitLoss: .unavailable(reason: .invalidCurrentQuantity),
                totalProfitLoss: incomplete
            )
        }
        guard let costBasis = recordedCostBasis else {
            return Self.partialResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: nil,
                historyCoverage: .incomplete,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                remainingQuantity: quantity,
                remainingCostBasis: nil,
                costOfQuantitySold: incomplete,
                realizedProfitLoss: incomplete,
                unrealizedProfitLoss: .unavailable(reason: .missingCostBasis),
                totalProfitLoss: incomplete
            )
        }
        guard costBasis.currency == currency else {
            let reason = ProfitLossUnavailableReason.currencyMismatch(
                transactionID: nil,
                expected: currency,
                actual: costBasis.currency
            )
            return Self.partialResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .incomplete,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                remainingQuantity: quantity,
                remainingCostBasis: nil,
                costOfQuantitySold: incomplete,
                realizedProfitLoss: incomplete,
                unrealizedProfitLoss: .unavailable(reason: reason),
                totalProfitLoss: incomplete
            )
        }
        guard costBasis.amount >= .zero else {
            return Self.partialResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .incomplete,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                remainingQuantity: quantity,
                remainingCostBasis: nil,
                costOfQuantitySold: incomplete,
                realizedProfitLoss: incomplete,
                unrealizedProfitLoss: .unavailable(reason: .invalidCostBasis),
                totalProfitLoss: incomplete
            )
        }
        guard quantity != .zero || costBasis.amount == .zero else {
            return Self.partialResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .incomplete,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                remainingQuantity: quantity,
                remainingCostBasis: costBasis,
                costOfQuantitySold: incomplete,
                realizedProfitLoss: incomplete,
                unrealizedProfitLoss: .unavailable(
                    reason: .inconsistentRecordedPosition
                ),
                totalProfitLoss: incomplete
            )
        }

        let unrealized = Self.unrealizedProfitLoss(
            assetID: assetID,
            currency: currency,
            remainingQuantity: quantity,
            remainingCostBasis: costBasis,
            currentValuation: currentValuation,
            latestTransactionDate: orderedTransactions.last?.tradeDate
        )
        return Self.partialResult(
            assetID: assetID,
            currency: currency,
            recordedQuantity: recordedQuantity,
            recordedCostBasis: recordedCostBasis,
            historyCoverage: .incomplete,
            orderedTransactions: orderedTransactions,
            currentValuation: currentValuation,
            remainingQuantity: quantity,
            remainingCostBasis: costBasis,
            costOfQuantitySold: incomplete,
            realizedProfitLoss: incomplete,
            unrealizedProfitLoss: unrealized,
            totalProfitLoss: incomplete
        )
    }

    private func analyzeComplete(
        assetID: UUID,
        currency: Currency,
        recordedQuantity: Decimal?,
        recordedCostBasis: Money?,
        orderedTransactions: [PositionTransaction],
        currentValuation: Valuation?
    ) -> ProfitLossResult {
        guard let recordedQuantity else {
            return Self.invalidResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: nil,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .completeFromInception,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                reason: .missingCurrentQuantity
            )
        }
        guard !recordedQuantity.isNaN, recordedQuantity >= .zero else {
            return Self.invalidResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .completeFromInception,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                reason: .invalidCurrentQuantity
            )
        }
        if orderedTransactions.isEmpty, recordedQuantity > .zero {
            return Self.invalidResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .completeFromInception,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                reason: .missingTransactionHistory
            )
        }

        if let reason = Self.transactionValidationFailure(
            orderedTransactions,
            assetID: assetID,
            currency: currency
        ) {
            return Self.invalidResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .completeFromInception,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                reason: reason
            )
        }

        var quantity = Decimal.zero
        var remainingCost = Money.zero(currency: currency)
        var costOfQuantitySold = Money.zero(currency: currency)
        var realized = Money.zero(currency: currency)

        do {
            for transaction in orderedTransactions {
                switch transaction.kind {
                case let .buy(boughtQuantity, grossAmount, fee):
                    quantity = try Self.addQuantity(quantity, boughtQuantity)
                    remainingCost = try remainingCost.adding(grossAmount.adding(fee))
                case let .sell(soldQuantity, grossAmount, fee):
                    guard soldQuantity <= quantity else {
                        return Self.invalidResult(
                            assetID: assetID,
                            currency: currency,
                            recordedQuantity: recordedQuantity,
                            recordedCostBasis: recordedCostBasis,
                            historyCoverage: .completeFromInception,
                            orderedTransactions: orderedTransactions,
                            currentValuation: currentValuation,
                            reason: .oversell(
                                transactionID: transaction.id,
                                available: quantity,
                                attempted: soldQuantity
                            )
                        )
                    }

                    let allocatedCost: Money
                    if soldQuantity == quantity {
                        allocatedCost = remainingCost
                    } else {
                        let ratio = try Self.divideQuantity(soldQuantity, quantity)
                        let rawAllocated = try Self.multiplyQuantity(
                            remainingCost.amount,
                            ratio
                        )
                        allocatedCost = try Money(rawAllocated, currency: currency)
                    }

                    quantity = try Self.subtractQuantity(quantity, soldQuantity)
                    remainingCost = try remainingCost.subtracting(allocatedCost)
                    if quantity == .zero {
                        remainingCost = .zero(currency: currency)
                    }
                    costOfQuantitySold = try costOfQuantitySold.adding(allocatedCost)
                    let netProceeds = try grossAmount.subtracting(fee)
                    realized = try realized.adding(netProceeds.subtracting(allocatedCost))
                case let .fee(amount):
                    realized = try realized.subtracting(amount)
                }
            }
        } catch let error as MoneyError {
            return Self.invalidResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .completeFromInception,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                reason: .calculation(error)
            )
        } catch {
            return Self.invalidResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .completeFromInception,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                reason: .calculation(.invalidAmount)
            )
        }

        guard recordedQuantity == quantity else {
            return Self.invalidResult(
                assetID: assetID,
                currency: currency,
                recordedQuantity: recordedQuantity,
                recordedCostBasis: recordedCostBasis,
                historyCoverage: .completeFromInception,
                orderedTransactions: orderedTransactions,
                currentValuation: currentValuation,
                reason: .quantityMismatch(recorded: recordedQuantity, calculated: quantity)
            )
        }

        let unrealized = Self.unrealizedProfitLoss(
            assetID: assetID,
            currency: currency,
            remainingQuantity: quantity,
            remainingCostBasis: remainingCost,
            currentValuation: currentValuation,
            latestTransactionDate: orderedTransactions.last?.tradeDate
        )
        let total: ProfitLossMoneyValue
        switch unrealized {
        case let .available(unrealizedMoney):
            do {
                total = .available(try realized.adding(unrealizedMoney))
            } catch let error as MoneyError {
                total = .unavailable(reason: .calculation(error))
            } catch {
                total = .unavailable(reason: .calculation(.invalidAmount))
            }
        case let .unavailable(reason):
            total = .unavailable(reason: reason)
        }

        return Self.partialResult(
            assetID: assetID,
            currency: currency,
            recordedQuantity: recordedQuantity,
            recordedCostBasis: recordedCostBasis,
            historyCoverage: .completeFromInception,
            orderedTransactions: orderedTransactions,
            currentValuation: currentValuation,
            remainingQuantity: quantity,
            remainingCostBasis: remainingCost,
            costOfQuantitySold: .available(costOfQuantitySold),
            realizedProfitLoss: .available(realized),
            unrealizedProfitLoss: unrealized,
            totalProfitLoss: total
        )
    }

    private static func transactionValidationFailure(
        _ transactions: [PositionTransaction],
        assetID: UUID,
        currency: Currency
    ) -> ProfitLossUnavailableReason? {
        var identifiers = Set<UUID>()
        var orders = Set<TransactionOrderKey>()
        for transaction in transactions {
            guard identifiers.insert(transaction.id).inserted else {
                return .duplicateTransactionID(transaction.id)
            }
            let orderKey = TransactionOrderKey(
                date: transaction.tradeDate,
                sameDayOrder: transaction.sameDayOrder
            )
            guard orders.insert(orderKey).inserted else {
                return .duplicateTransactionOrder(
                    date: transaction.tradeDate,
                    sameDayOrder: transaction.sameDayOrder
                )
            }
            guard transaction.assetID == assetID else {
                return .transactionAssetMismatch(
                    transactionID: transaction.id,
                    expected: assetID,
                    actual: transaction.assetID
                )
            }
            guard transaction.currency == currency else {
                return .currencyMismatch(
                    transactionID: transaction.id,
                    expected: currency,
                    actual: transaction.currency
                )
            }
        }
        return nil
    }

    private static func unrealizedProfitLoss(
        assetID: UUID,
        currency: Currency,
        remainingQuantity: Decimal,
        remainingCostBasis: Money,
        currentValuation: Valuation?,
        latestTransactionDate: FinancialDate?
    ) -> ProfitLossMoneyValue {
        guard let currentValuation else {
            if remainingQuantity == .zero, remainingCostBasis.amount == .zero {
                return .available(.zero(currency: currency))
            }
            return .unavailable(reason: .missingCurrentValuation)
        }
        guard currentValuation.assetID == assetID else {
            return .unavailable(
                reason: .valuationAssetMismatch(
                    expected: assetID,
                    actual: currentValuation.assetID
                )
            )
        }
        guard currentValuation.value.currency == currency else {
            return .unavailable(
                reason: .valuationCurrencyMismatch(
                    expected: currency,
                    actual: currentValuation.value.currency
                )
            )
        }
        guard currentValuation.value.amount >= .zero else {
            return .unavailable(reason: .invalidCurrentValuationValue)
        }
        guard let valuationDate = Self.financialDate(for: currentValuation.asOf) else {
            return .unavailable(reason: .invalidCurrentValuationDate)
        }
        if let latestTransactionDate,
           Self.compare(valuationDate, latestTransactionDate) == .orderedAscending {
            return .unavailable(reason: .valuationPredatesLatestTransaction)
        }
        guard remainingQuantity != .zero || currentValuation.value.amount == .zero else {
            return .unavailable(reason: .nonZeroValuationForClosedPosition)
        }
        do {
            return .available(try currentValuation.value.subtracting(remainingCostBasis))
        } catch let error as MoneyError {
            return .unavailable(reason: .calculation(error))
        } catch {
            return .unavailable(reason: .calculation(.invalidAmount))
        }
    }

    private static func financialDate(for date: Date) -> FinancialDate? {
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

    private static func canonicalTransactions(
        _ transactions: [PositionTransaction]
    ) -> [PositionTransaction] {
        transactions.sorted { lhs, rhs in
            let dateComparison = compare(lhs.tradeDate, rhs.tradeDate)
            if dateComparison != .orderedSame {
                return dateComparison == .orderedAscending
            }
            if lhs.sameDayOrder != rhs.sameDayOrder {
                return lhs.sameDayOrder < rhs.sameDayOrder
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    private static func compare(
        _ lhs: FinancialDate,
        _ rhs: FinancialDate
    ) -> ComparisonResult {
        let left = (lhs.year, lhs.month, lhs.day)
        let right = (rhs.year, rhs.month, rhs.day)
        if left == right {
            return .orderedSame
        }
        if lhs.year != rhs.year {
            return lhs.year < rhs.year ? .orderedAscending : .orderedDescending
        }
        if lhs.month != rhs.month {
            return lhs.month < rhs.month ? .orderedAscending : .orderedDescending
        }
        return lhs.day < rhs.day ? .orderedAscending : .orderedDescending
    }

    private static func invalidResult(
        assetID: UUID,
        currency: Currency,
        recordedQuantity: Decimal?,
        recordedCostBasis: Money?,
        historyCoverage: PositionHistoryCoverage,
        orderedTransactions: [PositionTransaction],
        currentValuation: Valuation?,
        reason: ProfitLossUnavailableReason
    ) -> ProfitLossResult {
        let unavailable = ProfitLossMoneyValue.unavailable(reason: reason)
        return partialResult(
            assetID: assetID,
            currency: currency,
            recordedQuantity: recordedQuantity,
            recordedCostBasis: recordedCostBasis,
            historyCoverage: historyCoverage,
            orderedTransactions: orderedTransactions,
            currentValuation: currentValuation,
            remainingQuantity: nil,
            remainingCostBasis: nil,
            costOfQuantitySold: unavailable,
            realizedProfitLoss: unavailable,
            unrealizedProfitLoss: unavailable,
            totalProfitLoss: unavailable
        )
    }

    private static func partialResult(
        assetID: UUID,
        currency: Currency,
        recordedQuantity: Decimal?,
        recordedCostBasis: Money?,
        historyCoverage: PositionHistoryCoverage,
        orderedTransactions: [PositionTransaction],
        currentValuation: Valuation?,
        remainingQuantity: Decimal?,
        remainingCostBasis: Money?,
        costOfQuantitySold: ProfitLossMoneyValue,
        realizedProfitLoss: ProfitLossMoneyValue,
        unrealizedProfitLoss: ProfitLossMoneyValue,
        totalProfitLoss: ProfitLossMoneyValue
    ) -> ProfitLossResult {
        ProfitLossResult(
            assetID: assetID,
            currency: currency,
            recordedQuantity: recordedQuantity,
            recordedCostBasis: recordedCostBasis,
            historyCoverage: historyCoverage,
            orderedTransactions: orderedTransactions,
            currentValuation: currentValuation,
            costBasisPolicy: costBasisPolicy,
            formulaVersion: formulaVersion,
            remainingQuantity: remainingQuantity,
            remainingCostBasis: remainingCostBasis,
            costOfQuantitySold: costOfQuantitySold,
            realizedProfitLoss: realizedProfitLoss,
            unrealizedProfitLoss: unrealizedProfitLoss,
            totalProfitLoss: totalProfitLoss
        )
    }

    private static func addQuantity(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
        try calculate(lhs, rhs, using: NSDecimalAdd, acceptsLossOfPrecision: false)
    }

    private static func subtractQuantity(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
        try calculate(lhs, rhs, using: NSDecimalSubtract, acceptsLossOfPrecision: false)
    }

    private static func multiplyQuantity(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
        try calculate(lhs, rhs, using: NSDecimalMultiply, acceptsLossOfPrecision: true)
    }

    private static func divideQuantity(_ lhs: Decimal, _ rhs: Decimal) throws -> Decimal {
        try calculate(lhs, rhs, using: NSDecimalDivide, acceptsLossOfPrecision: true)
    }

    private static func calculate(
        _ lhs: Decimal,
        _ rhs: Decimal,
        using operation: (
            UnsafeMutablePointer<Decimal>,
            UnsafePointer<Decimal>,
            UnsafePointer<Decimal>,
            Decimal.RoundingMode
        ) -> Decimal.CalculationError,
        acceptsLossOfPrecision: Bool
    ) throws -> Decimal {
        var lhs = lhs
        var rhs = rhs
        var result = Decimal()
        let error = operation(&result, &lhs, &rhs, .bankers)
        switch error {
        case .noError:
            guard !result.isNaN else {
                throw MoneyError.invalidAmount
            }
            return result
        case .lossOfPrecision where acceptsLossOfPrecision:
            guard !result.isNaN else {
                throw MoneyError.invalidAmount
            }
            return result
        case .lossOfPrecision:
            throw MoneyError.lossOfPrecision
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
}
