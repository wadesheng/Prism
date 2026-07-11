import Foundation
import Testing
@testable import Prism

private let goalProjectionGoalID = UUID(
    uuidString: "00000000-0000-0000-0000-000000000501"
)!

private func goalProjectionDate(
    _ year: Int,
    _ month: Int,
    _ day: Int
) throws -> FinancialDate {
    try FinancialDate(year: year, month: month, day: day)
}

private func goalProjectionDecimal(_ value: String) throws -> Decimal {
    try #require(
        Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    )
}

private func goalProjectionGoal(
    id: UUID = goalProjectionGoalID,
    target: String = "100000",
    prepared: String = "20000",
    currency: Currency = .cny,
    targetDate: FinancialDate? = nil,
    acceptableDelayDays: Int = 30,
    archived: Bool = false
) throws -> FinancialGoal {
    try FinancialGoal(
        id: id,
        name: "购房准备金",
        kind: .housing,
        targetAmount: Money(
            goalProjectionDecimal(target),
            currency: currency
        ),
        preparedAmount: Money(
            goalProjectionDecimal(prepared),
            currency: currency
        ),
        targetDate: targetDate ?? goalProjectionDate(2027, 1, 1),
        priority: .high,
        acceptableDelayDays: acceptableDelayDays,
        isArchived: archived
    )
}

private func goalProjectionPlan(
    goalID: UUID = goalProjectionGoalID,
    monthly: String = "6000",
    currency: Currency = .cny,
    startsOn: FinancialDate? = nil
) throws -> GoalFundingPlan {
    try GoalFundingPlan(
        goalID: goalID,
        monthlyContribution: Money(
            goalProjectionDecimal(monthly),
            currency: currency
        ),
        startsOn: startsOn ?? goalProjectionDate(2026, 2, 1)
    )
}

private func goalProjectionInput(
    goal: FinancialGoal? = nil,
    plan: GoalFundingPlan? = nil,
    referenceDate: FinancialDate? = nil
) throws -> GoalProjectionInput {
    GoalProjectionInput(
        goal: try goal ?? goalProjectionGoal(),
        fundingPlan: plan,
        referenceDate: try referenceDate ?? goalProjectionDate(2026, 1, 1)
    )
}

private func requireGoalProjectionMetrics(
    _ result: GoalProjectionResult
) throws -> GoalProjectionMetrics {
    guard case let .available(metrics) = result.outcome else {
        Issue.record("Expected available goal projection metrics")
        throw GoalProjectionTestFailure.unexpectedOutcome
    }
    return metrics
}

private func requireSuggestedContribution(
    _ metrics: GoalProjectionMetrics
) throws -> Money {
    guard case let .available(amount) = metrics.suggestedMonthlyContribution else {
        Issue.record("Expected an available suggested monthly contribution")
        throw GoalProjectionTestFailure.unexpectedOutcome
    }
    return amount
}

private func requirePlanProjection(
    _ metrics: GoalProjectionMetrics
) throws -> GoalPlanProjection {
    guard case let .available(projection) = metrics.currentPlan else {
        Issue.record("Expected an available current-plan projection")
        throw GoalProjectionTestFailure.unexpectedOutcome
    }
    return projection
}

private func requireGoalProjectionUnavailable(
    _ result: GoalProjectionResult
) throws -> GoalProjectionUnavailableReason {
    guard case let .unavailable(reason) = result.outcome else {
        Issue.record("Expected a typed unavailable goal projection")
        throw GoalProjectionTestFailure.unexpectedOutcome
    }
    return reason
}

private enum GoalProjectionTestFailure: Error {
    case unexpectedOutcome
}

