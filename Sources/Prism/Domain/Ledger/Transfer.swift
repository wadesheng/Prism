import Foundation

public enum TransferError: Error, Equatable, Sendable {
    case sameAccount
    case nonPositiveSentAmount
    case nonPositiveReceivedAmount
    case sameCurrencyAmountsDiffer
}

public struct TransferHistoryFilter: Equatable, Sendable {
    public let date: FinancialDate?
    public let sourceAccountID: UUID?
    public let destinationAccountID: UUID?

    public init(
        date: FinancialDate? = nil,
        sourceAccountID: UUID? = nil,
        destinationAccountID: UUID? = nil
    ) {
        self.date = date
        self.sourceAccountID = sourceAccountID
        self.destinationAccountID = destinationAccountID
    }
}

public struct Transfer: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let date: FinancialDate
    public let sourceAccountID: UUID
    public let destinationAccountID: UUID
    public let sentAmount: Money
    public let receivedAmount: Money
    public let isVoided: Bool

    public init(
        id: UUID = UUID(),
        date: FinancialDate,
        sourceAccountID: UUID,
        destinationAccountID: UUID,
        sentAmount: Money,
        receivedAmount: Money,
        isVoided: Bool = false
    ) throws {
        guard sourceAccountID != destinationAccountID else {
            throw TransferError.sameAccount
        }
        guard sentAmount.amount > .zero else {
            throw TransferError.nonPositiveSentAmount
        }
        guard receivedAmount.amount > .zero else {
            throw TransferError.nonPositiveReceivedAmount
        }
        guard sentAmount.currency != receivedAmount.currency
                || sentAmount.amount == receivedAmount.amount else {
            throw TransferError.sameCurrencyAmountsDiffer
        }
        self.id = id
        self.date = date
        self.sourceAccountID = sourceAccountID
        self.destinationAccountID = destinationAccountID
        self.sentAmount = sentAmount
        self.receivedAmount = receivedAmount
        self.isVoided = isVoided
    }

    func voiding() throws -> Transfer {
        try Transfer(
            id: id,
            date: date,
            sourceAccountID: sourceAccountID,
            destinationAccountID: destinationAccountID,
            sentAmount: sentAmount,
            receivedAmount: receivedAmount,
            isVoided: true
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case date
        case sourceAccountID
        case destinationAccountID
        case sentAmount
        case receivedAmount
        case isVoided
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            date: container.decode(FinancialDate.self, forKey: .date),
            sourceAccountID: container.decode(UUID.self, forKey: .sourceAccountID),
            destinationAccountID: container.decode(
                UUID.self,
                forKey: .destinationAccountID
            ),
            sentAmount: container.decode(Money.self, forKey: .sentAmount),
            receivedAmount: container.decode(Money.self, forKey: .receivedAmount),
            isVoided: container.decode(Bool.self, forKey: .isVoided)
        )
    }
}

public extension LedgerSnapshot {
    var effectiveTransfers: [Transfer] {
        transferHistory().filter { !$0.isVoided }
    }

    func transferHistory(
        matching filter: TransferHistoryFilter = TransferHistoryFilter()
    ) -> [Transfer] {
        transfers.filter { transfer in
            (filter.date == nil || transfer.date == filter.date)
                && (filter.sourceAccountID == nil
                    || transfer.sourceAccountID == filter.sourceAccountID)
                && (filter.destinationAccountID == nil
                    || transfer.destinationAccountID == filter.destinationAccountID)
        }.sorted(by: transferHistoryPrecedes)
    }
}

private func transferHistoryPrecedes(_ lhs: Transfer, _ rhs: Transfer) -> Bool {
    let lhsDate = lhs.date.year * 10_000 + lhs.date.month * 100 + lhs.date.day
    let rhsDate = rhs.date.year * 10_000 + rhs.date.month * 100 + rhs.date.day
    if lhsDate != rhsDate { return lhsDate > rhsDate }
    return lhs.id.uuidString < rhs.id.uuidString
}
