import Foundation

public enum RiskProfileVersionError: Error, Equatable, Sendable {
    case emptyQuestionnaireVersion
    case invalidEffectiveAt
    case invalidRiskCapacityScore
    case invalidRiskWillingnessScore
    case invalidInvestmentHorizonYears
    case invalidLiquidityNeedScore
    case invalidMaximumAcceptableDrawdown
}

public struct RiskProfileVersion: Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let questionnaireVersion: String
    public let effectiveAt: Date
    public let riskCapacityScore: Int
    public let riskWillingnessScore: Int
    public let investmentHorizonYears: Int
    public let liquidityNeedScore: Int
    public let maximumAcceptableDrawdown: Decimal

    public init(
        id: UUID = UUID(),
        questionnaireVersion: String,
        effectiveAt: Date,
        riskCapacityScore: Int,
        riskWillingnessScore: Int,
        investmentHorizonYears: Int,
        liquidityNeedScore: Int,
        maximumAcceptableDrawdown: Decimal
    ) throws {
        let normalizedVersion = questionnaireVersion.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !normalizedVersion.isEmpty else {
            throw RiskProfileVersionError.emptyQuestionnaireVersion
        }
        guard BusinessDateValidator.isSupportedUTCInstant(effectiveAt) else {
            throw RiskProfileVersionError.invalidEffectiveAt
        }
        guard (0...100).contains(riskCapacityScore) else {
            throw RiskProfileVersionError.invalidRiskCapacityScore
        }
        guard (0...100).contains(riskWillingnessScore) else {
            throw RiskProfileVersionError.invalidRiskWillingnessScore
        }
        guard (0...100).contains(investmentHorizonYears) else {
            throw RiskProfileVersionError.invalidInvestmentHorizonYears
        }
        guard (0...100).contains(liquidityNeedScore) else {
            throw RiskProfileVersionError.invalidLiquidityNeedScore
        }
        guard !maximumAcceptableDrawdown.isNaN,
              maximumAcceptableDrawdown >= .zero,
              maximumAcceptableDrawdown <= Decimal(1) else {
            throw RiskProfileVersionError.invalidMaximumAcceptableDrawdown
        }

        self.id = id
        self.questionnaireVersion = normalizedVersion
        self.effectiveAt = effectiveAt
        self.riskCapacityScore = riskCapacityScore
        self.riskWillingnessScore = riskWillingnessScore
        self.investmentHorizonYears = investmentHorizonYears
        self.liquidityNeedScore = liquidityNeedScore
        self.maximumAcceptableDrawdown = maximumAcceptableDrawdown
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case questionnaireVersion
        case effectiveAt
        case riskCapacityScore
        case riskWillingnessScore
        case investmentHorizonYears
        case liquidityNeedScore
        case maximumAcceptableDrawdown
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            questionnaireVersion: container.decode(String.self, forKey: .questionnaireVersion),
            effectiveAt: container.decode(Date.self, forKey: .effectiveAt),
            riskCapacityScore: container.decode(Int.self, forKey: .riskCapacityScore),
            riskWillingnessScore: container.decode(Int.self, forKey: .riskWillingnessScore),
            investmentHorizonYears: container.decode(Int.self, forKey: .investmentHorizonYears),
            liquidityNeedScore: container.decode(Int.self, forKey: .liquidityNeedScore),
            maximumAcceptableDrawdown: container.decode(
                Decimal.self,
                forKey: .maximumAcceptableDrawdown
            )
        )
    }
}

public enum AnalysisInputStateError: Error, Equatable, Sendable {
    case unsupportedFormatVersion(Int)
    case tooManyTransactions(maximum: Int, actual: Int)
    case tooManyVoidedTransactions(maximum: Int, actual: Int)
    case tooManyHistoryCoverageAssets(maximum: Int, actual: Int)
    case tooManyGoals(maximum: Int, actual: Int)
    case tooManyGoalFundingPlans(maximum: Int, actual: Int)
    case duplicateTransactionID(UUID)
    case duplicateVoidedTransactionID(UUID)
    case missingTransactionForVoid(UUID)
    case duplicateTransactionOrder(
        assetID: UUID,
        date: FinancialDate,
        sameDayOrder: UInt32
    )
    case duplicateHistoryCoverageAssetID(UUID)
    case duplicateGoalID(UUID)
    case duplicateFundingPlanGoalID(UUID)
    case missingGoalForFundingPlan(UUID)
    case fundingPlanCurrencyMismatch(
        goalID: UUID,
        expected: Currency,
        actual: Currency
    )
    case fundingPlanStartsAfterGoal(UUID)
    case conflictingRiskProfileVersion(UUID)
}