@Suite("Goal projection engine")
struct GoalProjectionTests {
    @Test("An 80,000 gap across twelve monthly opportunities rounds upward to 6,666.67")
    func goldenSuggestedContributionAndCurrentPlan() throws {
        let input = try goalProjectionInput(plan: goalProjectionPlan())

        let result = GoalProjectionEngine().analyze(input)
        let metrics = try requireGoalProjectionMetrics(result)
        let suggested = try requireSuggestedContribution(metrics)
        let plan = try requirePlanProjection(metrics)

        #expect(result.formulaVersion == "goal-projection-no-growth-v1")
        #expect(
            result.schedulePolicyVersion
                == "monthly-anniversary-after-reference-v1"
        )
        #expect(metrics.fundingGap == (try Money(80_000, currency: .cny)))
        #expect(metrics.suggestedInstallmentCount == 12)
        #expect(suggested == (try Money(6_666.67, currency: .cny)))
        #expect(plan.status == .offTrack)
        #expect(plan.contributionCountByTarget == 12)
        #expect(plan.contributionCountByAllowedDeadline == 12)
        #expect(plan.projectedAmountAtTarget == (try Money(92_000, currency: .cny)))
        #expect(plan.shortfallAtTarget == (try Money(8_000, currency: .cny)))
        #expect(plan.projectedFundingDate == nil)
    }

    @Test("A missing plan does not hide the funding gap or suggested contribution")
    func missingPlanStillProducesSuggestion() throws {
        let result = GoalProjectionEngine().analyze(try goalProjectionInput())
        let metrics = try requireGoalProjectionMetrics(result)

        #expect(metrics.fundingGap == (try Money(80_000, currency: .cny)))
        #expect(
            try requireSuggestedContribution(metrics)
                == (try Money(6_666.67, currency: .cny))
        )
        guard case .unavailable(reason: .missingFundingPlan) = metrics.currentPlan else {
            Issue.record("Expected a missingFundingPlan assessment")
            return
        }
    }

    @Test("An already funded goal has zero gap and no plan-dependent risk")
    func alreadyFunded() throws {
        let goal = try goalProjectionGoal(target: "100", prepared: "120")
        let metrics = try requireGoalProjectionMetrics(
            GoalProjectionEngine().analyze(
                try goalProjectionInput(goal: goal)
            )
        )
        let plan = try requirePlanProjection(metrics)

        #expect(metrics.fundingGap == Money.zero(currency: .cny))
        #expect(
            try requireSuggestedContribution(metrics)
                == Money.zero(currency: .cny)
        )
        #expect(plan.status == .alreadyFunded)
        #expect(plan.projectedAmountAtTarget == (try Money(120, currency: .cny)))
        #expect(plan.shortfallAtTarget == Money.zero(currency: .cny))
        #expect(plan.projectedFundingDate == (try goalProjectionDate(2026, 1, 1)))
    }

    @Test("A goal past its acceptable deadline remains explicitly overdue")
    func overdueGoal() throws {
        let goal = try goalProjectionGoal(
            target: "1000",
            prepared: "0",
            targetDate: goalProjectionDate(2026, 3, 1),
            acceptableDelayDays: 31
        )
        let plan = try goalProjectionPlan(
            monthly: "400",
            startsOn: goalProjectionDate(2026, 2, 1)
        )
        let metrics = try requireGoalProjectionMetrics(
            GoalProjectionEngine().analyze(
                try goalProjectionInput(
                    goal: goal,
                    plan: plan,
                    referenceDate: goalProjectionDate(2026, 4, 2)
                )
            )
        )

        guard case .unavailable(reason: .noRemainingMonthlyInstallments)
            = metrics.suggestedMonthlyContribution else {
            Issue.record("Expected noRemainingMonthlyInstallments")
            return
        }
        #expect(try requirePlanProjection(metrics).status == .overdue)
    }

    @Test("A zero-contribution plan with a live deadline is stalled")
    func stalledPlan() throws {
        let plan = try goalProjectionPlan(monthly: "0")
        let metrics = try requireGoalProjectionMetrics(
            GoalProjectionEngine().analyze(
                try goalProjectionInput(plan: plan)
            )
        )
        let projection = try requirePlanProjection(metrics)

        #expect(projection.status == .stalled)
        #expect(
            projection.projectedAmountAtTarget
                == (try Money(20_000, currency: .cny))
        )
        #expect(
            projection.shortfallAtTarget
                == (try Money(80_000, currency: .cny))
        )
        #expect(projection.projectedFundingDate == nil)
    }

    @Test("A plan funded only during the accepted delay is distinguished from on-track")
    func acceptableDelay() throws {
        let goal = try goalProjectionGoal(
            target: "1000",
            prepared: "0",
            targetDate: goalProjectionDate(2026, 3, 1),
            acceptableDelayDays: 31
        )
        let plan = try goalProjectionPlan(
            monthly: "400",
            startsOn: goalProjectionDate(2026, 2, 1)
        )
        let metrics = try requireGoalProjectionMetrics(
            GoalProjectionEngine().analyze(
                try goalProjectionInput(goal: goal, plan: plan)
            )
        )
        let projection = try requirePlanProjection(metrics)

        #expect(projection.status == .withinAcceptableDelay)
        #expect(projection.contributionCountByTarget == 2)
        #expect(projection.contributionCountByAllowedDeadline == 3)
        #expect(projection.projectedAmountAtTarget == (try Money(800, currency: .cny)))
        #expect(
            projection.projectedAmountAtAllowedDeadline
                == (try Money(1_200, currency: .cny))
        )
        #expect(projection.shortfallAtTarget == (try Money(200, currency: .cny)))
        #expect(
            projection.shortfallAtAllowedDeadline
                == Money.zero(currency: .cny)
        )
        #expect(
            projection.projectedFundingDate
                == (try goalProjectionDate(2026, 4, 1))
        )
    }

    @Test("A plan for another goal is rejected explicitly")
    func planGoalMismatch() throws {
        let otherID = UUID(
            uuidString: "00000000-0000-0000-0000-000000000502"
        )!
        let result = GoalProjectionEngine().analyze(
            try goalProjectionInput(
                plan: goalProjectionPlan(goalID: otherID)
            )
        )

        #expect(
            try requireGoalProjectionUnavailable(result)
                == .fundingPlanGoalMismatch(
                    expected: goalProjectionGoalID,
                    actual: otherID
                )
        )
    }

    @Test("A plan in a different currency is rejected explicitly")
    func planCurrencyMismatch() throws {
        let result = GoalProjectionEngine().analyze(
            try goalProjectionInput(
                plan: goalProjectionPlan(currency: .usd)
            )
        )

        #expect(
            try requireGoalProjectionUnavailable(result)
                == .fundingPlanCurrencyMismatch(expected: .cny, actual: .usd)
        )
    }

    @Test("A plan beginning after the target date is not silently projected")
    func planStartsAfterTarget() throws {
        let goal = try goalProjectionGoal(
            targetDate: goalProjectionDate(2026, 3, 1)
        )
        let plan = try goalProjectionPlan(
            startsOn: goalProjectionDate(2026, 4, 1)
        )
        let result = GoalProjectionEngine().analyze(
            try goalProjectionInput(goal: goal, plan: plan)
        )

        #expect(
            try requireGoalProjectionUnavailable(result)
                == .fundingPlanStartsAfterTarget
        )
    }

    @Test("Month-end schedules remain anchored instead of drifting through February")
    func monthEndAnchor() throws {
        let goal = try goalProjectionGoal(
            target: "300",
            prepared: "0",
            targetDate: goalProjectionDate(2026, 3, 30),
            acceptableDelayDays: 0
        )
        let plan = try goalProjectionPlan(
            monthly: "100",
            startsOn: goalProjectionDate(2026, 1, 31)
        )
        let metrics = try requireGoalProjectionMetrics(
            GoalProjectionEngine().analyze(
                try goalProjectionInput(
                    goal: goal,
                    plan: plan,
                    referenceDate: goalProjectionDate(2026, 1, 30)
                )
            )
        )
        let projection = try requirePlanProjection(metrics)

        #expect(metrics.suggestedInstallmentCount == 2)
        #expect(
            try requireSuggestedContribution(metrics)
                == (try Money(150, currency: .cny))
        )
        #expect(projection.contributionCountByTarget == 2)
        #expect(projection.projectedAmountAtTarget == (try Money(200, currency: .cny)))
        #expect(projection.shortfallAtTarget == (try Money(100, currency: .cny)))
        #expect(projection.status == .offTrack)
    }

    @Test("A missing plan keeps the reference-day anchor after a clipped February date")
    func missingPlanMonthEndAnchor() throws {
        let goal = try goalProjectionGoal(
            target: "300",
            prepared: "0",
            targetDate: goalProjectionDate(2026, 3, 30),
            acceptableDelayDays: 0
        )
        let metrics = try requireGoalProjectionMetrics(
            GoalProjectionEngine().analyze(
                try goalProjectionInput(
                    goal: goal,
                    referenceDate: goalProjectionDate(2026, 1, 31)
                )
            )
        )

        #expect(metrics.suggestedInstallmentCount == 1)
        #expect(
            try requireSuggestedContribution(metrics)
                == (try Money(300, currency: .cny))
        )
    }

    @Test("A deadline in the final supported month does not require an out-of-range sentinel")
    func supportedYearUpperBoundary() throws {
        let goal = try goalProjectionGoal(
            target: "100",
            prepared: "0",
            targetDate: goalProjectionDate(2200, 12, 31),
            acceptableDelayDays: 0
        )
        let metrics = try requireGoalProjectionMetrics(
            GoalProjectionEngine().analyze(
                try goalProjectionInput(
                    goal: goal,
                    referenceDate: goalProjectionDate(2200, 10, 31)
                )
            )
        )

        #expect(metrics.suggestedInstallmentCount == 2)
        #expect(
            try requireSuggestedContribution(metrics)
                == (try Money(50, currency: .cny))
        )
    }

    @Test("Archived goals remain explicitly unavailable")
    func archivedGoal() throws {
        let goal = try goalProjectionGoal(archived: true)
        let result = GoalProjectionEngine().analyze(
            try goalProjectionInput(goal: goal)
        )

        #expect(try requireGoalProjectionUnavailable(result) == .archivedGoal)
    }

    @Test("Result Codable round trip preserves evidence and rejects formula tampering")
    func codableAndTamperResistance() throws {
        let result = GoalProjectionEngine().analyze(
            try goalProjectionInput(plan: goalProjectionPlan())
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let encoded = try encoder.encode(result)

        #expect(try decoder.decode(GoalProjectionResult.self, from: encoded) == result)

        var object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object["formulaVersion"] = "tampered-goal-formula"
        let tampered = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: DecodingError.self) {
            try decoder.decode(GoalProjectionResult.self, from: tampered)
        }
    }

    @Test("Projection overflow is surfaced as a typed unavailable result")
    func overflow() throws {
        let huge = Decimal.greatestFiniteMagnitude
        let goal = try FinancialGoal(
            id: goalProjectionGoalID,
            name: "极值目标",
            kind: .custom,
            targetAmount: Money(huge, currency: .cny),
            preparedAmount: Money.zero(currency: .cny),
            targetDate: goalProjectionDate(2027, 1, 1),
            priority: .low,
            acceptableDelayDays: 0
        )
        let plan = try GoalFundingPlan(
            goalID: goal.id,
            monthlyContribution: Money(huge, currency: .cny),
            startsOn: goalProjectionDate(2026, 2, 1)
        )
        let result = GoalProjectionEngine().analyze(
            try goalProjectionInput(goal: goal, plan: plan)
        )

        #expect(
            try requireGoalProjectionUnavailable(result)
                == .calculation(.overflow)
        )
    }
}
