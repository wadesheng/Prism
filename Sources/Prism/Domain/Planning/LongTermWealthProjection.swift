import Foundation

public enum LongTermWealthError:
    Error,
    Equatable,
    Sendable
{
    case invalidName
    case invalidBaseline
    case invalidAge
    case invalidDate
    case invalidMoney
    case invalidRate
    case invalidReturns
    case invalidAllocationStrategy
    case invalidGoal
    case invalidVersion
    case invalidTimestamp
    case invalidProjection
    case duplicateIdentifier(UUID)
    case invalidParent(UUID)
    case archivedFamily(UUID)
    case historyLimitExceeded
    case calculationFailed
}

public enum LongTermScenarioKind:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case conservative
    case baseline
    case optimistic
}

public enum LongTermAllocationEvolutionKind:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case naturalDrift
    case periodicRebalancing
}

public struct LongTermAllocationEvolution:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let kind: LongTermAllocationEvolutionKind
    public let allocationPolicy: AllocationPolicy?
    public let rebalanceIntervalYears: Int?

    public init(
        kind: LongTermAllocationEvolutionKind,
        allocationPolicy: AllocationPolicy? = nil,
        rebalanceIntervalYears: Int? = nil
    ) throws {
        switch kind {
        case .naturalDrift:
            guard allocationPolicy == nil,
                  rebalanceIntervalYears == nil else {
                throw LongTermWealthError
                    .invalidAllocationStrategy
            }
        case .periodicRebalancing:
            guard allocationPolicy != nil,
                  let rebalanceIntervalYears,
                  (1...10).contains(
                    rebalanceIntervalYears
                  ) else {
                throw LongTermWealthError
                    .invalidAllocationStrategy
            }
        }
        self.kind = kind
        self.allocationPolicy = allocationPolicy
        self.rebalanceIntervalYears =
            rebalanceIntervalYears
    }

    private enum CodingKeys: String, CodingKey {
        case kind, allocationPolicy
        case rebalanceIntervalYears
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            kind: container.decode(
                LongTermAllocationEvolutionKind.self,
                forKey: .kind
            ),
            allocationPolicy: container.decodeIfPresent(
                AllocationPolicy.self,
                forKey: .allocationPolicy
            ),
            rebalanceIntervalYears:
                container.decodeIfPresent(
                    Int.self,
                    forKey:
                        .rebalanceIntervalYears
                )
        )
    }
}

public struct LongTermCategoryReturn:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let category: AssetCategory
    public let annualNominalRate: Decimal

    public init(
        category: AssetCategory,
        annualNominalRate: Decimal
    ) throws {
        guard !annualNominalRate.isNaN,
              annualNominalRate >= Decimal(-1),
              annualNominalRate <= Decimal(2) else {
            throw LongTermWealthError.invalidRate
        }
        self.category = category
        self.annualNominalRate =
            annualNominalRate
    }

    private enum CodingKeys: String, CodingKey {
        case category, annualNominalRate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            category: container.decode(
                AssetCategory.self,
                forKey: .category
            ),
            annualNominalRate: container.decode(
                Decimal.self,
                forKey: .annualNominalRate
            )
        )
    }
}

public enum LongTermGoalFundingMode:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    case lumpSum
    case annualInstallments(years: Int)
}

public struct LongTermGoalAssumption:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public var id: UUID { goalID }
    public let goalID: UUID
    public let name: String
    public let kind: GoalKind
    public let targetDate: FinancialDate
    public let targetAmount: Money
    public let preparedAmount: Money
    public let unfundedAmount: Money
    public let fundingMode: LongTermGoalFundingMode

    public init(
        goal: FinancialGoal,
        fundingMode: LongTermGoalFundingMode
    ) throws {
        guard goal.kind != .retirement,
              goal.targetAmount.currency
                == goal.preparedAmount.currency else {
            throw LongTermWealthError.invalidGoal
        }
        if case .annualInstallments(let years) =
            fundingMode {
            guard (1...20).contains(years) else {
                throw LongTermWealthError.invalidGoal
            }
        }
        goalID = goal.id
        name = goal.name
        kind = goal.kind
        targetDate = goal.targetDate
        targetAmount = goal.targetAmount
        preparedAmount = goal.preparedAmount
        unfundedAmount = try goal.remainingAmount
        self.fundingMode = fundingMode
    }

    private enum CodingKeys: String, CodingKey {
        case goalID, name, kind, targetDate
        case targetAmount, preparedAmount
        case unfundedAmount, fundingMode
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        let target = try container.decode(
            Money.self,
            forKey: .targetAmount
        )
        let prepared = try container.decode(
            Money.self,
            forKey: .preparedAmount
        )
        let unfunded = try container.decode(
            Money.self,
            forKey: .unfundedAmount
        )
        let decodedName = try container.decode(
            String.self,
            forKey: .name
        )
        let expectedUnfunded = try target.amount
            > prepared.amount
            ? target.subtracting(prepared)
            : Money.zero(currency: target.currency)
        guard !decodedName.isEmpty,
              target.amount > .zero,
              prepared.amount >= .zero,
              target.currency == prepared.currency,
              unfunded == expectedUnfunded else {
            throw LongTermWealthError.invalidGoal
        }
        let mode = try container.decode(
            LongTermGoalFundingMode.self,
            forKey: .fundingMode
        )
        if case .annualInstallments(let years) = mode {
            guard (1...20).contains(years) else {
                throw LongTermWealthError.invalidGoal
            }
        }
        goalID = try container.decode(
            UUID.self,
            forKey: .goalID
        )
        name = decodedName
        kind = try container.decode(
            GoalKind.self,
            forKey: .kind
        )
        guard kind != .retirement else {
            throw LongTermWealthError.invalidGoal
        }
        targetDate = try container.decode(
            FinancialDate.self,
            forKey: .targetDate
        )
        targetAmount = target
        preparedAmount = prepared
        unfundedAmount = unfunded
        fundingMode = mode
    }
}

