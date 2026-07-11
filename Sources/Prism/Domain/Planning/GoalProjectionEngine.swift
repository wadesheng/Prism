import Foundation

public struct GoalProjectionInput: Codable, Equatable, Sendable {
    public let goal: FinancialGoal
    public let fundingPlan: GoalFundingPlan?
    public let referenceDate: FinancialDate

    public init(
        goal: FinancialGoal,
        fundingPlan: GoalFundingPlan?,
        referenceDate: FinancialDate
    ) {
        self.goal = goal
        self.fundingPlan = fundingPlan
        self.referenceDate = referenceDate
    }
}

public enum GoalAttainmentStatus: String, Codable, Equatable, Sendable {
    case alreadyFunded
    case onTrack
    case withinAcceptableDelay
    case offTrack
    case stalled
    case overdue
}

private enum GoalProjectionMoneyErrorCode: String, Codable {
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

public enum SuggestedContributionUnavailableReason: Codable, Equatable, Sendable {
    case noRemainingMonthlyInstallments
    case calculation(MoneyError)

    private enum Kind: String, Codable {
        case noRemainingMonthlyInstallments
        case calculation
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .noRemainingMonthlyInstallments:
            self = .noRemainingMonthlyInstallments
        case .calculation:
            self = .calculation(
                try container.decode(GoalProjectionMoneyErrorCode.self, forKey: .error)
                    .moneyError
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .noRemainingMonthlyInstallments:
            try container.encode(Kind.noRemainingMonthlyInstallments, forKey: .kind)
        case let .calculation(error):
            try container.encode(Kind.calculation, forKey: .kind)
            try container.encode(GoalProjectionMoneyErrorCode(error), forKey: .error)
        }
    }
}

public enum SuggestedMonthlyContribution: Codable, Equatable, Sendable {
    case available(Money)
    case unavailable(reason: SuggestedContributionUnavailableReason)

    private enum Kind: String, Codable {
        case available
        case unavailable
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case amount
        case reason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            self = .available(try container.decode(Money.self, forKey: .amount))
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(
                    SuggestedContributionUnavailableReason.self,
                    forKey: .reason
                )
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(amount):
            try container.encode(Kind.available, forKey: .kind)
            try container.encode(amount, forKey: .amount)
        case let .unavailable(reason):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public enum GoalPlanUnavailableReason: String, Codable, Equatable, Sendable {
    case missingFundingPlan
}

public struct GoalPlanProjection: Codable, Equatable, Sendable {
    public let status: GoalAttainmentStatus
    public let contributionCountByTarget: Int
    public let contributionCountByAllowedDeadline: Int
    public let projectedAmountAtTarget: Money
    public let projectedAmountAtAllowedDeadline: Money
    public let shortfallAtTarget: Money
    public let shortfallAtAllowedDeadline: Money
    public let projectedFundingDate: FinancialDate?

    fileprivate init(
        status: GoalAttainmentStatus,
        contributionCountByTarget: Int,
        contributionCountByAllowedDeadline: Int,
        projectedAmountAtTarget: Money,
        projectedAmountAtAllowedDeadline: Money,
        shortfallAtTarget: Money,
        shortfallAtAllowedDeadline: Money,
        projectedFundingDate: FinancialDate?
    ) {
        self.status = status
        self.contributionCountByTarget = contributionCountByTarget
        self.contributionCountByAllowedDeadline = contributionCountByAllowedDeadline
        self.projectedAmountAtTarget = projectedAmountAtTarget
        self.projectedAmountAtAllowedDeadline = projectedAmountAtAllowedDeadline
        self.shortfallAtTarget = shortfallAtTarget
        self.shortfallAtAllowedDeadline = shortfallAtAllowedDeadline
        self.projectedFundingDate = projectedFundingDate
    }
}

public enum GoalPlanProjectionOutcome: Codable, Equatable, Sendable {
    case available(GoalPlanProjection)
    case unavailable(reason: GoalPlanUnavailableReason)