public struct AnalysisInputState: Codable, Equatable, Hashable, Sendable {
    public static let currentFormatVersion = 1
    public static let maximumTransactionCount = 10_000
    public static let maximumHistoryCoverageAssetCount = 10_000
    public static let maximumGoalCount = 500
    public static let maximumGoalFundingPlanCount = 500

    public static let empty = AnalysisInputState(
        validatedTransactions: [],
        voidedTransactionIDs: [],
        completeTransactionHistoryAssetIDs: [],
        cashFlowProfile: nil,
        goals: [],
        allocationPolicy: nil,
        goalFundingPlans: [],
        riskProfileVersion: nil
    )

    public let formatVersion: Int
    public let transactions: [PositionTransaction]
    public let voidedTransactionIDs: [UUID]
    public let completeTransactionHistoryAssetIDs: [UUID]
    public let cashFlowProfile: CashFlowProfile?
    public let goals: [FinancialGoal]
    public let allocationPolicy: AllocationPolicy?
    public let goalFundingPlans: [GoalFundingPlan]
    public let riskProfileVersion: RiskProfileVersion?

    public init(
        transactions: [PositionTransaction] = [],
        voidedTransactionIDs: [UUID] = [],
        completeTransactionHistoryAssetIDs: [UUID] = [],
        cashFlowProfile: CashFlowProfile? = nil,
        goals: [FinancialGoal] = [],
        allocationPolicy: AllocationPolicy? = nil,
        goalFundingPlans: [GoalFundingPlan] = [],
        riskProfileVersion: RiskProfileVersion? = nil
    ) throws {
        guard transactions.count <= Self.maximumTransactionCount else {
            throw AnalysisInputStateError.tooManyTransactions(
                maximum: Self.maximumTransactionCount,
                actual: transactions.count
            )
        }
        guard voidedTransactionIDs.count <= Self.maximumTransactionCount else {
            throw AnalysisInputStateError.tooManyVoidedTransactions(
                maximum: Self.maximumTransactionCount,
                actual: voidedTransactionIDs.count
            )
        }
        guard completeTransactionHistoryAssetIDs.count
                <= Self.maximumHistoryCoverageAssetCount else {
            throw AnalysisInputStateError.tooManyHistoryCoverageAssets(
                maximum: Self.maximumHistoryCoverageAssetCount,
                actual: completeTransactionHistoryAssetIDs.count
            )
        }
        guard goals.count <= Self.maximumGoalCount else {
            throw AnalysisInputStateError.tooManyGoals(
                maximum: Self.maximumGoalCount,
                actual: goals.count
            )
        }
        guard goalFundingPlans.count <= Self.maximumGoalFundingPlanCount else {
            throw AnalysisInputStateError.tooManyGoalFundingPlans(
                maximum: Self.maximumGoalFundingPlanCount,
                actual: goalFundingPlans.count
            )
        }

        var transactionIDs = Set<UUID>()
        for transaction in transactions {
            guard transactionIDs.insert(transaction.id).inserted else {
                throw AnalysisInputStateError.duplicateTransactionID(transaction.id)
            }
        }
        var voidedIDs = Set<UUID>()
        for transactionID in voidedTransactionIDs {
            guard voidedIDs.insert(transactionID).inserted else {
                throw AnalysisInputStateError.duplicateVoidedTransactionID(transactionID)
            }
            guard transactionIDs.contains(transactionID) else {
                throw AnalysisInputStateError.missingTransactionForVoid(transactionID)
            }
        }
        var activeTransactionOrders = Set<AnalysisTransactionOrderKey>()
        for transaction in transactions where !voidedIDs.contains(transaction.id) {
            let orderKey = AnalysisTransactionOrderKey(transaction: transaction)
            guard activeTransactionOrders.insert(orderKey).inserted else {
                throw AnalysisInputStateError.duplicateTransactionOrder(
                    assetID: transaction.assetID,
                    date: transaction.tradeDate,
                    sameDayOrder: transaction.sameDayOrder
                )
            }
        }

        var coverageIDs = Set<UUID>()
        for assetID in completeTransactionHistoryAssetIDs {
            guard coverageIDs.insert(assetID).inserted else {
                throw AnalysisInputStateError.duplicateHistoryCoverageAssetID(assetID)
            }
        }

        var goalsByID: [UUID: FinancialGoal] = [:]
        for goal in goals {
            guard goalsByID.updateValue(goal, forKey: goal.id) == nil else {
                throw AnalysisInputStateError.duplicateGoalID(goal.id)
            }
        }

        var fundedGoalIDs = Set<UUID>()
        for plan in goalFundingPlans {
            guard fundedGoalIDs.insert(plan.goalID).inserted else {
                throw AnalysisInputStateError.duplicateFundingPlanGoalID(plan.goalID)
            }
            guard let goal = goalsByID[plan.goalID] else {
                throw AnalysisInputStateError.missingGoalForFundingPlan(plan.goalID)
            }
            guard plan.monthlyContribution.currency == goal.targetAmount.currency else {
                throw AnalysisInputStateError.fundingPlanCurrencyMismatch(
                    goalID: plan.goalID,
                    expected: goal.targetAmount.currency,
                    actual: plan.monthlyContribution.currency
                )
            }
            guard !analysisDate(plan.startsOn, isAfter: goal.targetDate) else {
                throw AnalysisInputStateError.fundingPlanStartsAfterGoal(plan.goalID)
            }
        }

        var riskProfilesByID: [UUID: RiskProfileVersion] = [:]
        func registerRiskProfile(_ profile: RiskProfileVersion?) throws {
            guard let profile else { return }
            if let existing = riskProfilesByID[profile.id], existing != profile {
                throw AnalysisInputStateError.conflictingRiskProfileVersion(profile.id)
            }
            riskProfilesByID[profile.id] = profile
        }
        try registerRiskProfile(riskProfileVersion)
        try registerRiskProfile(allocationPolicy?.basedOnRiskProfileVersion)
        for plan in goalFundingPlans {
            try registerRiskProfile(plan.basedOnRiskProfileVersion)
        }

        self.init(
            validatedTransactions: transactions.sorted(by: analysisTransactionPrecedes),
            voidedTransactionIDs: voidedTransactionIDs.sorted {
                $0.uuidString < $1.uuidString
            },
            completeTransactionHistoryAssetIDs: completeTransactionHistoryAssetIDs.sorted {
                $0.uuidString < $1.uuidString
            },
            cashFlowProfile: cashFlowProfile,
            goals: goals.sorted { $0.id.uuidString < $1.id.uuidString },
            allocationPolicy: allocationPolicy,
            goalFundingPlans: goalFundingPlans.sorted {
                $0.goalID.uuidString < $1.goalID.uuidString
            },
            riskProfileVersion: riskProfileVersion
        )
    }