public enum LongTermScenarioChangeField:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case name
    case baseline
    case retirementBoundary
    case contribution
    case retirementSpending
    case pensionIncome
    case categoryReturns
    case inflation
    case allocationEvolution
    case goals
}

public struct LongTermScenarioAssumptions:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let currentAge: Int
    public let retirementDate: FinancialDate
    public let endAge: Int
    public let monthlyContribution: Money
    public let contributionAnnualGrowthRate: Decimal
    public let retirementMonthlySpending: Money
    public let spendingAnnualGrowthRate: Decimal
    public let monthlyPensionIncome: Money
    public let pensionAnnualGrowthRate: Decimal
    public let categoryReturns:
        [LongTermCategoryReturn]
    public let annualInflationRate: Decimal
    public let allocationEvolution:
        LongTermAllocationEvolution
    public let goals: [LongTermGoalAssumption]

    public init(
        currentAge: Int,
        retirementDate: FinancialDate,
        endAge: Int,
        monthlyContribution: Money,
        contributionAnnualGrowthRate: Decimal,
        retirementMonthlySpending: Money,
        spendingAnnualGrowthRate: Decimal,
        monthlyPensionIncome: Money,
        pensionAnnualGrowthRate: Decimal,
        categoryReturns:
            [LongTermCategoryReturn],
        annualInflationRate: Decimal,
        allocationEvolution:
            LongTermAllocationEvolution,
        goals: [LongTermGoalAssumption] = []
    ) throws {
        let rates = [
            contributionAnnualGrowthRate,
            spendingAnnualGrowthRate,
            pensionAnnualGrowthRate,
        ]
        guard (18...100).contains(currentAge),
              endAge > currentAge,
              endAge <= 120,
              endAge - currentAge <= 100,
              monthlyContribution.amount >= .zero,
              retirementMonthlySpending.amount
                >= .zero,
              monthlyPensionIncome.amount >= .zero,
              monthlyContribution.currency
                == retirementMonthlySpending.currency,
              monthlyContribution.currency
                == monthlyPensionIncome.currency else {
            throw LongTermWealthError.invalidMoney
        }
        guard rates.allSatisfy({
            !$0.isNaN
                && $0 >= Decimal(-1)
                && $0 <= Decimal(1)
        }),
        !annualInflationRate.isNaN,
        annualInflationRate >= Decimal(-0.5),
        annualInflationRate <= Decimal(1) else {
            throw LongTermWealthError.invalidRate
        }
        let orderedReturns = categoryReturns.sorted {
            $0.category.rawValue
                < $1.category.rawValue
        }
        guard !orderedReturns.isEmpty,
              Set(orderedReturns.map(\.category)).count
                == orderedReturns.count,
              goals.count <=
                AnalysisInputState.maximumGoalCount,
              Set(goals.map(\.goalID)).count
                == goals.count else {
            throw LongTermWealthError.invalidReturns
        }
        self.currentAge = currentAge
        self.retirementDate = retirementDate
        self.endAge = endAge
        self.monthlyContribution =
            monthlyContribution
        self.contributionAnnualGrowthRate =
            contributionAnnualGrowthRate
        self.retirementMonthlySpending =
            retirementMonthlySpending
        self.spendingAnnualGrowthRate =
            spendingAnnualGrowthRate
        self.monthlyPensionIncome =
            monthlyPensionIncome
        self.pensionAnnualGrowthRate =
            pensionAnnualGrowthRate
        self.categoryReturns = orderedReturns
        self.annualInflationRate =
            annualInflationRate
        self.allocationEvolution =
            allocationEvolution
        self.goals = goals.sorted {
            $0.goalID.uuidString
                < $1.goalID.uuidString
        }
    }

    private enum CodingKeys: String, CodingKey {
        case currentAge, retirementDate, endAge
        case monthlyContribution
        case contributionAnnualGrowthRate
        case retirementMonthlySpending
        case spendingAnnualGrowthRate
        case monthlyPensionIncome
        case pensionAnnualGrowthRate
        case categoryReturns
        case annualInflationRate
        case allocationEvolution, goals
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            currentAge: container.decode(
                Int.self,
                forKey: .currentAge
            ),
            retirementDate: container.decode(
                FinancialDate.self,
                forKey: .retirementDate
            ),
            endAge: container.decode(
                Int.self,
                forKey: .endAge
            ),
            monthlyContribution: container.decode(
                Money.self,
                forKey: .monthlyContribution
            ),
            contributionAnnualGrowthRate:
                container.decode(
                    Decimal.self,
                    forKey:
                        .contributionAnnualGrowthRate
                ),
            retirementMonthlySpending:
                container.decode(
                    Money.self,
                    forKey:
                        .retirementMonthlySpending
                ),
            spendingAnnualGrowthRate:
                container.decode(
                    Decimal.self,
                    forKey:
                        .spendingAnnualGrowthRate
                ),
            monthlyPensionIncome: container.decode(
                Money.self,
                forKey: .monthlyPensionIncome
            ),
            pensionAnnualGrowthRate:
                container.decode(
                    Decimal.self,
                    forKey:
                        .pensionAnnualGrowthRate
                ),
            categoryReturns:
                prismDecodeBoundedArray(
                    LongTermCategoryReturn.self,
                    from: container,
                    forKey: .categoryReturns,
                    maximumCount:
                        AssetCategory.allCases.count,
                    description:
                        "Long-term returns exceed their limit."
                ),
            annualInflationRate: container.decode(
                Decimal.self,
                forKey: .annualInflationRate
            ),
            allocationEvolution: container.decode(
                LongTermAllocationEvolution.self,
                forKey: .allocationEvolution
            ),
            goals: prismDecodeBoundedArray(
                LongTermGoalAssumption.self,
                from: container,
                forKey: .goals,
                maximumCount:
                    AnalysisInputState.maximumGoalCount,
                description:
                    "Long-term goals exceed their limit."
            )
        )
    }
}

