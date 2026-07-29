import Foundation

public enum PeriodicReportKind: String, CaseIterable, Codable, Hashable, Sendable {
    case monthly
    case quarterly
    case annual
}

public enum PeriodicReportStatus: String, Codable, Hashable, Sendable {
    case complete
    case partial
    case supplementRequired
}

public enum PeriodicReportDataGap: String, CaseIterable, Codable, Hashable, Sendable {
    case baselineMissing
    case netWorthUnavailable
    case cashFlowMissing
    case emergencyFundUnavailable
    case allocationUnavailable
    case riskProfileMissing
    case staleData
    case criticalDataQuality
    case changeAttributionUnavailable
    case planExecutionEvidenceMissing
    case monthEndBaselineMissing
    case monthEndBaselineIncomplete
    case cashSafetyForecastMissing
    case cashSafetyForecastIncomplete
    case longTermProjectionMissing
    case longTermProjectionIncomplete
}

public struct PeriodicLongTermFact:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let projectionID: UUID
    public let scenarioVersionID: UUID
    public let baselineID: UUID
    public let baselineCutoff: FinancialDate
    public let comparisonMode: LongTermComparisonMode?
    public let retirementNominalNetWorth: Money
    public let retirementRealNetWorth: Money
    public let earliestShortfallYear: Int?
    public let endingNominalNetWorth: Money
    public let endingRealNetWorth: Money
    public let gaps: [LongTermProjectionGap]
    public let sourceLedgerRevision: Int
    public let formulaVersion: String

    public init(
        _ projection: LongTermProjectionResult,
        comparisonMode: LongTermComparisonMode?
    ) {
        projectionID = projection.id
        scenarioVersionID =
            projection.scenarioVersionID
        baselineID = projection.baselineID
        baselineCutoff = projection.baselineCutoff
        self.comparisonMode = comparisonMode
        retirementNominalNetWorth =
            projection.retirementNominalNetWorth
        retirementRealNetWorth =
            projection.retirementRealNetWorth
        earliestShortfallYear =
            projection.earliestShortfallYear
        endingNominalNetWorth =
            projection.endingNominalNetWorth
        endingRealNetWorth =
            projection.endingRealNetWorth
        gaps = projection.gaps
        sourceLedgerRevision =
            projection.sourceLedgerRevision
        formulaVersion = projection.formulaVersion
    }
}

public struct PeriodicCashSafetyFact:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let forecastID: UUID
    public let analysisDate: FinancialDate
    public let minimumLowerBalance: Money
    public let minimumUpperBalance: Money
    public let minimumBalanceDate: FinancialDate
    public let earliestShortfallDate: FinancialDate?
    public let affectedAccountCount: Int
    public let sourceLedgerRevision: Int
    public let formulaVersion: String

    public init(_ forecast: CashSafetyForecast) {
        forecastID = forecast.id
        analysisDate = forecast.analysisDate
        minimumLowerBalance =
            forecast.minimumLowerBalance
        minimumUpperBalance =
            forecast.minimumUpperBalance
        minimumBalanceDate =
            forecast.minimumBalanceDate
        earliestShortfallDate =
            forecast.earliestShortfallDate
        affectedAccountCount =
            forecast.accountForecasts.count {
                $0.earliestShortfallDate != nil
            }
        sourceLedgerRevision =
            forecast.sourceLedgerRevision
        formulaVersion = forecast.formulaVersion
    }

    private init(
        forecastID: UUID,
        analysisDate: FinancialDate,
        minimumLowerBalance: Money,
        minimumUpperBalance: Money,
        minimumBalanceDate: FinancialDate,
        earliestShortfallDate: FinancialDate?,
        affectedAccountCount: Int,
        sourceLedgerRevision: Int,
        formulaVersion: String
    ) throws {
        guard minimumLowerBalance.currency
                == minimumUpperBalance.currency,
              minimumLowerBalance.amount
                <= minimumUpperBalance.amount,
              affectedAccountCount >= 0,
              affectedAccountCount
                <= LedgerSnapshot.maximumAccountCount,
              sourceLedgerRevision >= 0,
              formulaVersion
                == CashSafetyForecast.formulaVersion else {
            throw PeriodicReportError.invalidCollection
        }
        self.forecastID = forecastID
        self.analysisDate = analysisDate
        self.minimumLowerBalance =
            minimumLowerBalance
        self.minimumUpperBalance =
            minimumUpperBalance
        self.minimumBalanceDate =
            minimumBalanceDate
        self.earliestShortfallDate =
            earliestShortfallDate
        self.affectedAccountCount =
            affectedAccountCount
        self.sourceLedgerRevision =
            sourceLedgerRevision
        self.formulaVersion = formulaVersion
    }

    private enum CodingKeys: String, CodingKey {
        case forecastID, analysisDate
        case minimumLowerBalance
        case minimumUpperBalance
        case minimumBalanceDate
        case earliestShortfallDate
        case affectedAccountCount
        case sourceLedgerRevision, formulaVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            forecastID: container.decode(
                UUID.self,
                forKey: .forecastID
            ),
            analysisDate: container.decode(
                FinancialDate.self,
                forKey: .analysisDate
            ),
            minimumLowerBalance: container.decode(
                Money.self,
                forKey: .minimumLowerBalance
            ),
            minimumUpperBalance: container.decode(
                Money.self,
                forKey: .minimumUpperBalance
            ),
            minimumBalanceDate: container.decode(
                FinancialDate.self,
                forKey: .minimumBalanceDate
            ),
            earliestShortfallDate:
                container.decodeIfPresent(
                    FinancialDate.self,
                    forKey:
                        .earliestShortfallDate
                ),
            affectedAccountCount: container.decode(
                Int.self,
                forKey: .affectedAccountCount
            ),
            sourceLedgerRevision: container.decode(
                Int.self,
                forKey: .sourceLedgerRevision
            ),
            formulaVersion: container.decode(
                String.self,
                forKey: .formulaVersion
            )
        )
    }
}