    private init(
        validatedTransactions: [PositionTransaction],
        voidedTransactionIDs: [UUID],
        completeTransactionHistoryAssetIDs: [UUID],
        cashFlowProfile: CashFlowProfile?,
        goals: [FinancialGoal],
        allocationPolicy: AllocationPolicy?,
        goalFundingPlans: [GoalFundingPlan],
        riskProfileVersion: RiskProfileVersion?
    ) {
        formatVersion = Self.currentFormatVersion
        transactions = validatedTransactions
        self.voidedTransactionIDs = voidedTransactionIDs
        self.completeTransactionHistoryAssetIDs = completeTransactionHistoryAssetIDs
        self.cashFlowProfile = cashFlowProfile
        self.goals = goals
        self.allocationPolicy = allocationPolicy
        self.goalFundingPlans = goalFundingPlans
        self.riskProfileVersion = riskProfileVersion
    }

    public func historyCoverage(for assetID: UUID) -> PositionHistoryCoverage {
        completeTransactionHistoryAssetIDs.contains(assetID)
            ? .completeFromInception
            : .incomplete
    }

    public var activeTransactions: [PositionTransaction] {
        let voidedIDs = Set(voidedTransactionIDs)
        return transactions.filter { !voidedIDs.contains($0.id) }
    }