public struct LongTermScenarioVersion:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let familyID: UUID
    public let version: Int
    public let parentVersionID: UUID?
    public let name: String
    public let kind: LongTermScenarioKind
    public let baselineID: UUID
    public let baselineCutoff: FinancialDate
    public let baselineStatus: MonthEndBaselineStatus
    public let reportingCurrency: Currency
    public let sourceLedgerRevision: Int
    public let riskProfileVersionID: UUID?
    public let assumptions:
        LongTermScenarioAssumptions
    public let changedFields:
        [LongTermScenarioChangeField]
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        familyID: UUID = UUID(),
        version: Int = 1,
        parentVersionID: UUID? = nil,
        name: String,
        kind: LongTermScenarioKind,
        baseline: MonthEndFinancialBaseline,
        sourceLedgerRevision: Int,
        riskProfileVersionID: UUID? = nil,
        assumptions: LongTermScenarioAssumptions,
        changedFields:
            [LongTermScenarioChangeField] = [],
        createdAt: Date
    ) throws {
        let name = normalizedLedgerName(name)
        guard !name.isEmpty,
              name.utf8.count <= 200 else {
            throw LongTermWealthError.invalidName
        }
        guard version > 0,
              (version == 1)
                == (parentVersionID == nil),
              (version == 1)
                == changedFields.isEmpty,
              sourceLedgerRevision >= 0,
              assumptions.monthlyContribution.currency
                == baseline.reportingCurrency,
              baseline.sourceLedgerRevision
                <= sourceLedgerRevision,
              baseline.createdAt <= createdAt,
              assumptions.retirementDate.isAfter(
                baseline.cutoff
              ),
              assumptions.retirementDate.year
                <= baseline.cutoff.year
                    + assumptions.endAge
                    - assumptions.currentAge else {
            throw LongTermWealthError.invalidBaseline
        }
        let categories = Set(
            baseline.assets.map {
                $0.asset.category
            }
        )
        guard categories.isSubset(
            of: Set(
                assumptions.categoryReturns
                    .map(\.category)
            )
        ) else {
            throw LongTermWealthError.invalidReturns
        }
        let milliseconds = (
            createdAt.timeIntervalSince1970 * 1_000
        ).rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonical = Int64(
                  exactly: milliseconds
              ) else {
            throw LongTermWealthError.invalidTimestamp
        }
        self.id = id
        self.familyID = familyID
        self.version = version
        self.parentVersionID = parentVersionID
        self.name = name
        self.kind = kind
        baselineID = baseline.id
        baselineCutoff = baseline.cutoff
        baselineStatus = baseline.status
        reportingCurrency =
            baseline.reportingCurrency
        self.sourceLedgerRevision =
            sourceLedgerRevision
        self.riskProfileVersionID =
            riskProfileVersionID
        self.assumptions = assumptions
        self.changedFields = Array(
            Set(changedFields)
        ).sorted {
            $0.rawValue < $1.rawValue
        }
        self.createdAt = Date(
            timeIntervalSince1970:
                Double(canonical) / 1_000
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, familyID, version, parentVersionID
        case name, kind, baselineID, baselineCutoff
        case baselineStatus, reportingCurrency
        case sourceLedgerRevision
        case riskProfileVersionID, assumptions
        case changedFields, createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        let decodedName = normalizedLedgerName(
            try container.decode(
                String.self,
                forKey: .name
            )
        )
        let decodedVersion = try container.decode(
            Int.self,
            forKey: .version
        )
        let decodedParent = try container.decodeIfPresent(
            UUID.self,
            forKey: .parentVersionID
        )
        let decodedRevision = try container.decode(
            Int.self,
            forKey: .sourceLedgerRevision
        )
        let decodedAssumptions = try container.decode(
            LongTermScenarioAssumptions.self,
            forKey: .assumptions
        )
        let decodedCreatedAt = try container.decode(
            Date.self,
            forKey: .createdAt
        )
        let decodedCurrency = try container.decode(
            Currency.self,
            forKey: .reportingCurrency
        )
        guard !decodedName.isEmpty,
              decodedName.utf8.count <= 200,
              decodedVersion > 0,
              (decodedVersion == 1)
                == (decodedParent == nil),
              decodedRevision >= 0,
              decodedAssumptions.monthlyContribution.currency
                == decodedCurrency,
              decodedAssumptions.retirementDate.isAfter(
                try container.decode(
                    FinancialDate.self,
                    forKey: .baselineCutoff
                )
              ),
              decodedAssumptions.retirementDate.year
                <= (try container.decode(
                    FinancialDate.self,
                    forKey: .baselineCutoff
                )).year
                    + decodedAssumptions.endAge
                    - decodedAssumptions.currentAge,
              decodedCreatedAt
                .timeIntervalSince1970.isFinite else {
            throw LongTermWealthError.invalidVersion
        }
        id = try container.decode(
            UUID.self,
            forKey: .id
        )
        familyID = try container.decode(
            UUID.self,
            forKey: .familyID
        )
        version = decodedVersion
        parentVersionID = decodedParent
        name = decodedName
        kind = try container.decode(
            LongTermScenarioKind.self,
            forKey: .kind
        )
        baselineID = try container.decode(
            UUID.self,
            forKey: .baselineID
        )
        baselineCutoff = try container.decode(
            FinancialDate.self,
            forKey: .baselineCutoff
        )
        baselineStatus = try container.decode(
            MonthEndBaselineStatus.self,
            forKey: .baselineStatus
        )
        reportingCurrency = decodedCurrency
        sourceLedgerRevision = decodedRevision
        riskProfileVersionID =
            try container.decodeIfPresent(
                UUID.self,
                forKey:
                    .riskProfileVersionID
            )
        assumptions = decodedAssumptions
        changedFields = try Array(
            Set(
                prismDecodeBoundedArray(
                    LongTermScenarioChangeField.self,
                    from: container,
                    forKey: .changedFields,
                    maximumCount:
                        LongTermScenarioChangeField
                            .allCases.count,
                    description:
                        "Long-term change fields exceed their limit."
                )
            )
        ).sorted { $0.rawValue < $1.rawValue }
        guard (decodedVersion == 1)
                == changedFields.isEmpty else {
            throw LongTermWealthError.invalidVersion
        }
        createdAt = decodedCreatedAt
    }
}