public enum PeriodicReportError: Error, Equatable, Sendable {
    case invalidGeneratedAt
    case invalidPeriod
    case baselineKindMismatch
    case baselineCurrencyMismatch
    case baselineNotEarlier
    case invalidFormulaVersion
    case invalidCollection
}

public struct PeriodicReportPeriod: Codable, Equatable, Hashable, Sendable {
    public let start: FinancialDate
    public let end: FinancialDate

    public init(start: FinancialDate, end: FinancialDate) throws {
        guard !Self.isAfter(start, end) else { throw PeriodicReportError.invalidPeriod }
        self.start = start
        self.end = end
    }

    private static func isAfter(_ lhs: FinancialDate, _ rhs: FinancialDate) -> Bool {
        if lhs.year != rhs.year { return lhs.year > rhs.year }
        if lhs.month != rhs.month { return lhs.month > rhs.month }
        return lhs.day > rhs.day
    }

    private enum CodingKeys: String, CodingKey { case start, end }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            start: container.decode(FinancialDate.self, forKey: .start),
            end: container.decode(FinancialDate.self, forKey: .end)
        )
    }
}

public struct PeriodicGoalFact: Codable, Equatable, Hashable, Sendable {
    public let goalID: UUID
    public let name: String
    public let kind: GoalKind
    public let preparedAmount: Money
    public let targetAmount: Money
    public let targetDate: FinancialDate
    public let priority: GoalPriority

    init(
        goalID: UUID,
        name: String,
        kind: GoalKind,
        preparedAmount: Money,
        targetAmount: Money,
        targetDate: FinancialDate,
        priority: GoalPriority
    ) throws {
        guard !name.isEmpty, name.utf8.count <= 512,
              preparedAmount.amount >= .zero,
              targetAmount.amount > .zero,
              preparedAmount.currency == targetAmount.currency else {
            throw PeriodicReportError.invalidCollection
        }
        self.goalID = goalID
        self.name = name
        self.kind = kind
        self.preparedAmount = preparedAmount
        self.targetAmount = targetAmount
        self.targetDate = targetDate
        self.priority = priority
    }

    private enum CodingKeys: String, CodingKey {
        case goalID, name, kind, preparedAmount, targetAmount, targetDate, priority
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            goalID: container.decode(UUID.self, forKey: .goalID),
            name: container.decode(String.self, forKey: .name),
            kind: container.decode(GoalKind.self, forKey: .kind),
            preparedAmount: container.decode(Money.self, forKey: .preparedAmount),
            targetAmount: container.decode(Money.self, forKey: .targetAmount),
            targetDate: container.decode(FinancialDate.self, forKey: .targetDate),
            priority: container.decode(GoalPriority.self, forKey: .priority)
        )
    }
}

public struct PeriodicAllocationFact: Codable, Equatable, Sendable {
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
    public let adjustmentToNearestBoundary: Money
    public let adjustmentToTarget: Money