    private enum Kind: String, Codable {
        case available
        case unavailable
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case projection
        case reason
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .available:
            self = .available(
                try container.decode(GoalPlanProjection.self, forKey: .projection)
            )
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(GoalPlanUnavailableReason.self, forKey: .reason)
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .available(projection):
            try container.encode(Kind.available, forKey: .kind)
            try container.encode(projection, forKey: .projection)
        case let .unavailable(reason):
            try container.encode(Kind.unavailable, forKey: .kind)
            try container.encode(reason, forKey: .reason)
        }
    }
}

public struct GoalProjectionMetrics: Codable, Equatable, Sendable {
    public let fundingGap: Money
    public let suggestedInstallmentCount: Int
    public let suggestedMonthlyContribution: SuggestedMonthlyContribution
    public let currentPlan: GoalPlanProjectionOutcome

    fileprivate init(
        fundingGap: Money,
        suggestedInstallmentCount: Int,
        suggestedMonthlyContribution: SuggestedMonthlyContribution,
        currentPlan: GoalPlanProjectionOutcome
    ) {
        self.fundingGap = fundingGap
        self.suggestedInstallmentCount = suggestedInstallmentCount
        self.suggestedMonthlyContribution = suggestedMonthlyContribution
        self.currentPlan = currentPlan
    }
}

public enum GoalProjectionUnavailableReason: Codable, Equatable, Sendable {
    case archivedGoal
    case fundingPlanGoalMismatch(expected: UUID, actual: UUID)
    case fundingPlanCurrencyMismatch(expected: Currency, actual: Currency)
    case fundingPlanStartsAfterTarget
    case dateNotRepresentable
    case calculation(MoneyError)

    private enum Kind: String, Codable {
        case archivedGoal
        case fundingPlanGoalMismatch
        case fundingPlanCurrencyMismatch
        case fundingPlanStartsAfterTarget
        case dateNotRepresentable
        case calculation
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case expectedID
        case actualID
        case expectedCurrency
        case actualCurrency
        case error
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .archivedGoal:
            self = .archivedGoal
        case .fundingPlanGoalMismatch:
            let expected = try container.decode(UUID.self, forKey: .expectedID)
            let actual = try container.decode(UUID.self, forKey: .actualID)
            guard expected != actual else {
                throw DecodingError.dataCorruptedError(
                    forKey: .actualID,
                    in: container,
                    debugDescription: "A goal identifier mismatch needs distinct identifiers."
                )
            }
            self = .fundingPlanGoalMismatch(expected: expected, actual: actual)
        case .fundingPlanCurrencyMismatch:
            let expected = try container.decode(Currency.self, forKey: .expectedCurrency)
            let actual = try container.decode(Currency.self, forKey: .actualCurrency)
            guard expected != actual else {
                throw DecodingError.dataCorruptedError(
                    forKey: .actualCurrency,
                    in: container,
                    debugDescription: "A funding-plan currency mismatch needs distinct currencies."
                )
            }
            self = .fundingPlanCurrencyMismatch(expected: expected, actual: actual)
        case .fundingPlanStartsAfterTarget:
            self = .fundingPlanStartsAfterTarget
        case .dateNotRepresentable:
            self = .dateNotRepresentable
        case .calculation:
            self = .calculation(
                try container.decode(GoalProjectionMoneyErrorCode.self, forKey: .error)
                    .moneyError
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .archivedGoal:
            try container.encode(Kind.archivedGoal, forKey: .kind)
        case let .fundingPlanGoalMismatch(expected, actual):
            guard expected != actual else {
                throw Self.invalidEncoding(self, encoder: encoder)
            }
            try container.encode(Kind.fundingPlanGoalMismatch, forKey: .kind)
            try container.encode(expected, forKey: .expectedID)
            try container.encode(actual, forKey: .actualID)
        case let .fundingPlanCurrencyMismatch(expected, actual):
            guard expected != actual else {
                throw Self.invalidEncoding(self, encoder: encoder)
            }
            try container.encode(Kind.fundingPlanCurrencyMismatch, forKey: .kind)
            try container.encode(expected, forKey: .expectedCurrency)
            try container.encode(actual, forKey: .actualCurrency)
        case .fundingPlanStartsAfterTarget:
            try container.encode(Kind.fundingPlanStartsAfterTarget, forKey: .kind)
        case .dateNotRepresentable:
            try container.encode(Kind.dateNotRepresentable, forKey: .kind)
        case let .calculation(error):
            try container.encode(Kind.calculation, forKey: .kind)
            try container.encode(GoalProjectionMoneyErrorCode(error), forKey: .error)
        }
    }