public enum LongTermProjectionGap:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case baselineIncomplete
    case baselineStale
    case unconvertedBaselineFacts
    case staticLiabilityAssumption
}

public struct LongTermAnnualProjection:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let calendarYear: Int
    public let age: Int
    public let nominalAssets: Money
    public let nominalLiabilities: Money
    public let nominalNetWorth: Money
    public let realNetWorth: Money
    public let annualContribution: Money
    public let annualPensionIncome: Money
    public let annualRetirementSpending: Money
    public let annualGoalSpending: Money
    public let categoryBalances: [AssetCategory: Money]
    public let simulatedRebalance: Bool

    public init(
        calendarYear: Int,
        age: Int,
        nominalAssets: Money,
        nominalLiabilities: Money,
        realNetWorth: Money,
        annualContribution: Money,
        annualPensionIncome: Money,
        annualRetirementSpending: Money,
        annualGoalSpending: Money,
        categoryBalances: [AssetCategory: Money],
        simulatedRebalance: Bool
    ) throws {
        guard let nominalNetWorth =
                try? nominalAssets.subtracting(
                    nominalLiabilities
                ),
              realNetWorth.currency
                == nominalAssets.currency,
              [
                annualContribution,
                annualPensionIncome,
                annualRetirementSpending,
                annualGoalSpending,
              ].allSatisfy({
                  $0.currency
                    == nominalAssets.currency
              }),
              categoryBalances.values.allSatisfy({
                  $0.currency
                    == nominalAssets.currency
              }),
              (1...9_999).contains(calendarYear),
              (18...120).contains(age),
              nominalLiabilities.amount >= .zero,
              [
                  annualContribution,
                  annualPensionIncome,
                  annualRetirementSpending,
                  annualGoalSpending,
              ].allSatisfy({ $0.amount >= .zero }),
              longTermMoneyBalanceTotal(
                  categoryBalances
              ) == nominalAssets.amount else {
            throw LongTermWealthError
                .invalidProjection
        }
        self.calendarYear = calendarYear
        self.age = age
        self.nominalAssets = nominalAssets
        self.nominalLiabilities =
            nominalLiabilities
        self.nominalNetWorth = nominalNetWorth
        self.realNetWorth = realNetWorth
        self.annualContribution =
            annualContribution
        self.annualPensionIncome =
            annualPensionIncome
        self.annualRetirementSpending =
            annualRetirementSpending
        self.annualGoalSpending =
            annualGoalSpending
        self.categoryBalances = categoryBalances
        self.simulatedRebalance =
            simulatedRebalance
    }

    private enum CodingKeys: String, CodingKey {
        case calendarYear, age, nominalAssets
        case nominalLiabilities, nominalNetWorth
        case realNetWorth, annualContribution
        case annualPensionIncome
        case annualRetirementSpending
        case annualGoalSpending
        case categoryBalances
        case simulatedRebalance
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        let decodedNetWorth =
            try container.decode(
                Money.self,
                forKey: .nominalNetWorth
            )
        try self.init(
            calendarYear: container.decode(
                Int.self,
                forKey: .calendarYear
            ),
            age: container.decode(
                Int.self,
                forKey: .age
            ),
            nominalAssets: container.decode(
                Money.self,
                forKey: .nominalAssets
            ),
            nominalLiabilities: container.decode(
                Money.self,
                forKey: .nominalLiabilities
            ),
            realNetWorth: container.decode(
                Money.self,
                forKey: .realNetWorth
            ),
            annualContribution: container.decode(
                Money.self,
                forKey: .annualContribution
            ),
            annualPensionIncome: container.decode(
                Money.self,
                forKey: .annualPensionIncome
            ),
            annualRetirementSpending:
                container.decode(
                    Money.self,
                    forKey:
                        .annualRetirementSpending
                ),
            annualGoalSpending: container.decode(
                Money.self,
                forKey: .annualGoalSpending
            ),
            categoryBalances: container.decode(
                [AssetCategory: Money].self,
                forKey: .categoryBalances
            ),
            simulatedRebalance: container.decode(
                Bool.self,
                forKey: .simulatedRebalance
            )
        )
        guard nominalNetWorth == decodedNetWorth else {
            throw LongTermWealthError.invalidProjection
        }
    }
}

