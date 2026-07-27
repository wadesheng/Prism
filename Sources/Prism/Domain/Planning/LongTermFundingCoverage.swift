import Foundation

public enum LongTermComparisonMode:
    String,
    Codable,
    Hashable,
    Sendable
{
    case assumptionChange
    case financialFactChange
}

public enum LongTermComparisonIncompatibility:
    String,
    Error,
    Codable,
    Hashable,
    Sendable
{
    case missingScenario
    case missingBaseline
    case wrongScenarioRelationship
    case wrongBaselineRelationship
    case reportingCurrency
    case formulaVersion
    case baselineSchema
    case retirementBoundary
}

public struct LongTermProjectionComparison:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let mode: LongTermComparisonMode
    public let leftProjectionID: UUID
    public let rightProjectionID: UUID
    public let changedAssumptions:
        [LongTermScenarioChangeField]
    public let retirementNominalDifference: Money
    public let retirementRealDifference: Money
    public let endingNominalDifference: Money
    public let endingRealDifference: Money
    public let leftShortfallYear: Int?
    public let rightShortfallYear: Int?
    public let addedGaps: [LongTermProjectionGap]
    public let removedGaps: [LongTermProjectionGap]

    public init(
        mode: LongTermComparisonMode,
        left: LongTermProjectionResult,
        right: LongTermProjectionResult,
        changedAssumptions:
            [LongTermScenarioChangeField]
    ) throws {
        guard left.endingNominalNetWorth.currency
                == right.endingNominalNetWorth.currency else {
            throw LongTermComparisonIncompatibility
                .reportingCurrency
        }
        self.mode = mode
        leftProjectionID = left.id
        rightProjectionID = right.id
        self.changedAssumptions = Array(
            Set(changedAssumptions)
        ).sorted { $0.rawValue < $1.rawValue }
        retirementNominalDifference = try right
            .retirementNominalNetWorth.subtracting(
                left.retirementNominalNetWorth
            )
        retirementRealDifference = try right
            .retirementRealNetWorth.subtracting(
                left.retirementRealNetWorth
            )
        endingNominalDifference = try right
            .endingNominalNetWorth.subtracting(
                left.endingNominalNetWorth
            )
        endingRealDifference = try right
            .endingRealNetWorth.subtracting(
                left.endingRealNetWorth
            )
        leftShortfallYear = left.earliestShortfallYear
        rightShortfallYear = right.earliestShortfallYear
        addedGaps = Array(
            Set(right.gaps).subtracting(left.gaps)
        ).sorted { $0.rawValue < $1.rawValue }
        removedGaps = Array(
            Set(left.gaps).subtracting(right.gaps)
        ).sorted { $0.rawValue < $1.rawValue }
    }
}