    private static func invalidEncoding(
        _ value: GoalProjectionUnavailableReason,
        encoder: Encoder
    ) -> EncodingError {
        .invalidValue(
            value,
            EncodingError.Context(
                codingPath: encoder.codingPath,
                debugDescription: "The unavailable reason contains incoherent evidence."
            )
        )
    }
}

public enum GoalProjectionOutcome: Codable, Equatable, Sendable {
    case available(GoalProjectionMetrics)
    case unavailable(reason: GoalProjectionUnavailableReason)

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
                try container.decode(GoalProjectionMetrics.self, forKey: .metrics)
            )
        case .unavailable:
            self = .unavailable(
                reason: try container.decode(GoalProjectionUnavailableReason.self, forKey: .reason)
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

public struct GoalProjectionResult: Codable, Equatable, Sendable {
    public let input: GoalProjectionInput
    public let outcome: GoalProjectionOutcome
    public let formulaVersion: String
    public let schedulePolicyVersion: String

    fileprivate init(
        input: GoalProjectionInput,
        outcome: GoalProjectionOutcome,
        formulaVersion: String,
        schedulePolicyVersion: String
    ) {
        self.input = input
        self.outcome = outcome
        self.formulaVersion = formulaVersion
        self.schedulePolicyVersion = schedulePolicyVersion
    }

    private enum CodingKeys: String, CodingKey {
        case input
        case outcome
        case formulaVersion
        case schedulePolicyVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let input = try container.decode(GoalProjectionInput.self, forKey: .input)
        let encodedOutcome = try container.decode(GoalProjectionOutcome.self, forKey: .outcome)
        let encodedFormulaVersion = try container.decode(String.self, forKey: .formulaVersion)
        let encodedScheduleVersion = try container.decode(
            String.self,
            forKey: .schedulePolicyVersion
        )
        let derived = GoalProjectionEngine().analyze(input)

        guard encodedOutcome == derived.outcome,
              encodedFormulaVersion == derived.formulaVersion,
              encodedScheduleVersion == derived.schedulePolicyVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .outcome,
                in: container,
                debugDescription: "Goal projection evidence does not match the deterministic result."
            )
        }
        self = derived
    }

    public func encode(to encoder: Encoder) throws {
        let derived = GoalProjectionEngine().analyze(input)
        guard self == derived else {
            throw EncodingError.invalidValue(
                self,
                EncodingError.Context(
                    codingPath: encoder.codingPath,
                    debugDescription: "Goal projection evidence does not match its input."
                )
            )
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(input, forKey: .input)
        try container.encode(outcome, forKey: .outcome)
        try container.encode(formulaVersion, forKey: .formulaVersion)
        try container.encode(schedulePolicyVersion, forKey: .schedulePolicyVersion)
    }
}

public struct GoalProjectionEngine: Sendable {
    public static let formulaVersion = "goal-projection-no-growth-v1"
    public static let schedulePolicyVersion = "monthly-anniversary-after-reference-v1"

    public init() {}

