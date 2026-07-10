import Foundation

public enum GoalFundingPlanError: Error, Equatable, Sendable {
    case invalidMonthlyContribution
    case riskProfileNotEffective
}

public struct GoalFundingPlan: Codable, Equatable, Hashable, Sendable {
    public let goalID: UUID
    public let monthlyContribution: Money
    public let startsOn: FinancialDate
    public let basedOnRiskProfileVersion: RiskProfileVersion?

    public init(
        goalID: UUID,
        monthlyContribution: Money,
        startsOn: FinancialDate,
        basedOnRiskProfileVersion: RiskProfileVersion? = nil
    ) throws {
        guard monthlyContribution.amount >= .zero else {
            throw GoalFundingPlanError.invalidMonthlyContribution
        }
        if let basedOnRiskProfileVersion {
            let calendar = BusinessDateValidator.utcGregorianCalendar()
            guard let components = BusinessDateValidator.supportedComponents(
                for: basedOnRiskProfileVersion.effectiveAt,
                calendar: calendar
            ),
            (components.year, components.month, components.day)
                <= (startsOn.year, startsOn.month, startsOn.day) else {
                throw GoalFundingPlanError.riskProfileNotEffective
            }
        }
        self.goalID = goalID
        self.monthlyContribution = monthlyContribution
        self.startsOn = startsOn
        self.basedOnRiskProfileVersion = basedOnRiskProfileVersion
    }

    private enum CodingKeys: String, CodingKey {
        case goalID
        case monthlyContribution
        case startsOn
        case basedOnRiskProfileVersion
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            goalID: container.decode(UUID.self, forKey: .goalID),
            monthlyContribution: container.decode(Money.self, forKey: .monthlyContribution),
            startsOn: container.decode(FinancialDate.self, forKey: .startsOn),
            basedOnRiskProfileVersion: container.decodeIfPresent(
                RiskProfileVersion.self,
                forKey: .basedOnRiskProfileVersion
            )
        )
    }
}