    init(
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
        adjustmentToNearestBoundary: Money,
        adjustmentToTarget: Money
    ) throws {
        let currency = currentValue.currency
        guard [currentWeight, minimumWeight, targetWeight, maximumWeight].allSatisfy({
                  !$0.isNaN && $0 >= .zero && $0 <= Decimal(1)
              }),
              minimumWeight <= targetWeight,
              targetWeight <= maximumWeight,
              currentValue.amount >= .zero,
              minimumValue.amount >= .zero,
              targetValue.amount >= .zero,
              maximumValue.amount >= .zero,
              minimumValue.amount <= targetValue.amount,
              targetValue.amount <= maximumValue.amount,
              [minimumValue, targetValue, maximumValue,
               adjustmentToNearestBoundary, adjustmentToTarget].allSatisfy({
                  $0.currency == currency
              }),
              status == Self.expectedStatus(
                  currentWeight: currentWeight,
                  minimumWeight: minimumWeight,
                  maximumWeight: maximumWeight
              ),
              adjustmentToTarget == (try? targetValue.subtracting(currentValue)),
              adjustmentToNearestBoundary == Self.expectedBoundary(
                  status: status,
                  currentValue: currentValue,
                  minimumValue: minimumValue,
                  maximumValue: maximumValue
              ) else {
            throw PeriodicReportError.invalidCollection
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
        self.adjustmentToNearestBoundary = adjustmentToNearestBoundary
        self.adjustmentToTarget = adjustmentToTarget
    }

    private enum CodingKeys: String, CodingKey {
        case category, currentValue, currentWeight
        case minimumWeight, targetWeight, maximumWeight
        case minimumValue, targetValue, maximumValue, status
        case adjustmentToNearestBoundary, adjustmentToTarget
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
            adjustmentToNearestBoundary: container.decode(
                Money.self,
                forKey: .adjustmentToNearestBoundary
            ),
            adjustmentToTarget: container.decode(Money.self, forKey: .adjustmentToTarget)
        )
    }

    private static func expectedStatus(
        currentWeight: Decimal,
        minimumWeight: Decimal,
        maximumWeight: Decimal
    ) -> AllocationRangeStatus {
        if currentWeight < minimumWeight { return .belowMinimum }
        if currentWeight > maximumWeight { return .aboveMaximum }
        return .withinRange
    }

    private static func expectedBoundary(
        status: AllocationRangeStatus,
        currentValue: Money,
        minimumValue: Money,
        maximumValue: Money
    ) -> Money? {
        switch status {
        case .belowMinimum: try? minimumValue.subtracting(currentValue)
        case .withinRange: .zero(currency: currentValue.currency)
        case .aboveMaximum: try? maximumValue.subtracting(currentValue)
        }
    }
}

public struct PeriodicRiskProfileFact: Codable, Equatable, Hashable, Sendable {
    public let riskProfileID: UUID
    public let effectiveAt: Date
    public let riskCapacityScore: Int
    public let riskWillingnessScore: Int
    public let investmentHorizonYears: Int
    public let liquidityNeedScore: Int
    public let maximumAcceptableDrawdown: Decimal

    init(_ source: RiskProfileVersion) throws {
        try self.init(
            riskProfileID: source.id,
            effectiveAt: source.effectiveAt,
            riskCapacityScore: source.riskCapacityScore,
            riskWillingnessScore: source.riskWillingnessScore,
            investmentHorizonYears: source.investmentHorizonYears,
            liquidityNeedScore: source.liquidityNeedScore,
            maximumAcceptableDrawdown: source.maximumAcceptableDrawdown
        )
    }

    private init(
        riskProfileID: UUID,
        effectiveAt: Date,
        riskCapacityScore: Int,
        riskWillingnessScore: Int,
        investmentHorizonYears: Int,
        liquidityNeedScore: Int,
        maximumAcceptableDrawdown: Decimal
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(effectiveAt),
              (0...100).contains(riskCapacityScore),
              (0...100).contains(riskWillingnessScore),
              (0...100).contains(investmentHorizonYears),
              (0...100).contains(liquidityNeedScore),
              !maximumAcceptableDrawdown.isNaN,
              maximumAcceptableDrawdown >= .zero,
              maximumAcceptableDrawdown <= Decimal(1) else {
            throw PeriodicReportError.invalidCollection
        }
        self.riskProfileID = riskProfileID
        self.effectiveAt = effectiveAt
        self.riskCapacityScore = riskCapacityScore
        self.riskWillingnessScore = riskWillingnessScore
        self.investmentHorizonYears = investmentHorizonYears
        self.liquidityNeedScore = liquidityNeedScore
        self.maximumAcceptableDrawdown = maximumAcceptableDrawdown
    }

