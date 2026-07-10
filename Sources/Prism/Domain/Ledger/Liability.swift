import Foundation

public enum LiabilityKind: String, CaseIterable, Codable, Hashable, Sendable {
    case creditCard
    case consumerLoan
    case mortgage
    case other
}

public enum LiabilityError: Error, Equatable, Sendable {
    case emptyName
    case invalidBalance
    case invalidAnnualInterestRate
    case invalidMonthlyPayment
    case monthlyPaymentCurrencyMismatch
}

public struct Liability: Codable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let kind: LiabilityKind
    public let balance: Money
    public let annualInterestRate: Decimal
    public let monthlyPayment: Money?
    public let dueDate: Date?
    public let isArchived: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        kind: LiabilityKind,
        balance: Money,
        annualInterestRate: Decimal,
        monthlyPayment: Money? = nil,
        dueDate: Date? = nil,
        isArchived: Bool = false
    ) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LiabilityError.emptyName
        }
        guard balance.amount >= .zero else {
            throw LiabilityError.invalidBalance
        }
        guard !annualInterestRate.isNaN,
              annualInterestRate >= .zero,
              annualInterestRate <= Decimal(1) else {
            throw LiabilityError.invalidAnnualInterestRate
        }
        if let monthlyPayment, monthlyPayment.amount < .zero {
            throw LiabilityError.invalidMonthlyPayment
        }
        if let monthlyPayment, monthlyPayment.currency != balance.currency {
            throw LiabilityError.monthlyPaymentCurrencyMismatch
        }

        self.id = id
        self.name = name
        self.kind = kind
        self.balance = balance
        self.annualInterestRate = annualInterestRate
        self.monthlyPayment = monthlyPayment
        self.dueDate = dueDate
        self.isArchived = isArchived
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, balance, annualInterestRate, monthlyPayment, dueDate, isArchived
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            name: container.decode(String.self, forKey: .name),
            kind: container.decode(LiabilityKind.self, forKey: .kind),
            balance: container.decode(Money.self, forKey: .balance),
            annualInterestRate: container.decode(Decimal.self, forKey: .annualInterestRate),
            monthlyPayment: container.decodeIfPresent(Money.self, forKey: .monthlyPayment),
            dueDate: container.decodeIfPresent(Date.self, forKey: .dueDate),
            isArchived: container.decode(Bool.self, forKey: .isArchived)
        )
    }
}