    public func analyze(_ input: GoalProjectionInput) -> GoalProjectionResult {
        GoalProjectionResult(
            input: input,
            outcome: outcome(for: input),
            formulaVersion: Self.formulaVersion,
            schedulePolicyVersion: Self.schedulePolicyVersion
        )
    }

    private func outcome(for input: GoalProjectionInput) -> GoalProjectionOutcome {
        let goal = input.goal
        guard !goal.isArchived else {
            return .unavailable(reason: .archivedGoal)
        }

        if let plan = input.fundingPlan {
            guard plan.goalID == goal.id else {
                return .unavailable(
                    reason: .fundingPlanGoalMismatch(
                        expected: goal.id,
                        actual: plan.goalID
                    )
                )
            }
            guard plan.monthlyContribution.currency == goal.targetAmount.currency else {
                return .unavailable(
                    reason: .fundingPlanCurrencyMismatch(
                        expected: goal.targetAmount.currency,
                        actual: plan.monthlyContribution.currency
                    )
                )
            }
            guard !GoalProjectionDateMath.isAfter(plan.startsOn, goal.targetDate) else {
                return .unavailable(reason: .fundingPlanStartsAfterTarget)
            }
        }

        guard let allowedDeadline = GoalProjectionDateMath.addingDays(
            goal.acceptableDelayDays,
            to: goal.targetDate
        ) else {
            return .unavailable(reason: .dateNotRepresentable)
        }

        do {
            let gap = try fundingGap(for: goal)
            let suggestionDates: [FinancialDate]
            if let plan = input.fundingPlan {
                guard let dates = GoalProjectionDateMath.monthlySchedule(
                    starting: plan.startsOn,
                    after: input.referenceDate,
                    through: goal.targetDate
                ) else {
                    return .unavailable(reason: .dateNotRepresentable)
                }
                suggestionDates = dates
            } else {
                guard let dates = GoalProjectionDateMath.suggestedSchedule(
                    after: input.referenceDate,
                    through: goal.targetDate
                ) else {
                    return .unavailable(reason: .dateNotRepresentable)
                }
                suggestionDates = dates
            }

            let suggestedContribution = suggestedContribution(
                gap: gap,
                installmentCount: suggestionDates.count
            )
            let currentPlan: GoalPlanProjectionOutcome
            if let plan = input.fundingPlan {
                guard let targetDates = GoalProjectionDateMath.monthlySchedule(
                    starting: plan.startsOn,
                    after: input.referenceDate,
                    through: goal.targetDate
                ),
                let allowedDates = GoalProjectionDateMath.monthlySchedule(
                    starting: plan.startsOn,
                    after: input.referenceDate,
                    through: allowedDeadline
                ) else {
                    return .unavailable(reason: .dateNotRepresentable)
                }
                currentPlan = .available(
                    try planProjection(
                        goal: goal,
                        plan: plan,
                        referenceDate: input.referenceDate,
                        allowedDeadline: allowedDeadline,
                        targetDates: targetDates,
                        allowedDates: allowedDates
                    )
                )
            } else if gap.amount == .zero {
                currentPlan = .available(
                    alreadyFundedProjection(goal: goal, referenceDate: input.referenceDate)
                )
            } else {
                currentPlan = .unavailable(reason: .missingFundingPlan)
            }

            return .available(
                GoalProjectionMetrics(
                    fundingGap: gap,
                    suggestedInstallmentCount: suggestionDates.count,
                    suggestedMonthlyContribution: suggestedContribution,
                    currentPlan: currentPlan
                )
            )
        } catch let error as MoneyError {
            return .unavailable(reason: .calculation(error))
        } catch {
            return .unavailable(reason: .calculation(.invalidAmount))
        }
    }

    private func fundingGap(for goal: FinancialGoal) throws -> Money {
        if goal.preparedAmount.amount >= goal.targetAmount.amount {
            return Money.zero(currency: goal.targetAmount.currency)
        }
        return try goal.targetAmount.subtracting(goal.preparedAmount)
    }