public struct LongTermProjectionResult:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public static let formulaVersion =
        "long-term-deterministic-v1"
    public static let maximumAnnualPointCount = 101

    public let id: UUID
    public let scenarioVersionID: UUID
    public let baselineID: UUID
    public let baselineCutoff: FinancialDate
    public let baselineStatus: MonthEndBaselineStatus
    public let sourceLedgerRevision: Int
    public let generatedAt: Date
    public let formulaVersion: String
    public let retirementNominalNetWorth: Money
    public let retirementRealNetWorth: Money
    public let earliestShortfallYear: Int?
    public let endingNominalNetWorth: Money
    public let endingRealNetWorth: Money
    public let annual: [LongTermAnnualProjection]
    public let gaps: [LongTermProjectionGap]

    public var hasBlockingEvidenceGaps:
        Bool {
        gaps.contains(.baselineIncomplete)
            || gaps.contains(
                .unconvertedBaselineFacts
            )
    }

    public init(
        id: UUID = UUID(),
        scenario: LongTermScenarioVersion,
        baseline: MonthEndFinancialBaseline,
        sourceLedgerRevision: Int,
        generatedAt: Date,
        annual: [LongTermAnnualProjection],
        gaps: [LongTermProjectionGap]
    ) throws {
        guard !annual.isEmpty,
              annual.count
                <= Self.maximumAnnualPointCount,
              annual == annual.sorted(by: {
                  $0.calendarYear < $1.calendarYear
              }),
              Set(annual.map(\.calendarYear)).count
                == annual.count,
              baseline.reportingCurrency
                == scenario.reportingCurrency,
              annual.first?.calendarYear
                == baseline.cutoff.year,
              annual.last?.calendarYear
                == baseline.cutoff.year
                    + scenario.assumptions.endAge
                    - scenario.assumptions.currentAge,
              annual.first?.age
                == scenario.assumptions.currentAge,
              annual.last?.age
                == scenario.assumptions.endAge,
              sourceLedgerRevision >=
                max(
                    scenario.sourceLedgerRevision,
                    baseline.sourceLedgerRevision
                ),
              generatedAt >= scenario.createdAt else {
            throw LongTermWealthError
                .invalidProjection
        }
        let retirementYear =
            scenario.assumptions.retirementDate.year
        guard let retirement = annual.first(
            where: {
                $0.calendarYear >= retirementYear
            }
        ),
        let ending = annual.last else {
            throw LongTermWealthError
                .invalidProjection
        }
        self.id = id
        scenarioVersionID = scenario.id
        baselineID = baseline.id
        baselineCutoff = baseline.cutoff
        baselineStatus = baseline.status
        self.sourceLedgerRevision =
            sourceLedgerRevision
        self.generatedAt = generatedAt
        formulaVersion = Self.formulaVersion
        retirementNominalNetWorth =
            retirement.nominalNetWorth
        retirementRealNetWorth =
            retirement.realNetWorth
        earliestShortfallYear = annual.first {
            $0.nominalNetWorth.amount < .zero
        }?.calendarYear
        endingNominalNetWorth =
            ending.nominalNetWorth
        endingRealNetWorth = ending.realNetWorth
        self.annual = annual
        self.gaps = Array(Set(gaps)).sorted {
            $0.rawValue < $1.rawValue
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, scenarioVersionID, baselineID
        case baselineCutoff, baselineStatus
        case sourceLedgerRevision, generatedAt
        case formulaVersion
        case retirementNominalNetWorth
        case retirementRealNetWorth
        case earliestShortfallYear
        case endingNominalNetWorth
        case endingRealNetWorth
        case annual, gaps
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        let decodedAnnual =
            try prismDecodeBoundedArray(
                LongTermAnnualProjection.self,
                from: container,
                forKey: .annual,
                maximumCount:
                    Self.maximumAnnualPointCount,
                description:
                    "Long-term annual projections exceed their limit."
            )
        let ordered = decodedAnnual.sorted {
            $0.calendarYear < $1.calendarYear
        }
        let decodedEndingNominal = try container.decode(
            Money.self,
            forKey: .endingNominalNetWorth
        )
        let decodedEndingReal = try container.decode(
            Money.self,
            forKey: .endingRealNetWorth
        )
        let decodedShortfall =
            try container.decodeIfPresent(
                Int.self,
                forKey: .earliestShortfallYear
            )
        guard !decodedAnnual.isEmpty,
              decodedAnnual == ordered,
              Set(decodedAnnual.map(\.calendarYear)).count
                == decodedAnnual.count,
              try container.decode(
                  String.self,
                  forKey: .formulaVersion
              ) == Self.formulaVersion,
              let ending = decodedAnnual.last,
              ending.nominalNetWorth
                == decodedEndingNominal,
              ending.realNetWorth
                == decodedEndingReal,
              decodedAnnual.first(where: {
                  $0.nominalNetWorth.amount < .zero
              })?.calendarYear
                == decodedShortfall else {
            throw LongTermWealthError.invalidProjection
        }
        id = try container.decode(UUID.self, forKey: .id)
        scenarioVersionID = try container.decode(
            UUID.self,
            forKey: .scenarioVersionID
        )
        baselineID = try container.decode(
            UUID.self,
            forKey: .baselineID
        )
        baselineCutoff = try container.decode(
            FinancialDate.self,
            forKey: .baselineCutoff
        )
        baselineStatus = try container.decode(
            MonthEndBaselineStatus.self,
            forKey: .baselineStatus
        )
        sourceLedgerRevision = try container.decode(
            Int.self,
            forKey: .sourceLedgerRevision
        )
        generatedAt = try container.decode(
            Date.self,
            forKey: .generatedAt
        )
        guard sourceLedgerRevision >= 0,
              generatedAt.timeIntervalSince1970.isFinite else {
            throw LongTermWealthError.invalidProjection
        }
        formulaVersion = Self.formulaVersion
        retirementNominalNetWorth =
            try container.decode(
                Money.self,
                forKey: .retirementNominalNetWorth
            )
        retirementRealNetWorth =
            try container.decode(
                Money.self,
                forKey: .retirementRealNetWorth
            )
        earliestShortfallYear =
            try container.decodeIfPresent(
                Int.self,
                forKey: .earliestShortfallYear
            )
        endingNominalNetWorth =
            ending.nominalNetWorth
        endingRealNetWorth = ending.realNetWorth
        annual = decodedAnnual
        gaps = try Array(
            Set(
                prismDecodeBoundedArray(
                    LongTermProjectionGap.self,
                    from: container,
                    forKey: .gaps,
                    maximumCount:
                        LongTermProjectionGap
                            .allCases.count,
                    description:
                        "Long-term projection gaps exceed their limit."
                )
            )
        ).sorted { $0.rawValue < $1.rawValue }
        guard decodedAnnual.contains(where: {
            $0.nominalNetWorth
                == retirementNominalNetWorth
                && $0.realNetWorth
                    == retirementRealNetWorth
        }) else {
            throw LongTermWealthError.invalidProjection
        }
    }
}