    private enum CodingKeys: String, CodingKey {
        case riskProfileID, effectiveAt, riskCapacityScore, riskWillingnessScore
        case investmentHorizonYears, liquidityNeedScore, maximumAcceptableDrawdown
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            riskProfileID: container.decode(UUID.self, forKey: .riskProfileID),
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

public struct PeriodicDataQualitySummary: Codable, Equatable, Hashable, Sendable {
    public let criticalCount: Int
    public let warningCount: Int
    public let infoCount: Int

    public init(issues: [DataQualityIssue]) {
        criticalCount = issues.count { $0.severity == .critical }
        warningCount = issues.count { $0.severity == .warning }
        infoCount = issues.count { $0.severity == .info }
    }

    private init(criticalCount: Int, warningCount: Int, infoCount: Int) throws {
        guard criticalCount >= 0, warningCount >= 0, infoCount >= 0 else {
            throw PeriodicReportError.invalidCollection
        }
        self.criticalCount = criticalCount
        self.warningCount = warningCount
        self.infoCount = infoCount
    }

    private enum CodingKeys: String, CodingKey {
        case criticalCount, warningCount, infoCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            criticalCount: container.decode(Int.self, forKey: .criticalCount),
            warningCount: container.decode(Int.self, forKey: .warningCount),
            infoCount: container.decode(Int.self, forKey: .infoCount)
        )
    }
}

public struct PeriodicReportSnapshot: Codable, Equatable, Sendable {
    public let totalAssets: Money?
    public let totalLiabilities: Money?
    public let netWorth: Money?
    public let netCashFlow: Money?
    public let emergencyFundMonths: Decimal?
    public let goals: [PeriodicGoalFact]
    public let allocations: [PeriodicAllocationFact]
    public let dataQuality: PeriodicDataQualitySummary
    public let riskProfile: PeriodicRiskProfileFact?

    init(
        totalAssets: Money?,
        totalLiabilities: Money?,
        netWorth: Money?,
        netCashFlow: Money?,
        emergencyFundMonths: Decimal?,
        goals: [PeriodicGoalFact],
        allocations: [PeriodicAllocationFact],
        dataQuality: PeriodicDataQualitySummary,
        riskProfile: PeriodicRiskProfileFact?
    ) {
        self.totalAssets = totalAssets
        self.totalLiabilities = totalLiabilities
        self.netWorth = netWorth
        self.netCashFlow = netCashFlow
        self.emergencyFundMonths = emergencyFundMonths
        self.goals = goals
        self.allocations = allocations
        self.dataQuality = dataQuality
        self.riskProfile = riskProfile
    }

    private enum CodingKeys: String, CodingKey {
        case totalAssets, totalLiabilities, netWorth, netCashFlow
        case emergencyFundMonths, goals, allocations, dataQuality, riskProfile
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let emergency = try container.decodeIfPresent(
            Decimal.self,
            forKey: .emergencyFundMonths
        )
        guard emergency?.isNaN != true, emergency.map({ $0 >= .zero }) ?? true else {
            throw PeriodicReportError.invalidCollection
        }
        self.init(
            totalAssets: try container.decodeIfPresent(Money.self, forKey: .totalAssets),
            totalLiabilities: try container.decodeIfPresent(Money.self, forKey: .totalLiabilities),
            netWorth: try container.decodeIfPresent(Money.self, forKey: .netWorth),
            netCashFlow: try container.decodeIfPresent(Money.self, forKey: .netCashFlow),
            emergencyFundMonths: emergency,
            goals: try prismDecodeBoundedArray(
                PeriodicGoalFact.self,
                from: container,
                forKey: .goals,
                maximumCount: PeriodicReport.maximumGoalFactCount,
                description: "Periodic report goals exceed their limit."
            ),
            allocations: try prismDecodeBoundedArray(
                PeriodicAllocationFact.self,
                from: container,
                forKey: .allocations,
                maximumCount: PeriodicReport.maximumAllocationFactCount,
                description: "Periodic report allocations exceed their limit."
            ),
            dataQuality: try container.decode(
                PeriodicDataQualitySummary.self,
                forKey: .dataQuality
            ),
            riskProfile: try container.decodeIfPresent(
                PeriodicRiskProfileFact.self,
                forKey: .riskProfile
            )
        )
    }
}

public struct PeriodicGoalPreparedChange: Codable, Equatable, Hashable, Sendable {
    public let goalID: UUID
    public let name: String
    public let change: Money
}

public struct PeriodicAllocationWeightChange: Codable, Equatable, Sendable {
    public let category: AssetCategory
    public let change: Decimal
}

public struct PeriodicReportComparison: Codable, Equatable, Sendable {
    public let baselineReportID: String
    public let netWorthChange: Money?
    public let netCashFlowChange: Money?
    public let goalPreparedChanges: [PeriodicGoalPreparedChange]
    public let allocationWeightChanges: [PeriodicAllocationWeightChange]