public struct LongTermProjectionComparisonService:
    Sendable
{
    public init() {}

    public func compare(
        left: LongTermProjectionResult,
        right: LongTermProjectionResult,
        mode: LongTermComparisonMode,
        history: LongTermWealthHistory,
        baselines: MonthEndBaselineHistory
    ) throws -> LongTermProjectionComparison {
        guard left.formulaVersion
                == right.formulaVersion else {
            throw LongTermComparisonIncompatibility
                .formulaVersion
        }
        guard let leftScenario = history.scenarios.first(
            where: { $0.id == left.scenarioVersionID }
        ),
        let rightScenario = history.scenarios.first(
            where: { $0.id == right.scenarioVersionID }
        ) else {
            throw LongTermComparisonIncompatibility
                .missingScenario
        }
        guard let leftBaseline =
                baselines.baselines.first(
                    where: { $0.id == left.baselineID }
                ),
              let rightBaseline =
                baselines.baselines.first(
                    where: { $0.id == right.baselineID }
                ) else {
            throw LongTermComparisonIncompatibility
                .missingBaseline
        }
        guard leftBaseline.reportingCurrency
                == rightBaseline.reportingCurrency,
              leftScenario.reportingCurrency
                == rightScenario.reportingCurrency else {
            throw LongTermComparisonIncompatibility
                .reportingCurrency
        }
        guard leftBaseline.schemaVersion
                == rightBaseline.schemaVersion,
              leftBaseline.formulaVersion
                == rightBaseline.formulaVersion else {
            throw LongTermComparisonIncompatibility
                .baselineSchema
        }

        let changes: [LongTermScenarioChangeField]
        switch mode {
        case .assumptionChange:
            guard left.baselineID == right.baselineID else {
                throw LongTermComparisonIncompatibility
                    .wrongBaselineRelationship
            }
            guard leftScenario.familyID
                    == rightScenario.familyID,
                  leftScenario.id != rightScenario.id else {
                throw LongTermComparisonIncompatibility
                    .wrongScenarioRelationship
            }
            changes = rightScenario.changedFields
        case .financialFactChange:
            guard left.scenarioVersionID
                    == right.scenarioVersionID else {
                throw LongTermComparisonIncompatibility
                    .wrongScenarioRelationship
            }
            guard left.baselineID != right.baselineID else {
                throw LongTermComparisonIncompatibility
                    .wrongBaselineRelationship
            }
            guard leftScenario.assumptions.retirementDate
                    .isAfter(leftBaseline.cutoff),
                  leftScenario.assumptions.retirementDate
                    .isAfter(rightBaseline.cutoff) else {
                throw LongTermComparisonIncompatibility
                    .retirementBoundary
            }
            changes = []
        }
        return try LongTermProjectionComparison(
            mode: mode,
            left: left,
            right: right,
            changedAssumptions: changes
        )
    }
}

public enum LongTermFundingCoverageStatus:
    String,
    Codable,
    Hashable,
    Sendable
{
    case alreadySatisfied
    case solved
    case unreachable
    case nonMonotonic
    case incompleteEvidence
}