public struct LongTermWealthHistory:
    Codable,
    Equatable,
    Sendable
{
    public static let maximumScenarioCount = 500
    public static let maximumProjectionCount = 1_000
    public static let maximumFundingCoverageCount =
        1_000
    public static let empty =
        try! LongTermWealthHistory()

    public let scenarios:
        [LongTermScenarioVersion]
    public let projections:
        [LongTermProjectionResult]
    public let fundingCoverage:
        [LongTermFundingCoverage]
    public let archivedFamilyIDs: Set<UUID>
    public let primaryScenarioVersionID: UUID?

    public init(
        scenarios:
            [LongTermScenarioVersion] = [],
        projections:
            [LongTermProjectionResult] = [],
        fundingCoverage:
            [LongTermFundingCoverage] = [],
        archivedFamilyIDs: Set<UUID> = [],
        primaryScenarioVersionID: UUID? = nil
    ) throws {
        guard scenarios.count
                <= Self.maximumScenarioCount,
              projections.count
                <= Self.maximumProjectionCount,
              fundingCoverage.count
                <= Self.maximumFundingCoverageCount else {
            throw LongTermWealthError
                .historyLimitExceeded
        }
        guard Set(scenarios.map(\.id)).count
                == scenarios.count,
              Set(projections.map(\.id)).count
                == projections.count,
              Set(fundingCoverage.map(\.id)).count
                == fundingCoverage.count else {
            throw LongTermWealthError
                .invalidVersion
        }
        let byID = Dictionary(
            uniqueKeysWithValues:
                scenarios.map { ($0.id, $0) }
        )
        guard Set(scenarios.map {
            "\($0.familyID.uuidString):\($0.version)"
        }).count == scenarios.count else {
            throw LongTermWealthError.invalidVersion
        }
        for scenario in scenarios {
            if let parentID = scenario.parentVersionID {
                guard let parent = byID[parentID],
                      parent.familyID == scenario.familyID,
                      parent.version + 1
                        == scenario.version,
                      parent.createdAt
                        < scenario.createdAt else {
                    throw LongTermWealthError
                        .invalidParent(scenario.id)
                }
            } else if scenario.version != 1 {
                throw LongTermWealthError
                    .invalidVersion
            }
        }
        let scenarioIDs = Set(scenarios.map(\.id))
        let projectionIDs = Set(projections.map(\.id))
        guard projections.allSatisfy({
            scenarioIDs.contains(
                $0.scenarioVersionID
            )
        }),
        fundingCoverage.allSatisfy({
            scenarioIDs.contains($0.scenarioVersionID)
                && projectionIDs.contains($0.projectionID)
        }),
        archivedFamilyIDs.isSubset(
            of: Set(scenarios.map(\.familyID))
        ),
        primaryScenarioVersionID.map(
            scenarioIDs.contains
        ) ?? true
        else {
            throw LongTermWealthError
                .invalidProjection
        }
        self.scenarios = scenarios.sorted {
            if $0.createdAt != $1.createdAt {
                return $0.createdAt < $1.createdAt
            }
            return $0.id.uuidString
                < $1.id.uuidString
        }
        self.projections = projections.sorted {
            if $0.generatedAt != $1.generatedAt {
                return $0.generatedAt < $1.generatedAt
            }
            return $0.id.uuidString
                < $1.id.uuidString
        }
        self.fundingCoverage = fundingCoverage.sorted {
            if $0.generatedAt != $1.generatedAt {
                return $0.generatedAt < $1.generatedAt
            }
            return $0.id.uuidString
                < $1.id.uuidString
        }
        self.archivedFamilyIDs =
            archivedFamilyIDs
        self.primaryScenarioVersionID =
            primaryScenarioVersionID
    }

    public func appending(
        scenario: LongTermScenarioVersion
    ) throws -> Self {
        guard !archivedFamilyIDs.contains(
            scenario.familyID
        ) else {
            throw LongTermWealthError
                .archivedFamily(scenario.familyID)
        }
        return try Self(
            scenarios: scenarios + [scenario],
            projections: projections,
            fundingCoverage: fundingCoverage,
            archivedFamilyIDs: archivedFamilyIDs,
            primaryScenarioVersionID:
                primaryScenarioVersionID
        )
    }

    public func appending(
        projection: LongTermProjectionResult
    ) throws -> Self {
        guard let scenario = scenarios.first(
            where: {
                $0.id
                    == projection.scenarioVersionID
            }
        ),
        !archivedFamilyIDs.contains(
            scenario.familyID
        ) else {
            throw LongTermWealthError
                .invalidProjection
        }
        return try Self(
            scenarios: scenarios,
            projections: projections + [projection],
            fundingCoverage: fundingCoverage,
            archivedFamilyIDs: archivedFamilyIDs,
            primaryScenarioVersionID:
                primaryScenarioVersionID
        )
    }

    public func appending(
        projection: LongTermProjectionResult,
        coverage: LongTermFundingCoverage
    ) throws -> Self {
        guard coverage.projectionID == projection.id else {
            throw LongTermWealthError.invalidProjection
        }
        return try Self(
            scenarios: scenarios,
            projections: projections + [projection],
            fundingCoverage: fundingCoverage + [coverage],
            archivedFamilyIDs: archivedFamilyIDs,
            primaryScenarioVersionID:
                primaryScenarioVersionID
        )
    }

    public func selectingPrimary(
        scenarioVersionID: UUID
    ) throws -> Self {
        guard let scenario = scenarios.first(
            where: { $0.id == scenarioVersionID }
        ),
        !archivedFamilyIDs.contains(
            scenario.familyID
        ) else {
            throw LongTermWealthError.invalidVersion
        }
        return try Self(
            scenarios: scenarios,
            projections: projections,
            fundingCoverage: fundingCoverage,
            archivedFamilyIDs: archivedFamilyIDs,
            primaryScenarioVersionID:
                scenarioVersionID
        )
    }

    public func deletingProjection(
        id: UUID,
        referencedProjectionIDs: Set<UUID>
    ) throws -> Self {
        guard projections.contains(where: {
            $0.id == id
        }),
        !referencedProjectionIDs.contains(id) else {
            throw LongTermWealthError.invalidProjection
        }
        return try Self(
            scenarios: scenarios,
            projections: projections.filter {
                $0.id != id
            },
            fundingCoverage: fundingCoverage.filter {
                $0.projectionID != id
            },
            archivedFamilyIDs: archivedFamilyIDs,
            primaryScenarioVersionID:
                primaryScenarioVersionID
        )
    }

    public func deletingScenario(
        id: UUID,
        referencedScenarioIDs: Set<UUID>
    ) throws -> Self {
        guard scenarios.contains(where: {
            $0.id == id
        }),
        !referencedScenarioIDs.contains(id),
        !projections.contains(where: {
            $0.scenarioVersionID == id
        }),
        !scenarios.contains(where: {
            $0.parentVersionID == id
        }),
        primaryScenarioVersionID != id else {
            throw LongTermWealthError.invalidVersion
        }
        return try Self(
            scenarios: scenarios.filter { $0.id != id },
            projections: projections,
            fundingCoverage: fundingCoverage,
            archivedFamilyIDs:
                archivedFamilyIDs.intersection(
                    Set(
                        scenarios.filter {
                            $0.id != id
                        }.map(\.familyID)
                    )
                ),
            primaryScenarioVersionID:
                primaryScenarioVersionID
        )
    }

    public func archiving(
        familyID: UUID
    ) throws -> Self {
        guard scenarios.contains(where: {
            $0.familyID == familyID
        }) else {
            throw LongTermWealthError.invalidVersion
        }
        return try Self(
            scenarios: scenarios,
            projections: projections,
            fundingCoverage: fundingCoverage,
            archivedFamilyIDs:
                archivedFamilyIDs.union([familyID]),
            primaryScenarioVersionID:
                scenarios.first(where: {
                    $0.id == primaryScenarioVersionID
                })?.familyID == familyID
                ? nil
                : primaryScenarioVersionID
        )
    }

    private enum CodingKeys: String, CodingKey {
        case scenarios, projections, fundingCoverage
        case archivedFamilyIDs
        case primaryScenarioVersionID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            scenarios: prismDecodeBoundedArray(
                LongTermScenarioVersion.self,
                from: container,
                forKey: .scenarios,
                maximumCount:
                    Self.maximumScenarioCount,
                description:
                    "Long-term scenarios exceed their limit."
            ),
            projections: prismDecodeBoundedArray(
                LongTermProjectionResult.self,
                from: container,
                forKey: .projections,
                maximumCount:
                    Self.maximumProjectionCount,
                description:
                    "Long-term projections exceed their limit."
            ),
            fundingCoverage:
                container.contains(.fundingCoverage)
                    ? prismDecodeBoundedArray(
                        LongTermFundingCoverage.self,
                        from: container,
                        forKey: .fundingCoverage,
                        maximumCount:
                            Self.maximumFundingCoverageCount,
                        description:
                            "Long-term funding results exceed their limit."
                    )
                    : [],
            archivedFamilyIDs: container.decode(
                Set<UUID>.self,
                forKey: .archivedFamilyIDs
            ),
            primaryScenarioVersionID:
                try container.decodeIfPresent(
                    UUID.self,
                    forKey:
                        .primaryScenarioVersionID
                )
        )
    }
}