    init(
        baselineReportID: String,
        netWorthChange: Money?,
        netCashFlowChange: Money?,
        goalPreparedChanges: [PeriodicGoalPreparedChange],
        allocationWeightChanges: [PeriodicAllocationWeightChange]
    ) {
        self.baselineReportID = baselineReportID
        self.netWorthChange = netWorthChange
        self.netCashFlowChange = netCashFlowChange
        self.goalPreparedChanges = goalPreparedChanges
        self.allocationWeightChanges = allocationWeightChanges
    }

    private enum CodingKeys: String, CodingKey {
        case baselineReportID, netWorthChange, netCashFlowChange
        case goalPreparedChanges, allocationWeightChanges
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baselineReportID = try container.decode(String.self, forKey: .baselineReportID)
        guard !baselineReportID.isEmpty, baselineReportID.utf8.count <= 512 else {
            throw PeriodicReportError.invalidCollection
        }
        netWorthChange = try container.decodeIfPresent(Money.self, forKey: .netWorthChange)
        netCashFlowChange = try container.decodeIfPresent(
            Money.self,
            forKey: .netCashFlowChange
        )
        goalPreparedChanges = try prismDecodeBoundedArray(
            PeriodicGoalPreparedChange.self,
            from: container,
            forKey: .goalPreparedChanges,
            maximumCount: AnalysisInputState.maximumGoalCount,
            description: "Periodic goal changes exceed their limit."
        )
        allocationWeightChanges = try prismDecodeBoundedArray(
            PeriodicAllocationWeightChange.self,
            from: container,
            forKey: .allocationWeightChanges,
            maximumCount: AssetCategory.allCases.count,
            description: "Periodic allocation changes exceed their limit."
        )
        guard Set(goalPreparedChanges.map(\.goalID)).count == goalPreparedChanges.count,
              goalPreparedChanges == goalPreparedChanges.sorted(by: {
                  $0.goalID.uuidString < $1.goalID.uuidString
              }),
              Set(allocationWeightChanges.map(\.category)).count
                == allocationWeightChanges.count,
              allocationWeightChanges == allocationWeightChanges.sorted(by: {
                  $0.category.rawValue < $1.category.rawValue
              }),
              allocationWeightChanges.allSatisfy({
                  !$0.change.isNaN && $0.change >= Decimal(-1) && $0.change <= Decimal(1)
              }) else {
            throw PeriodicReportError.invalidCollection
        }
    }

    static func derive(
        current: PeriodicReportSnapshot,
        baseline: PeriodicReport
    ) -> Self {
        let prior = baseline.snapshot
        let goalsByID = Dictionary(uniqueKeysWithValues: prior.goals.map { ($0.goalID, $0) })
        let goalChanges = current.goals.compactMap { goal -> PeriodicGoalPreparedChange? in
            guard let old = goalsByID[goal.goalID],
                  let change = try? goal.preparedAmount.subtracting(old.preparedAmount),
                  change.amount != .zero else { return nil }
            return PeriodicGoalPreparedChange(
                goalID: goal.goalID,
                name: goal.name,
                change: change
            )
        }.sorted { $0.goalID.uuidString < $1.goalID.uuidString }
        let allocationsByCategory = Dictionary(
            uniqueKeysWithValues: prior.allocations.map { ($0.category, $0) }
        )
        let allocationChanges = current.allocations.compactMap {
            fact -> PeriodicAllocationWeightChange? in
            guard let old = allocationsByCategory[fact.category],
                  let change = periodicDecimalSubtract(fact.currentWeight, old.currentWeight),
                  change != .zero else { return nil }
            return PeriodicAllocationWeightChange(category: fact.category, change: change)
        }.sorted { $0.category.rawValue < $1.category.rawValue }
        return Self(
            baselineReportID: baseline.id,
            netWorthChange: periodicMoneyChange(current.netWorth, prior.netWorth),
            netCashFlowChange: periodicMoneyChange(current.netCashFlow, prior.netCashFlow),
            goalPreparedChanges: goalChanges,
            allocationWeightChanges: allocationChanges
        )
    }
}

private func periodicMoneyChange(_ current: Money?, _ prior: Money?) -> Money? {
    guard let current, let prior else { return nil }
    return try? current.subtracting(prior)
}

private func periodicDecimalSubtract(_ lhs: Decimal, _ rhs: Decimal) -> Decimal? {
    var lhs = lhs
    var rhs = rhs
    var result = Decimal()
    let error = NSDecimalSubtract(&result, &lhs, &rhs, .bankers)
    guard error == .noError || error == .lossOfPrecision, !result.isNaN else {
        return nil
    }
    return result
}

public struct PeriodicReport: Identifiable, Codable, Equatable, Sendable {
    public static let formulaVersion = "periodic-report-v1"
    public static let maximumGoalFactCount = AnalysisInputState.maximumGoalCount
    public static let maximumAllocationFactCount = AssetCategory.allCases.count