    public func replacingTransactions(
        _ transactions: [PositionTransaction]
    ) throws -> Self {
        try replacing(transactions: transactions)
    }

    public func replacingVoidedTransactionIDs(
        _ transactionIDs: [UUID]
    ) throws -> Self {
        try replacing(voidedTransactionIDs: transactionIDs)
    }

    public func replacingCompleteTransactionHistoryAssetIDs(
        _ assetIDs: [UUID]
    ) throws -> Self {
        try replacing(completeTransactionHistoryAssetIDs: assetIDs)
    }

    public func replacingCashFlowProfile(_ profile: CashFlowProfile?) throws -> Self {
        try Self(
            transactions: transactions,
            voidedTransactionIDs: voidedTransactionIDs,
            completeTransactionHistoryAssetIDs: completeTransactionHistoryAssetIDs,
            cashFlowProfile: profile,
            goals: goals,
            allocationPolicy: allocationPolicy,
            goalFundingPlans: goalFundingPlans,
            riskProfileVersion: riskProfileVersion
        )
    }

    public func replacingGoals(_ goals: [FinancialGoal]) throws -> Self {
        try replacing(goals: goals)
    }

    public func replacingAllocationPolicy(_ policy: AllocationPolicy?) throws -> Self {
        try Self(
            transactions: transactions,
            voidedTransactionIDs: voidedTransactionIDs,
            completeTransactionHistoryAssetIDs: completeTransactionHistoryAssetIDs,
            cashFlowProfile: cashFlowProfile,
            goals: goals,
            allocationPolicy: policy,
            goalFundingPlans: goalFundingPlans,
            riskProfileVersion: riskProfileVersion
        )
    }

    public func replacingGoalFundingPlans(_ plans: [GoalFundingPlan]) throws -> Self {
        try replacing(goalFundingPlans: plans)
    }

    public func replacingRiskProfileVersion(_ version: RiskProfileVersion?) throws -> Self {
        try Self(
            transactions: transactions,
            voidedTransactionIDs: voidedTransactionIDs,
            completeTransactionHistoryAssetIDs: completeTransactionHistoryAssetIDs,
            cashFlowProfile: cashFlowProfile,
            goals: goals,
            allocationPolicy: allocationPolicy,
            goalFundingPlans: goalFundingPlans,
            riskProfileVersion: version
        )
    }