public struct LongTermProjectionEngine: Sendable {
    public init() {}

    public func project(
        scenario: LongTermScenarioVersion,
        baseline: MonthEndFinancialBaseline,
        sourceLedgerRevision: Int,
        generatedAt: Date,
        monthlyContributionOverride: Money? = nil
    ) throws -> LongTermProjectionResult {
        guard baseline.reportingCurrency
                == scenario.reportingCurrency,
              baseline.createdAt <= generatedAt,
              scenario.assumptions.retirementDate
                .isAfter(baseline.cutoff),
              sourceLedgerRevision
                >= max(
                    scenario.sourceLedgerRevision,
                    baseline.sourceLedgerRevision
                ) else {
            throw LongTermWealthError.invalidBaseline
        }
        let currency = scenario.reportingCurrency
        var balances: [AssetCategory: Decimal] = [:]
        for fact in baseline.assets {
            guard let converted = fact.convertedValue else {
                continue
            }
            balances[fact.asset.category, default: .zero]
                += converted.amount
        }
        let liability =
            baseline.coverage.convertedLiabilityValue.amount
        guard !liability.isNaN else {
            throw LongTermWealthError.calculationFailed
        }
        let assumptions = scenario.assumptions
        let rates = Dictionary(
            uniqueKeysWithValues:
                assumptions.categoryReturns.map {
                    ($0.category, $0.annualNominalRate)
                }
        )
        if let monthlyContributionOverride {
            guard monthlyContributionOverride.currency
                    == currency,
                  monthlyContributionOverride.amount
                    >= .zero else {
                throw LongTermWealthError.invalidMoney
            }
        }
        var contribution = (
            monthlyContributionOverride
                ?? assumptions.monthlyContribution
        ).amount * 12
        var spending =
            assumptions.retirementMonthlySpending.amount
                * 12
        var pension =
            assumptions.monthlyPensionIncome.amount * 12
        var inflationFactor = Decimal(1)
        let firstYear = baseline.cutoff.year
        let count = assumptions.endAge
            - assumptions.currentAge
        var points: [LongTermAnnualProjection] = []
        for offset in 0...count {
            let year = firstYear + offset
            let age = assumptions.currentAge + offset
            let retired =
                year >= assumptions.retirementDate.year
            let annualContribution = offset == 0
                || retired ? Decimal.zero : contribution
            let annualPension = offset > 0
                && retired ? pension : Decimal.zero
            let annualSpending = offset > 0
                && retired ? spending : Decimal.zero
            let goalSpending = offset == 0
                ? Decimal.zero
                : try goalSpending(
                    assumptions.goals,
                    year: year,
                    currency: currency
                )
            let netCash = annualContribution
                + annualPension
                - annualSpending
                - goalSpending
            try allocate(
                netCash,
                into: &balances
            )
            if offset > 0 {
                for category in balances.keys {
                    if balances[category] == .zero {
                        continue
                    }
                    guard let rate = rates[category] else {
                        throw LongTermWealthError
                            .invalidReturns
                    }
                    balances[category] =
                        balances[category]!
                            * (Decimal(1) + rate)
                }
            }
            let rebalanced =
                try rebalanceIfNeeded(
                    balances: &balances,
                    strategy:
                        assumptions.allocationEvolution,
                    offset: offset
                )
            let moneyBalances = try Dictionary(
                uniqueKeysWithValues:
                    balances.map {
                        (
                            $0.key,
                            try Money(
                                $0.value,
                                currency: currency
                            )
                        )
                    }
            )
            balances = moneyBalances.mapValues(\.amount)
            let assets = longTermMoneyBalanceTotal(
                moneyBalances
            )
            let nominal = assets - liability
            if offset > 0 {
                inflationFactor *= Decimal(1)
                    + assumptions.annualInflationRate
            }
            guard inflationFactor > .zero else {
                throw LongTermWealthError
                    .calculationFailed
            }
            let real = nominal / inflationFactor
            points.append(
                try LongTermAnnualProjection(
                    calendarYear: year,
                    age: age,
                    nominalAssets: Money(
                        assets,
                        currency: currency
                    ),
                    nominalLiabilities: Money(
                        liability,
                        currency: currency
                    ),
                    realNetWorth: Money(
                        real,
                        currency: currency
                    ),
                    annualContribution: Money(
                        annualContribution,
                        currency: currency
                    ),
                    annualPensionIncome: Money(
                        annualPension,
                        currency: currency
                    ),
                    annualRetirementSpending: Money(
                        annualSpending,
                        currency: currency
                    ),
                    annualGoalSpending: Money(
                        goalSpending,
                        currency: currency
                    ),
                    categoryBalances: moneyBalances,
                    simulatedRebalance: rebalanced
                )
            )
            if offset > 0 {
                contribution *= Decimal(1)
                    + assumptions
                        .contributionAnnualGrowthRate
                spending *= Decimal(1)
                    + assumptions.spendingAnnualGrowthRate
                pension *= Decimal(1)
                    + assumptions.pensionAnnualGrowthRate
            }
        }
        var gaps: Set<LongTermProjectionGap> = [
            .staticLiabilityAssumption
        ]
        if baseline.status == .incomplete {
            gaps.insert(.baselineIncomplete)
        }
        if !baseline.coverage.unconvertedValues.isEmpty {
            gaps.insert(.unconvertedBaselineFacts)
        }
        if generatedAt.timeIntervalSince(
            baseline.cutoff.utcStartDate
        ) > 93 * 86_400 {
            gaps.insert(.baselineStale)
        }
        return try LongTermProjectionResult(
            scenario: scenario,
            baseline: baseline,
            sourceLedgerRevision: sourceLedgerRevision,
            generatedAt: generatedAt,
            annual: points,
            gaps: Array(gaps)
        )
    }

