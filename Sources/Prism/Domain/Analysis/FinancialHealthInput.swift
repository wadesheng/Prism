import Foundation

public enum FinancialHealthInputError: Error, Equatable, Sendable {
    case negativeLiquidAssets
    case negativeTotalAssets
    case negativeTotalLiabilities
    case liquidAssetsCurrencyMismatch(expected: Currency, actual: Currency)
    case totalAssetsCurrencyMismatch(expected: Currency, actual: Currency)
    case totalLiabilitiesCurrencyMismatch(expected: Currency, actual: Currency)
    case invalidReferenceDate
    case liquidAssetsExceedTotalAssets
    case cashFlowAsOfAfterReferenceDate
}

public struct FinancialHealthInput: Codable, Hashable, Sendable {
    public let cashFlow: CashFlowProfile
    public let liquidAssets: Money
    public let totalAssets: Money
    public let totalLiabilities: Money
    public let referenceDate: Date

    public init(
        cashFlow: CashFlowProfile,
        liquidAssets: Money,
        totalAssets: Money,
        totalLiabilities: Money,
        referenceDate: Date
    ) throws {
        guard liquidAssets.amount >= .zero else {
            throw FinancialHealthInputError.negativeLiquidAssets
        }
        guard totalAssets.amount >= .zero else {
            throw FinancialHealthInputError.negativeTotalAssets
        }
        guard totalLiabilities.amount >= .zero else {
            throw FinancialHealthInputError.negativeTotalLiabilities
        }
        guard liquidAssets.currency == cashFlow.currency else {
            throw FinancialHealthInputError.liquidAssetsCurrencyMismatch(
                expected: cashFlow.currency,
                actual: liquidAssets.currency
            )
        }
        guard totalAssets.currency == cashFlow.currency else {
            throw FinancialHealthInputError.totalAssetsCurrencyMismatch(
                expected: cashFlow.currency,
                actual: totalAssets.currency
            )
        }
        guard totalLiabilities.currency == cashFlow.currency else {
            throw FinancialHealthInputError.totalLiabilitiesCurrencyMismatch(
                expected: cashFlow.currency,
                actual: totalLiabilities.currency
            )
        }
        guard BusinessDateValidator.isSupportedUTCInstant(referenceDate) else {
            throw FinancialHealthInputError.invalidReferenceDate
        }
        guard liquidAssets.amount <= totalAssets.amount else {
            throw FinancialHealthInputError.liquidAssetsExceedTotalAssets
        }
        guard cashFlow.asOf <= referenceDate else {
            throw FinancialHealthInputError.cashFlowAsOfAfterReferenceDate
        }

        self.cashFlow = cashFlow
        self.liquidAssets = liquidAssets
        self.totalAssets = totalAssets
        self.totalLiabilities = totalLiabilities
        self.referenceDate = referenceDate
    }

    private enum CodingKeys: String, CodingKey {
        case cashFlow
        case liquidAssets
        case totalAssets
        case totalLiabilities
        case referenceDate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            cashFlow: container.decode(CashFlowProfile.self, forKey: .cashFlow),
            liquidAssets: container.decode(Money.self, forKey: .liquidAssets),
            totalAssets: container.decode(Money.self, forKey: .totalAssets),
            totalLiabilities: container.decode(Money.self, forKey: .totalLiabilities),
            referenceDate: container.decode(Date.self, forKey: .referenceDate)
        )
    }
}