    public let id: String
    public let kind: PeriodicReportKind
    public let period: PeriodicReportPeriod
    public let generatedAt: Date
    public let sourceLedgerRevision: Int
    public let reportingCurrency: Currency
    public let monthEndBaselineID: UUID?
    public let cashSafetyFact:
        PeriodicCashSafetyFact?
    public let longTermFact:
        PeriodicLongTermFact?
    public let snapshot: PeriodicReportSnapshot
    public let comparison: PeriodicReportComparison?
    public let dataGaps: [PeriodicReportDataGap]
    public let status: PeriodicReportStatus
    public let formulaVersion: String

    var intrinsicDataGaps: [PeriodicReportDataGap] {
        dataGaps.filter {
            $0 != .baselineMissing && $0 != .changeAttributionUnavailable
        }
    }

    func replacingEvictedComparison() throws -> Self {
        guard comparison != nil else { return self }
        var gaps = Set(dataGaps)
        gaps.remove(.changeAttributionUnavailable)
        gaps.insert(.baselineMissing)
        return try Self(
            id: id,
            kind: kind,
            period: period,
            generatedAt: generatedAt,
            sourceLedgerRevision: sourceLedgerRevision,
            reportingCurrency: reportingCurrency,
            monthEndBaselineID: monthEndBaselineID,
            cashSafetyFact: cashSafetyFact,
            longTermFact: longTermFact,
            snapshot: snapshot,
            comparison: nil,
            dataGaps: gaps.sorted { $0.rawValue < $1.rawValue },
            status: status
        )
    }