    private func suggestedContribution(
        gap: Money,
        installmentCount: Int
    ) -> SuggestedMonthlyContribution {
        guard gap.amount > .zero else {
            return .available(Money.zero(currency: gap.currency))
        }
        guard installmentCount > 0 else {
            return .unavailable(reason: .noRemainingMonthlyInstallments)
        }

        var numerator = gap.amount
        var denominator = Decimal(installmentCount)
        var quotient = Decimal()
        let error = NSDecimalDivide(&quotient, &numerator, &denominator, .bankers)
        switch error {
        case .noError, .lossOfPrecision:
            var rounded = Decimal()
            NSDecimalRound(
                &rounded,
                &quotient,
                gap.currency.fractionDigits,
                .up
            )
            do {
                return .available(try Money(rounded, currency: gap.currency))
            } catch let moneyError as MoneyError {
                return .unavailable(reason: .calculation(moneyError))
            } catch {
                return .unavailable(reason: .calculation(.invalidAmount))
            }
        case .underflow:
            return .unavailable(reason: .calculation(.underflow))
        case .overflow:
            return .unavailable(reason: .calculation(.overflow))
        case .divideByZero:
            return .unavailable(reason: .calculation(.divideByZero))
        @unknown default:
            return .unavailable(reason: .calculation(.invalidAmount))
        }
    }

    private func planProjection(
        goal: FinancialGoal,
        plan: GoalFundingPlan,
        referenceDate: FinancialDate,
        allowedDeadline: FinancialDate,
        targetDates: [FinancialDate],
        allowedDates: [FinancialDate]
    ) throws -> GoalPlanProjection {
        let atTarget = try projectedAmount(
            prepared: goal.preparedAmount,
            contribution: plan.monthlyContribution,
            count: targetDates.count
        )
        let atAllowedDeadline = try projectedAmount(
            prepared: goal.preparedAmount,
            contribution: plan.monthlyContribution,
            count: allowedDates.count
        )
        let targetShortfall = try shortfall(target: goal.targetAmount, projected: atTarget)
        let allowedShortfall = try shortfall(
            target: goal.targetAmount,
            projected: atAllowedDeadline
        )
        let gap = try fundingGap(for: goal)

        let status: GoalAttainmentStatus
        if gap.amount == .zero {
            status = .alreadyFunded
        } else if GoalProjectionDateMath.isAfter(referenceDate, allowedDeadline) {
            status = .overdue
        } else if targetShortfall.amount == .zero {
            status = .onTrack
        } else if allowedShortfall.amount == .zero {
            status = .withinAcceptableDelay
        } else if plan.monthlyContribution.amount == .zero {
            status = .stalled
        } else {
            status = .offTrack
        }

        let fundingDate: FinancialDate?
        if gap.amount == .zero {
            fundingDate = referenceDate
        } else if plan.monthlyContribution.amount > .zero {
            fundingDate = try firstFundingDate(
                goal: goal,
                plan: plan,
                allowedDates: allowedDates
            )
        } else {
            fundingDate = nil
        }

        return GoalPlanProjection(
            status: status,
            contributionCountByTarget: targetDates.count,
            contributionCountByAllowedDeadline: allowedDates.count,
            projectedAmountAtTarget: atTarget,
            projectedAmountAtAllowedDeadline: atAllowedDeadline,
            shortfallAtTarget: targetShortfall,
            shortfallAtAllowedDeadline: allowedShortfall,
            projectedFundingDate: fundingDate
        )
    }

    private func alreadyFundedProjection(
        goal: FinancialGoal,
        referenceDate: FinancialDate
    ) -> GoalPlanProjection {
        GoalPlanProjection(
            status: .alreadyFunded,
            contributionCountByTarget: 0,
            contributionCountByAllowedDeadline: 0,
            projectedAmountAtTarget: goal.preparedAmount,
            projectedAmountAtAllowedDeadline: goal.preparedAmount,
            shortfallAtTarget: Money.zero(currency: goal.targetAmount.currency),
            shortfallAtAllowedDeadline: Money.zero(currency: goal.targetAmount.currency),
            projectedFundingDate: referenceDate
        )
    }