public struct LongTermFundingCoverage:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public static let formulaVersion =
        "long-term-funding-bisection-v1"

    public let id: UUID
    public let scenarioVersionID: UUID
    public let baselineID: UUID
    public let projectionID: UUID
    public let generatedAt: Date
    public let formulaVersion: String
    public let status: LongTermFundingCoverageStatus
    public let currentMonthlyContribution: Money
    public let requiredMonthlyLowerBound: Money?
    public let requiredMonthlyUpperBound: Money?
    public let additionalMonthlyUpperBound: Money?
    public let retirementNominalNetWorth: Money
    public let retirementRealNetWorth: Money
    public let earliestShortfallYear: Int?
    public let endingNominalNetWorth: Money
    public let endingRealNetWorth: Money
    public let iterations: Int

    public init(
        id: UUID = UUID(),
        scenario: LongTermScenarioVersion,
        baseline: MonthEndFinancialBaseline,
        projection: LongTermProjectionResult,
        generatedAt: Date,
        status: LongTermFundingCoverageStatus,
        requiredMonthlyLowerBound: Money?,
        requiredMonthlyUpperBound: Money?,
        iterations: Int
    ) throws {
        let current =
            scenario.assumptions.monthlyContribution
        guard baseline.id == projection.baselineID,
              projection.scenarioVersionID == scenario.id,
              current.currency == baseline.reportingCurrency,
              (requiredMonthlyLowerBound?.currency
                    ?? current.currency) == current.currency,
              (requiredMonthlyUpperBound?.currency
                    ?? current.currency) == current.currency,
              iterations >= 0,
              iterations <= 128 else {
            throw LongTermWealthError.invalidProjection
        }
        self.id = id
        scenarioVersionID = scenario.id
        baselineID = baseline.id
        projectionID = projection.id
        self.generatedAt = generatedAt
        formulaVersion = Self.formulaVersion
        self.status = status
        currentMonthlyContribution = current
        self.requiredMonthlyLowerBound =
            requiredMonthlyLowerBound
        self.requiredMonthlyUpperBound =
            requiredMonthlyUpperBound
        if let upper = requiredMonthlyUpperBound {
            additionalMonthlyUpperBound = try Money(
                max(.zero, upper.amount - current.amount),
                currency: current.currency
            )
        } else {
            additionalMonthlyUpperBound = nil
        }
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
        self.iterations = iterations
    }

    private enum CodingKeys: String, CodingKey {
        case id, scenarioVersionID, baselineID
        case projectionID, generatedAt
        case formulaVersion, status
        case currentMonthlyContribution
        case requiredMonthlyLowerBound
        case requiredMonthlyUpperBound
        case additionalMonthlyUpperBound
        case retirementNominalNetWorth
        case retirementRealNetWorth
        case earliestShortfallYear
        case endingNominalNetWorth
        case endingRealNetWorth, iterations
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        let current = try container.decode(
            Money.self,
            forKey: .currentMonthlyContribution
        )
        let lower = try container.decodeIfPresent(
            Money.self,
            forKey: .requiredMonthlyLowerBound
        )
        let upper = try container.decodeIfPresent(
            Money.self,
            forKey: .requiredMonthlyUpperBound
        )
        let additional =
            try container.decodeIfPresent(
                Money.self,
                forKey:
                    .additionalMonthlyUpperBound
            )
        let decodedStatus = try container.decode(
            LongTermFundingCoverageStatus.self,
            forKey: .status
        )
        let expectedAdditional = try upper.map {
            try Money(
                max(.zero, $0.amount - current.amount),
                currency: current.currency
            )
        }
        let boundsAreValid: Bool
        switch decodedStatus {
        case .solved:
            boundsAreValid = lower != nil
                && upper != nil
                && lower!.amount <= upper!.amount
        case .alreadySatisfied:
            boundsAreValid = lower == current
                && upper == current
        case .unreachable, .nonMonotonic,
             .incompleteEvidence:
            boundsAreValid = lower == nil
                && upper == nil
        }
        let decodedIterations = try container.decode(
            Int.self,
            forKey: .iterations
        )
        guard try container.decode(
                  String.self,
                  forKey: .formulaVersion
              ) == Self.formulaVersion,
              current.amount >= .zero,
              (lower?.currency ?? current.currency)
                == current.currency,
              (upper?.currency ?? current.currency)
                == current.currency,
              additional == expectedAdditional,
              boundsAreValid,
              (0...128).contains(
                  decodedIterations
              ) else {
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
        projectionID = try container.decode(
            UUID.self,
            forKey: .projectionID
        )
        generatedAt = try container.decode(
            Date.self,
            forKey: .generatedAt
        )
        guard generatedAt.timeIntervalSince1970.isFinite else {
            throw LongTermWealthError.invalidTimestamp
        }
        formulaVersion = Self.formulaVersion
        status = decodedStatus
        currentMonthlyContribution = current
        requiredMonthlyLowerBound = lower
        requiredMonthlyUpperBound = upper
        additionalMonthlyUpperBound = additional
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
            try container.decode(
                Money.self,
                forKey: .endingNominalNetWorth
            )
        endingRealNetWorth =
            try container.decode(
                Money.self,
                forKey: .endingRealNetWorth
            )
        iterations = decodedIterations
    }
}