    init(
        id: String,
        kind: PeriodicReportKind,
        period: PeriodicReportPeriod,
        generatedAt: Date,
        sourceLedgerRevision: Int,
        reportingCurrency: Currency,
        monthEndBaselineID: UUID? = nil,
        cashSafetyFact:
            PeriodicCashSafetyFact? = nil,
        longTermFact:
            PeriodicLongTermFact? = nil,
        snapshot: PeriodicReportSnapshot,
        comparison: PeriodicReportComparison?,
        dataGaps: [PeriodicReportDataGap],
        status: PeriodicReportStatus
    ) throws {
        guard BusinessDateValidator.isSupportedUTCInstant(generatedAt),
              sourceLedgerRevision >= 0 else { throw PeriodicReportError.invalidGeneratedAt }
        let expectedStatus: PeriodicReportStatus = if snapshot.netWorth == nil
            || snapshot.dataQuality.criticalCount > 0 {
            .supplementRequired
        } else if dataGaps.isEmpty {
            .complete
        } else {
            .partial
        }
        let totalsAreValid: Bool
        if let assets = snapshot.totalAssets,
           let liabilities = snapshot.totalLiabilities,
           let netWorth = snapshot.netWorth,
           let expectedNetWorth = try? assets.subtracting(liabilities) {
            totalsAreValid = assets.amount >= .zero
                && liabilities.amount >= .zero
                && assets.currency == reportingCurrency
                && liabilities.currency == reportingCurrency
                && netWorth.currency == reportingCurrency
                && expectedNetWorth == netWorth
        } else {
            totalsAreValid = snapshot.totalAssets == nil
                && snapshot.totalLiabilities == nil
                && snapshot.netWorth == nil
        }
        let comparisonAndGapsAreCoherent = if comparison == nil {
            dataGaps.contains(.baselineMissing)
                && !dataGaps.contains(.changeAttributionUnavailable)
        } else {
            !dataGaps.contains(.baselineMissing)
                && dataGaps.contains(.changeAttributionUnavailable)
        }
        let cashSafetyIsValid: Bool
        if let cashSafetyFact {
            cashSafetyIsValid =
                cashSafetyFact.minimumLowerBalance
                    .currency == reportingCurrency
                && cashSafetyFact.minimumUpperBalance
                    .currency == reportingCurrency
                && cashSafetyFact.minimumLowerBalance
                    .amount
                    <= cashSafetyFact
                        .minimumUpperBalance.amount
                && cashSafetyFact
                    .affectedAccountCount >= 0
                && cashSafetyFact.sourceLedgerRevision
                    <= sourceLedgerRevision
        } else {
            cashSafetyIsValid = true
        }
        let longTermIsValid =
            longTermFact.map {
                $0.endingNominalNetWorth.currency
                    == reportingCurrency
                    && $0.endingRealNetWorth.currency
                        == reportingCurrency
                    && $0.retirementNominalNetWorth.currency
                        == reportingCurrency
                    && $0.retirementRealNetWorth.currency
                        == reportingCurrency
                    && $0.sourceLedgerRevision
                        <= sourceLedgerRevision
                    && $0.formulaVersion
                        == LongTermProjectionResult
                            .formulaVersion
            } ?? true
        guard !id.isEmpty, id.utf8.count <= 512,
              totalsAreValid,
              snapshot.netCashFlow?.currency == reportingCurrency
                || snapshot.netCashFlow == nil,
              snapshot.goals.count <= Self.maximumGoalFactCount,
              snapshot.allocations.count <= Self.maximumAllocationFactCount,
              Set(snapshot.goals.map(\.goalID)).count == snapshot.goals.count,
              Set(snapshot.allocations.map(\.category)).count == snapshot.allocations.count,
              snapshot.goals.allSatisfy({
                  !$0.name.isEmpty && $0.name.utf8.count <= 512
              }),
              snapshot.goals == snapshot.goals.sorted(by: {
                  $0.goalID.uuidString < $1.goalID.uuidString
              }),
              snapshot.allocations == snapshot.allocations.sorted(by: {
                  $0.category.rawValue < $1.category.rawValue
              }),
              snapshot.allocations.allSatisfy({
                  $0.adjustmentToNearestBoundary.currency == reportingCurrency
                    && $0.adjustmentToTarget.currency == reportingCurrency
              }),
              dataGaps == Array(Set(dataGaps)).sorted(by: { $0.rawValue < $1.rawValue }),
              (comparison?.goalPreparedChanges.count ?? 0)
                <= AnalysisInputState.maximumGoalCount,
              comparison?.goalPreparedChanges.allSatisfy({
                  !$0.name.isEmpty && $0.name.utf8.count <= 512
              }) ?? true,
              comparison.map({
                  $0.baselineReportID.hasPrefix("\(kind.rawValue):")
                    && $0.baselineReportID != id
              }) ?? true,
              comparison?.netWorthChange?.currency == reportingCurrency
                || comparison?.netWorthChange == nil,
              comparison?.netCashFlowChange?.currency == reportingCurrency
                || comparison?.netCashFlowChange == nil,
              comparison?.goalPreparedChanges.allSatisfy({ change in
                  snapshot.goals.first(where: { $0.goalID == change.goalID })?
                    .preparedAmount.currency == change.change.currency
              }) ?? true,
              monthEndBaselineID == nil
                || kind == .monthly,
              cashSafetyIsValid,
              longTermIsValid,
              comparisonAndGapsAreCoherent,
              status == expectedStatus else {
            throw PeriodicReportError.invalidCollection
        }
        self.id = id
        self.kind = kind
        self.period = period
        self.generatedAt = generatedAt
        self.sourceLedgerRevision = sourceLedgerRevision
        self.reportingCurrency = reportingCurrency
        self.monthEndBaselineID = monthEndBaselineID
        self.cashSafetyFact = cashSafetyFact
        self.longTermFact = longTermFact
        self.snapshot = snapshot
        self.comparison = comparison
        self.dataGaps = dataGaps
        self.status = status
        formulaVersion = Self.formulaVersion
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, period, generatedAt, sourceLedgerRevision, reportingCurrency
        case monthEndBaselineID
        case cashSafetyFact
        case longTermFact
        case snapshot, comparison, dataGaps, status, formulaVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard try container.decode(String.self, forKey: .formulaVersion)
                == Self.formulaVersion else {
            throw PeriodicReportError.invalidFormulaVersion
        }
        let snapshot = try container.decode(PeriodicReportSnapshot.self, forKey: .snapshot)
        let gaps = try prismDecodeBoundedArray(
            PeriodicReportDataGap.self,
            from: container,
            forKey: .dataGaps,
            maximumCount: PeriodicReportDataGap.allCases.count,
            description: "Periodic report gaps exceed their limit."
        )
        try self.init(
            id: container.decode(String.self, forKey: .id),
            kind: container.decode(PeriodicReportKind.self, forKey: .kind),
            period: container.decode(PeriodicReportPeriod.self, forKey: .period),
            generatedAt: container.decode(Date.self, forKey: .generatedAt),
            sourceLedgerRevision: container.decode(Int.self, forKey: .sourceLedgerRevision),
            reportingCurrency: container.decode(Currency.self, forKey: .reportingCurrency),
            monthEndBaselineID: container.decodeIfPresent(
                UUID.self,
                forKey: .monthEndBaselineID
            ),
            cashSafetyFact: container.decodeIfPresent(
                PeriodicCashSafetyFact.self,
                forKey: .cashSafetyFact
            ),
            longTermFact: container.decodeIfPresent(
                PeriodicLongTermFact.self,
                forKey: .longTermFact
            ),
            snapshot: snapshot,
            comparison: container.decodeIfPresent(
                PeriodicReportComparison.self,
                forKey: .comparison
            ),
            dataGaps: gaps,
            status: container.decode(PeriodicReportStatus.self, forKey: .status)
        )
    }
}

public enum PeriodicReportHistoryError: Error, Equatable, Sendable {
    case tooManyReports
    case duplicateReportID
    case invalidOrder
}

public struct PeriodicReportHistory: Codable, Equatable, Sendable {
    public static let maximumReportCount = 120
    public static let empty = try! PeriodicReportHistory(reports: [])
    public let reports: [PeriodicReport]