    private func allocate(
        _ cash: Decimal,
        into balances: inout [AssetCategory: Decimal]
    ) throws {
        guard !cash.isNaN else {
            throw LongTermWealthError.calculationFailed
        }
        let positiveTotal = balances.keys
            .sorted { $0.rawValue < $1.rawValue }
            .reduce(Decimal.zero) {
                $0 + max(.zero, balances[$1]!)
            }
        if positiveTotal > .zero {
            for category in balances.keys {
                let weight = max(
                    .zero,
                    balances[category]!
                ) / positiveTotal
                balances[category]! += cash * weight
            }
        } else {
            balances[.cash, default: .zero] += cash
        }
    }

    private func goalSpending(
        _ goals: [LongTermGoalAssumption],
        year: Int,
        currency: Currency
    ) throws -> Decimal {
        var total = Decimal.zero
        for goal in goals {
            guard goal.unfundedAmount.currency
                    == currency else {
                throw LongTermWealthError.invalidGoal
            }
            switch goal.fundingMode {
            case .lumpSum:
                if goal.targetDate.year == year {
                    total += goal.unfundedAmount.amount
                }
            case .annualInstallments(let years):
                let first = goal.targetDate.year
                    - years + 1
                if (first...goal.targetDate.year)
                    .contains(year) {
                    total += goal.unfundedAmount.amount
                        / Decimal(years)
                }
            }
        }
        return total
    }

    private func rebalanceIfNeeded(
        balances: inout [AssetCategory: Decimal],
        strategy: LongTermAllocationEvolution,
        offset: Int
    ) throws -> Bool {
        guard strategy.kind
                == .periodicRebalancing,
              let interval =
                strategy.rebalanceIntervalYears,
              offset > 0,
              offset % interval == 0,
              let policy =
                strategy.allocationPolicy else {
            return false
        }
        let total = longTermDecimalBalanceTotal(
            balances
        )
        guard total >= .zero else {
            return false
        }
        balances = Dictionary(
            uniqueKeysWithValues:
                policy.ranges.map {
                    (
                        $0.category,
                        total * $0.targetWeight
                    )
                }
        )
        return true
    }
}

private func longTermDecimalBalanceTotal(
    _ balances: [AssetCategory: Decimal]
) -> Decimal {
    balances.keys
        .sorted { $0.rawValue < $1.rawValue }
        .reduce(Decimal.zero) {
            $0 + balances[$1]!
        }
}

private func longTermMoneyBalanceTotal(
    _ balances: [AssetCategory: Money]
) -> Decimal {
    balances.keys
        .sorted { $0.rawValue < $1.rawValue }
        .reduce(Decimal.zero) {
            $0 + balances[$1]!.amount
        }
}
