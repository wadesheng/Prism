import Foundation

public enum CostBasisReconciliationKind:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case total
    case unit
}

public enum PositionReconciliationAdjustmentError:
    Error,
    Equatable,
    Sendable
{
    case invalidQuantity
    case invalidDifference
    case invalidCostBasis
    case invalidTimestamp
    case invalidSource
    case duplicateID(UUID)
    case historyLimitExceeded
}

public struct PositionReconciliationAdjustment:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let assetID: UUID
    public let reconciliationRecordID: UUID
    public let beforeQuantity: Decimal?
    public let afterQuantity: Decimal
    public let difference: Decimal
    public let asOf: FinancialDate
    public let source: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        assetID: UUID,
        reconciliationRecordID: UUID,
        beforeQuantity: Decimal?,
        afterQuantity: Decimal,
        difference: Decimal,
        asOf: FinancialDate,
        source: String?,
        createdAt: Date
    ) throws {
        let normalizedSource = source.map(normalizedLedgerName)
        guard beforeQuantity?.isNaN != true,
              !afterQuantity.isNaN,
              !difference.isNaN,
              beforeQuantity.map({ $0 >= .zero }) ?? true,
              afterQuantity >= .zero else {
            throw PositionReconciliationAdjustmentError
                .invalidQuantity
        }
        guard afterQuantity - (beforeQuantity ?? .zero)
                == difference else {
            throw PositionReconciliationAdjustmentError
                .invalidDifference
        }
        guard normalizedSource?.utf8.count ?? 0 <= 128,
              normalizedSource?.rangeOfCharacter(
                from: .controlCharacters
              ) == nil else {
            throw PositionReconciliationAdjustmentError.invalidSource
        }
        guard createdAt.timeIntervalSinceReferenceDate.isFinite else {
            throw PositionReconciliationAdjustmentError.invalidTimestamp
        }
        self.id = id
        self.assetID = assetID
        self.reconciliationRecordID = reconciliationRecordID
        self.beforeQuantity = beforeQuantity
        self.afterQuantity = afterQuantity
        self.difference = difference
        self.asOf = asOf
        self.source = normalizedSource.flatMap { $0.isEmpty ? nil : $0 }
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, assetID, reconciliationRecordID, beforeQuantity
        case afterQuantity, difference, asOf, source, createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            assetID: container.decode(
                UUID.self,
                forKey: .assetID
            ),
            reconciliationRecordID: container.decode(
                UUID.self,
                forKey: .reconciliationRecordID
            ),
            beforeQuantity: container.decodeIfPresent(
                Decimal.self,
                forKey: .beforeQuantity
            ),
            afterQuantity: container.decode(
                Decimal.self,
                forKey: .afterQuantity
            ),
            difference: container.decode(
                Decimal.self,
                forKey: .difference
            ),
            asOf: container.decode(
                FinancialDate.self,
                forKey: .asOf
            ),
            source: container.decodeIfPresent(
                String.self,
                forKey: .source
            ),
            createdAt: container.decode(
                Date.self,
                forKey: .createdAt
            )
        )
    }
}

public struct CostBasisReconciliationAdjustment:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let assetID: UUID
    public let reconciliationRecordID: UUID
    public let beforeCostBasis: Money?
    public let afterCostBasis: Money
    public let difference: Money
    public let kind: CostBasisReconciliationKind
    public let statedUnitCost: Money?
    public let asOf: FinancialDate
    public let source: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        assetID: UUID,
        reconciliationRecordID: UUID,
        beforeCostBasis: Money?,
        afterCostBasis: Money,
        difference: Money,
        kind: CostBasisReconciliationKind,
        statedUnitCost: Money?,
        asOf: FinancialDate,
        source: String?,
        createdAt: Date
    ) throws {
        let normalizedSource = source.map(normalizedLedgerName)
        guard afterCostBasis.amount >= .zero,
              beforeCostBasis?.amount ?? .zero >= .zero,
              beforeCostBasis?.currency == nil
                || beforeCostBasis?.currency == afterCostBasis.currency,
              difference.currency == afterCostBasis.currency,
              statedUnitCost?.currency == nil
                || statedUnitCost?.currency == afterCostBasis.currency,
              statedUnitCost?.amount ?? .zero >= .zero else {
            throw PositionReconciliationAdjustmentError
                .invalidCostBasis
        }
        let expectedDifference = try afterCostBasis.subtracting(
            beforeCostBasis
                ?? Money.zero(currency: afterCostBasis.currency)
        )
        guard expectedDifference == difference else {
            throw PositionReconciliationAdjustmentError
                .invalidDifference
        }
        guard (kind == .unit) == (statedUnitCost != nil),
              normalizedSource?.utf8.count ?? 0 <= 128,
              normalizedSource?.rangeOfCharacter(
                from: .controlCharacters
              ) == nil else {
            throw PositionReconciliationAdjustmentError.invalidSource
        }
        guard createdAt.timeIntervalSinceReferenceDate.isFinite else {
            throw PositionReconciliationAdjustmentError.invalidTimestamp
        }
        self.id = id
        self.assetID = assetID
        self.reconciliationRecordID = reconciliationRecordID
        self.beforeCostBasis = beforeCostBasis
        self.afterCostBasis = afterCostBasis
        self.difference = difference
        self.kind = kind
        self.statedUnitCost = statedUnitCost
        self.asOf = asOf
        self.source = normalizedSource.flatMap { $0.isEmpty ? nil : $0 }
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, assetID, reconciliationRecordID
        case beforeCostBasis, afterCostBasis, difference, kind
        case statedUnitCost, asOf, source, createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            assetID: container.decode(
                UUID.self,
                forKey: .assetID
            ),
            reconciliationRecordID: container.decode(
                UUID.self,
                forKey: .reconciliationRecordID
            ),
            beforeCostBasis: container.decodeIfPresent(
                Money.self,
                forKey: .beforeCostBasis
            ),
            afterCostBasis: container.decode(
                Money.self,
                forKey: .afterCostBasis
            ),
            difference: container.decode(
                Money.self,
                forKey: .difference
            ),
            kind: container.decode(
                CostBasisReconciliationKind.self,
                forKey: .kind
            ),
            statedUnitCost: container.decodeIfPresent(
                Money.self,
                forKey: .statedUnitCost
            ),
            asOf: container.decode(
                FinancialDate.self,
                forKey: .asOf
            ),
            source: container.decodeIfPresent(
                String.self,
                forKey: .source
            ),
            createdAt: container.decode(
                Date.self,
                forKey: .createdAt
            )
        )
    }
}