    private func replacing(
        transactions: [PositionTransaction]? = nil,
        voidedTransactionIDs: [UUID]? = nil,
        completeTransactionHistoryAssetIDs: [UUID]? = nil,
        goals: [FinancialGoal]? = nil,
        goalFundingPlans: [GoalFundingPlan]? = nil
    ) throws -> Self {
        try Self(
            transactions: transactions ?? self.transactions,
            voidedTransactionIDs: voidedTransactionIDs ?? self.voidedTransactionIDs,
            completeTransactionHistoryAssetIDs: completeTransactionHistoryAssetIDs
                ?? self.completeTransactionHistoryAssetIDs,
            cashFlowProfile: cashFlowProfile,
            goals: goals ?? self.goals,
            allocationPolicy: allocationPolicy,
            goalFundingPlans: goalFundingPlans ?? self.goalFundingPlans,
            riskProfileVersion: riskProfileVersion
        )
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion
        case transactions
        case voidedTransactionIDs
        case completeTransactionHistoryAssetIDs
        case cashFlowProfile
        case goals
        case allocationPolicy
        case goalFundingPlans
        case riskProfileVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .formatVersion)
        guard version == Self.currentFormatVersion else {
            throw AnalysisInputStateError.unsupportedFormatVersion(version)
        }
        for key in [
            CodingKeys.cashFlowProfile,
            .allocationPolicy,
            .riskProfileVersion
        ] where !container.contains(key) {
            throw DecodingError.keyNotFound(
                key,
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Every v1 analysis-input field must be present."
                )
            )
        }

        try self.init(
            transactions: analysisDecodeBoundedArray(
                PositionTransaction.self,
                from: container,
                forKey: .transactions,
                maximumCount: Self.maximumTransactionCount
            ),
            voidedTransactionIDs: analysisDecodeBoundedArray(
                UUID.self,
                from: container,
                forKey: .voidedTransactionIDs,
                maximumCount: Self.maximumTransactionCount
            ),
            completeTransactionHistoryAssetIDs: analysisDecodeBoundedArray(
                UUID.self,
                from: container,
                forKey: .completeTransactionHistoryAssetIDs,
                maximumCount: Self.maximumHistoryCoverageAssetCount
            ),
            cashFlowProfile: container.decodeIfPresent(
                CashFlowProfile.self,
                forKey: .cashFlowProfile
            ),
            goals: analysisDecodeBoundedArray(
                FinancialGoal.self,
                from: container,
                forKey: .goals,
                maximumCount: Self.maximumGoalCount
            ),
            allocationPolicy: container.decodeIfPresent(
                AllocationPolicy.self,
                forKey: .allocationPolicy
            ),
            goalFundingPlans: analysisDecodeBoundedArray(
                GoalFundingPlan.self,
                from: container,
                forKey: .goalFundingPlans,
                maximumCount: Self.maximumGoalFundingPlanCount
            ),
            riskProfileVersion: container.decodeIfPresent(
                RiskProfileVersion.self,
                forKey: .riskProfileVersion
            )
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(formatVersion, forKey: .formatVersion)
        try container.encode(transactions, forKey: .transactions)
        try container.encode(voidedTransactionIDs, forKey: .voidedTransactionIDs)
        try container.encode(
            completeTransactionHistoryAssetIDs,
            forKey: .completeTransactionHistoryAssetIDs
        )
        if let cashFlowProfile {
            try container.encode(cashFlowProfile, forKey: .cashFlowProfile)
        } else {
            try container.encodeNil(forKey: .cashFlowProfile)
        }
        try container.encode(goals, forKey: .goals)
        if let allocationPolicy {
            try container.encode(allocationPolicy, forKey: .allocationPolicy)
        } else {
            try container.encodeNil(forKey: .allocationPolicy)
        }
        try container.encode(goalFundingPlans, forKey: .goalFundingPlans)
        if let riskProfileVersion {
            try container.encode(riskProfileVersion, forKey: .riskProfileVersion)
        } else {
            try container.encodeNil(forKey: .riskProfileVersion)
        }
    }
}

private struct AnalysisTransactionOrderKey: Hashable {
    let assetID: UUID
    let tradeDate: FinancialDate
    let sameDayOrder: UInt32

    init(transaction: PositionTransaction) {
        assetID = transaction.assetID
        tradeDate = transaction.tradeDate
        sameDayOrder = transaction.sameDayOrder
    }
}

private func analysisTransactionPrecedes(
    _ lhs: PositionTransaction,
    _ rhs: PositionTransaction
) -> Bool {
    if lhs.assetID != rhs.assetID {
        return lhs.assetID.uuidString < rhs.assetID.uuidString
    }
    if lhs.tradeDate.year != rhs.tradeDate.year {
        return lhs.tradeDate.year < rhs.tradeDate.year
    }
    if lhs.tradeDate.month != rhs.tradeDate.month {
        return lhs.tradeDate.month < rhs.tradeDate.month
    }
    if lhs.tradeDate.day != rhs.tradeDate.day {
        return lhs.tradeDate.day < rhs.tradeDate.day
    }
    if lhs.sameDayOrder != rhs.sameDayOrder {
        return lhs.sameDayOrder < rhs.sameDayOrder
    }
    return lhs.id.uuidString < rhs.id.uuidString
}

private func analysisDate(_ lhs: FinancialDate, isAfter rhs: FinancialDate) -> Bool {
    (lhs.year, lhs.month, lhs.day) > (rhs.year, rhs.month, rhs.day)
}

private func analysisDecodeBoundedArray<Element: Decodable, Key: CodingKey>(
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
            debugDescription: "The analysis-input collection exceeds its limit."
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
            debugDescription: "The analysis-input collection exceeds its limit."
        )
    }
    return values
}