    public init(reports: [PeriodicReport]) throws {
        guard reports.count <= Self.maximumReportCount else {
            throw PeriodicReportHistoryError.tooManyReports
        }
        guard Set(reports.map(\.id)).count == reports.count else {
            throw PeriodicReportHistoryError.duplicateReportID
        }
        guard reports == reports.sorted(by: Self.precedes) else {
            throw PeriodicReportHistoryError.invalidOrder
        }
        for (index, report) in reports.enumerated() {
            guard let comparison = report.comparison else { continue }
            let earlier = reports[..<index]
            if let baseline = earlier.first(where: { $0.id == comparison.baselineReportID }) {
                guard baseline.kind == report.kind,
                      baseline.reportingCurrency == report.reportingCurrency,
                      baseline.generatedAt < report.generatedAt,
                      financialReviewDatePrecedes(
                          baseline.period.end,
                          report.period.start
                      ),
                      comparison == PeriodicReportComparison.derive(
                          current: report.snapshot,
                          baseline: baseline
                      ) else {
                    throw PeriodicReportError.invalidCollection
                }
            } else {
                throw PeriodicReportError.invalidCollection
            }
        }
        self.reports = reports
    }

    public func appending(_ report: PeriodicReport) throws -> Self {
        guard !reports.contains(where: { $0.id == report.id }) else {
            throw PeriodicReportHistoryError.duplicateReportID
        }
        var next = (reports + [report]).sorted(by: Self.precedes)
        if next.count > Self.maximumReportCount {
            next.removeFirst(next.count - Self.maximumReportCount)
        }
        let retainedIDs = Set(next.map(\.id))
        next = try next.map { retained in
            guard let baselineID = retained.comparison?.baselineReportID,
                  !retainedIDs.contains(baselineID) else { return retained }
            return try retained.replacingEvictedComparison()
        }
        return try Self(reports: next)
    }

    private static func precedes(_ lhs: PeriodicReport, _ rhs: PeriodicReport) -> Bool {
        if lhs.generatedAt != rhs.generatedAt { return lhs.generatedAt < rhs.generatedAt }
        return lhs.id < rhs.id
    }

    private enum CodingKeys: String, CodingKey { case reports }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(reports: prismDecodeBoundedArray(
            PeriodicReport.self,
            from: container,
            forKey: .reports,
            maximumCount: Self.maximumReportCount,
            description: "Periodic report history exceeds its limit."
        ))
    }
}