public struct PositionReconciliationAdjustmentHistory:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumAdjustmentCount = 20_000
    public static let empty =
        try! PositionReconciliationAdjustmentHistory()

    public let positionAdjustments:
        [PositionReconciliationAdjustment]
    public let costBasisAdjustments:
        [CostBasisReconciliationAdjustment]

    public init(
        positionAdjustments:
            [PositionReconciliationAdjustment] = [],
        costBasisAdjustments:
            [CostBasisReconciliationAdjustment] = []
    ) throws {
        guard positionAdjustments.count
                + costBasisAdjustments.count
                <= Self.maximumAdjustmentCount else {
            throw PositionReconciliationAdjustmentError
                .historyLimitExceeded
        }
        var ids: Set<UUID> = []
        for id in positionAdjustments.map(\.id)
            + costBasisAdjustments.map(\.id) {
            guard ids.insert(id).inserted else {
                throw PositionReconciliationAdjustmentError
                    .duplicateID(id)
            }
        }
        self.positionAdjustments = positionAdjustments.sorted(
            by: Self.positionPrecedes
        )
        self.costBasisAdjustments = costBasisAdjustments.sorted(
            by: Self.costPrecedes
        )
    }

    public func appending(
        positions: [PositionReconciliationAdjustment],
        costs: [CostBasisReconciliationAdjustment]
    ) throws -> Self {
        try Self(
            positionAdjustments: positionAdjustments + positions,
            costBasisAdjustments: costBasisAdjustments + costs
        )
    }

    public func hasAdjustment(for assetID: UUID) -> Bool {
        positionAdjustments.contains { $0.assetID == assetID }
            || costBasisAdjustments.contains { $0.assetID == assetID }
    }

    private enum CodingKeys: String, CodingKey {
        case positionAdjustments, costBasisAdjustments
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            positionAdjustments: prismDecodeBoundedArray(
                PositionReconciliationAdjustment.self,
                from: container,
                forKey: .positionAdjustments,
                maximumCount: Self.maximumAdjustmentCount,
                description:
                    "Position adjustment history exceeds its limit."
            ),
            costBasisAdjustments: prismDecodeBoundedArray(
                CostBasisReconciliationAdjustment.self,
                from: container,
                forKey: .costBasisAdjustments,
                maximumCount: Self.maximumAdjustmentCount,
                description:
                    "Cost adjustment history exceeds its limit."
            )
        )
    }

    private static func positionPrecedes(
        _ lhs: PositionReconciliationAdjustment,
        _ rhs: PositionReconciliationAdjustment
    ) -> Bool {
        if lhs.asOf != rhs.asOf {
            if lhs.asOf.year != rhs.asOf.year {
                return lhs.asOf.year < rhs.asOf.year
            }
            if lhs.asOf.month != rhs.asOf.month {
                return lhs.asOf.month < rhs.asOf.month
            }
            return lhs.asOf.day < rhs.asOf.day
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func costPrecedes(
        _ lhs: CostBasisReconciliationAdjustment,
        _ rhs: CostBasisReconciliationAdjustment
    ) -> Bool {
        if lhs.asOf != rhs.asOf {
            if lhs.asOf.year != rhs.asOf.year {
                return lhs.asOf.year < rhs.asOf.year
            }
            if lhs.asOf.month != rhs.asOf.month {
                return lhs.asOf.month < rhs.asOf.month
            }
            return lhs.asOf.day < rhs.asOf.day
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

public struct PositionReconciliationAdjustmentCandidate:
    Equatable,
    Sendable
{
    public let assetID: UUID
    public let beforeQuantity: Decimal?
    public let afterQuantity: Decimal
    public let difference: Decimal
    public let asOf: FinancialDate
}

public struct CostBasisReconciliationAdjustmentCandidate:
    Equatable,
    Sendable
{
    public let assetID: UUID
    public let beforeCostBasis: Money?
    public let afterCostBasis: Money
    public let difference: Money
    public let kind: CostBasisReconciliationKind
    public let statedUnitCost: Money?
    public let asOf: FinancialDate
}