    private func projectedAmount(
        prepared: Money,
        contribution: Money,
        count: Int
    ) throws -> Money {
        try prepared.adding(contribution.multiplied(by: Decimal(count)))
    }

    private func shortfall(target: Money, projected: Money) throws -> Money {
        if projected.amount >= target.amount {
            return Money.zero(currency: target.currency)
        }
        return try target.subtracting(projected)
    }

    private func firstFundingDate(
        goal: FinancialGoal,
        plan: GoalFundingPlan,
        allowedDates: [FinancialDate]
    ) throws -> FinancialDate? {
        for (index, date) in allowedDates.enumerated() {
            let projected = try projectedAmount(
                prepared: goal.preparedAmount,
                contribution: plan.monthlyContribution,
                count: index + 1
            )
            if projected.amount >= goal.targetAmount.amount {
                return date
            }
        }
        return nil
    }
}

private enum GoalProjectionDateMath {
    static func isAfter(_ lhs: FinancialDate, _ rhs: FinancialDate) -> Bool {
        if lhs.year != rhs.year { return lhs.year > rhs.year }
        if lhs.month != rhs.month { return lhs.month > rhs.month }
        return lhs.day > rhs.day
    }

    static func addingDays(_ days: Int, to date: FinancialDate) -> FinancialDate? {
        let calendar = BusinessDateValidator.utcGregorianCalendar()
        guard let start = BusinessDateValidator.startOfDay(
            year: date.year,
            month: date.month,
            day: date.day,
            calendar: calendar
        ),
        let result = calendar.date(byAdding: .day, value: days, to: start),
        let components = BusinessDateValidator.supportedComponents(
            for: result,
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

    static func suggestedSchedule(
        after referenceDate: FinancialDate,
        through deadline: FinancialDate
    ) -> [FinancialDate]? {
        if !isAfter(deadline, referenceDate) {
            return []
        }
        return monthlySchedule(
            starting: referenceDate,
            after: referenceDate,
            through: deadline,
            firstOffset: 1
        )
    }

    static func monthlySchedule(
        starting start: FinancialDate,
        after referenceDate: FinancialDate,
        through deadline: FinancialDate,
        firstOffset: Int = 0
    ) -> [FinancialDate]? {
        guard firstOffset >= 0 else { return nil }
        let monthDistance = (deadline.year - start.year) * 12
            + deadline.month - start.month
        guard monthDistance >= firstOffset else { return [] }

        var dates: [FinancialDate] = []
        for offset in firstOffset...monthDistance {
            guard let candidate = monthlyAnniversary(starting: start, offset: offset) else {
                return nil
            }
            if isAfter(candidate, deadline) {
                return dates
            }
            if isAfter(candidate, referenceDate) {
                dates.append(candidate)
            }
        }
        return dates
    }

    static func monthlyAnniversary(
        starting start: FinancialDate,
        offset: Int
    ) -> FinancialDate? {
        guard offset >= 0 else { return nil }
        let startMonthIndex = start.year * 12 + start.month - 1
        let targetMonthIndex = startMonthIndex + offset
        let year = targetMonthIndex / 12
        let month = targetMonthIndex % 12 + 1
        guard FinancialDate.supportedYearRange.contains(year) else {
            return nil
        }

        let calendar = BusinessDateValidator.utcGregorianCalendar()
        guard let firstOfMonth = BusinessDateValidator.startOfDay(
            year: year,
            month: month,
            day: 1,
            calendar: calendar
        ),
        let dayRange = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return nil
        }
        return try? FinancialDate(
            year: year,
            month: month,
            day: min(start.day, dayRange.count)
        )
    }
}