public struct LongTermFundingCoverageSolver:
    Sendable
{
    public static let maximumIterations = 128

    public init() {}

    public func solve(
        scenario: LongTermScenarioVersion,
        baseline: MonthEndFinancialBaseline,
        sourceLedgerRevision: Int,
        generatedAt: Date,
        maximumMonthlyContribution: Money,
        tolerance: Money
    ) throws -> (
        projection: LongTermProjectionResult,
        coverage: LongTermFundingCoverage
    ) {
        let currency = scenario.reportingCurrency
        guard maximumMonthlyContribution.currency
                == currency,
              tolerance.currency == currency,
              maximumMonthlyContribution.amount
                >= scenario.assumptions
                    .monthlyContribution.amount,
              maximumMonthlyContribution.amount >= .zero,
              tolerance.amount > .zero else {
            throw LongTermWealthError.invalidMoney
        }
        let engine = LongTermProjectionEngine()
        let current = try engine.project(
            scenario: scenario,
            baseline: baseline,
            sourceLedgerRevision: sourceLedgerRevision,
            generatedAt: generatedAt
        )
        if current.gaps.contains(.baselineIncomplete)
            || current.gaps.contains(
                .unconvertedBaselineFacts
            ) {
            return (
                current,
                try LongTermFundingCoverage(
                    scenario: scenario,
                    baseline: baseline,
                    projection: current,
                    generatedAt: generatedAt,
                    status: .incompleteEvidence,
                    requiredMonthlyLowerBound: nil,
                    requiredMonthlyUpperBound: nil,
                    iterations: 0
                )
            )
        }
        if current.endingRealNetWorth.amount >= .zero {
            return (
                current,
                try LongTermFundingCoverage(
                    scenario: scenario,
                    baseline: baseline,
                    projection: current,
                    generatedAt: generatedAt,
                    status: .alreadySatisfied,
                    requiredMonthlyLowerBound:
                        scenario.assumptions
                            .monthlyContribution,
                    requiredMonthlyUpperBound:
                        scenario.assumptions
                            .monthlyContribution,
                    iterations: 0
                )
            )
        }

        let maximumProjection = try engine.project(
            scenario: scenario,
            baseline: baseline,
            sourceLedgerRevision: sourceLedgerRevision,
            generatedAt: generatedAt,
            monthlyContributionOverride:
                maximumMonthlyContribution
        )
        guard maximumProjection.endingRealNetWorth.amount
                >= .zero else {
            return (
                current,
                try LongTermFundingCoverage(
                    scenario: scenario,
                    baseline: baseline,
                    projection: current,
                    generatedAt: generatedAt,
                    status: .unreachable,
                    requiredMonthlyLowerBound: nil,
                    requiredMonthlyUpperBound: nil,
                    iterations: 1
                )
            )
        }

        var lower = scenario.assumptions
            .monthlyContribution.amount
        var upper = maximumMonthlyContribution.amount
        let midpoint = (lower + upper) / 2
        let midpointProjection = try engine.project(
            scenario: scenario,
            baseline: baseline,
            sourceLedgerRevision: sourceLedgerRevision,
            generatedAt: generatedAt,
            monthlyContributionOverride: Money(
                midpoint,
                currency: currency
            )
        )
        guard midpointProjection.endingRealNetWorth.amount
                >= current.endingRealNetWorth.amount,
              maximumProjection.endingRealNetWorth.amount
                >= midpointProjection
                    .endingRealNetWorth.amount else {
            return (
                current,
                try LongTermFundingCoverage(
                    scenario: scenario,
                    baseline: baseline,
                    projection: current,
                    generatedAt: generatedAt,
                    status: .nonMonotonic,
                    requiredMonthlyLowerBound: nil,
                    requiredMonthlyUpperBound: nil,
                    iterations: 2
                )
            )
        }

        var iterations = 0
        while upper - lower > tolerance.amount,
              iterations < Self.maximumIterations {
            let candidate = (lower + upper) / 2
            let result = try engine.project(
                scenario: scenario,
                baseline: baseline,
                sourceLedgerRevision:
                    sourceLedgerRevision,
                generatedAt: generatedAt,
                monthlyContributionOverride: Money(
                    candidate,
                    currency: currency
                )
            )
            if result.endingRealNetWorth.amount
                >= .zero {
                upper = candidate
            } else {
                lower = candidate
            }
            iterations += 1
        }
        let lowerMoney = try Money(
            lower,
            currency: currency
        )
        let upperMoney = try Money(
            upper,
            currency: currency
        )
        return (
            current,
            try LongTermFundingCoverage(
                scenario: scenario,
                baseline: baseline,
                projection: current,
                generatedAt: generatedAt,
                status: .solved,
                requiredMonthlyLowerBound:
                    lowerMoney,
                requiredMonthlyUpperBound:
                    upperMoney,
                iterations: iterations
            )
        )
    }
}
