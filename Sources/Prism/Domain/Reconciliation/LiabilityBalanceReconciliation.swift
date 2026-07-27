import CryptoKit
import Foundation

public enum LiabilityBalanceObservationSourceType:
    String,
    Codable,
    Hashable,
    Sendable
{
    case legacyMigration
    case creation
    case editorUpdate
    case manualReconciliation
}

public enum LiabilityBalanceHistoryError: Error, Equatable, Sendable {
    case negativeBalance
    case invalidSourceLabel
    case invalidCreatedAt
    case invalidRevision
    case currencyMismatch
    case invalidBalanceDifference
    case invalidRecordReference
    case duplicateObservation(UUID)
    case duplicateRecord(UUID)
    case observationLimitExceeded
    case recordLimitExceeded
}

public struct LiabilityBalanceObservation:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let liabilityID: UUID
    public let asOf: FinancialDate
    public let balance: Money
    public let sourceType: LiabilityBalanceObservationSourceType
    public let sourceLabel: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        liabilityID: UUID,
        asOf: FinancialDate,
        balance: Money,
        sourceType: LiabilityBalanceObservationSourceType,
        sourceLabel: String?,
        createdAt: Date
    ) throws {
        guard balance.amount >= 0 else {
            throw LiabilityBalanceHistoryError.negativeBalance
        }
        let sourceLabel = sourceLabel.map(normalizedLedgerName)
        if let sourceLabel {
            guard sourceLabel.utf8.count <= 128,
                  sourceLabel.rangeOfCharacter(from: .controlCharacters) == nil
            else {
                throw LiabilityBalanceHistoryError.invalidSourceLabel
            }
        }
        let milliseconds = (createdAt.timeIntervalSince1970 * 1_000)
            .rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(exactly: milliseconds) else {
            throw LiabilityBalanceHistoryError.invalidCreatedAt
        }
        self.id = id
        self.liabilityID = liabilityID
        self.asOf = asOf
        self.balance = balance
        self.sourceType = sourceType
        self.sourceLabel = sourceLabel.flatMap { $0.isEmpty ? nil : $0 }
        self.createdAt = Date(
            timeIntervalSince1970: Double(canonicalMilliseconds) / 1_000
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, liabilityID, asOf, balance, sourceType, sourceLabel, createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            liabilityID: container.decode(UUID.self, forKey: .liabilityID),
            asOf: container.decode(FinancialDate.self, forKey: .asOf),
            balance: container.decode(Money.self, forKey: .balance),
            sourceType: container.decode(
                LiabilityBalanceObservationSourceType.self,
                forKey: .sourceType
            ),
            sourceLabel: container.decodeIfPresent(
                String.self,
                forKey: .sourceLabel
            ),
            createdAt: container.decode(Date.self, forKey: .createdAt)
        )
    }
}

public struct LiabilityReconciliationRecord:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let liabilityID: UUID
    public let observationID: UUID
    public let previousObservationID: UUID?
    public let balanceDifference: Money
    public let sourceLedgerRevision: Int
    public let resultLedgerRevision: Int
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        liabilityID: UUID,
        observationID: UUID,
        previousObservationID: UUID?,
        balanceDifference: Money,
        sourceLedgerRevision: Int,
        resultLedgerRevision: Int,
        createdAt: Date
    ) throws {
        guard sourceLedgerRevision >= 0,
              resultLedgerRevision == sourceLedgerRevision + 1 else {
            throw LiabilityBalanceHistoryError.invalidRevision
        }
        let milliseconds = (createdAt.timeIntervalSince1970 * 1_000)
            .rounded(.towardZero)
        guard milliseconds.isFinite,
              let canonicalMilliseconds = Int64(exactly: milliseconds) else {
            throw LiabilityBalanceHistoryError.invalidCreatedAt
        }
        self.id = id
        self.liabilityID = liabilityID
        self.observationID = observationID
        self.previousObservationID = previousObservationID
        self.balanceDifference = balanceDifference
        self.sourceLedgerRevision = sourceLedgerRevision
        self.resultLedgerRevision = resultLedgerRevision
        self.createdAt = Date(
            timeIntervalSince1970: Double(canonicalMilliseconds) / 1_000
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, liabilityID, observationID, previousObservationID
        case balanceDifference, sourceLedgerRevision, resultLedgerRevision
        case createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            liabilityID: container.decode(UUID.self, forKey: .liabilityID),
            observationID: container.decode(UUID.self, forKey: .observationID),
            previousObservationID: container.decodeIfPresent(
                UUID.self,
                forKey: .previousObservationID
            ),
            balanceDifference: container.decode(
                Money.self,
                forKey: .balanceDifference
            ),
            sourceLedgerRevision: container.decode(
                Int.self,
                forKey: .sourceLedgerRevision
            ),
            resultLedgerRevision: container.decode(
                Int.self,
                forKey: .resultLedgerRevision
            ),
            createdAt: container.decode(Date.self, forKey: .createdAt)
        )
    }
}

public struct LiabilityBalanceHistory: Codable, Equatable, Hashable, Sendable {
    public static let maximumObservationCount = 10_000
    public static let maximumReconciliationRecordCount = 10_000
    public static let empty = try! LiabilityBalanceHistory()

    public let observations: [LiabilityBalanceObservation]
    public let reconciliationRecords: [LiabilityReconciliationRecord]

    public init(
        observations: [LiabilityBalanceObservation] = [],
        reconciliationRecords: [LiabilityReconciliationRecord] = []
    ) throws {
        guard observations.count <= Self.maximumObservationCount else {
            throw LiabilityBalanceHistoryError.observationLimitExceeded
        }
        guard reconciliationRecords.count
                <= Self.maximumReconciliationRecordCount else {
            throw LiabilityBalanceHistoryError.recordLimitExceeded
        }
        let observations = observations.sorted(by: liabilityObservationPrecedes)
        var observationIDs: Set<UUID> = []
        for observation in observations {
            guard observationIDs.insert(observation.id).inserted else {
                throw LiabilityBalanceHistoryError.duplicateObservation(
                    observation.id
                )
            }
        }
        let observationsByID = Dictionary(
            uniqueKeysWithValues: observations.map { ($0.id, $0) }
        )
        var recordIDs: Set<UUID> = []
        for record in reconciliationRecords {
            guard recordIDs.insert(record.id).inserted else {
                throw LiabilityBalanceHistoryError.duplicateRecord(record.id)
            }
            guard let observation = observationsByID[record.observationID],
                  observation.liabilityID == record.liabilityID,
                  observation.sourceType == .manualReconciliation,
                  record.previousObservationID.map({
                      observationsByID[$0]?.liabilityID == record.liabilityID
                  }) ?? true,
                  observation.balance.currency
                    == record.balanceDifference.currency else {
                throw LiabilityBalanceHistoryError.invalidRecordReference
            }
            let previous = record.previousObservationID.flatMap {
                observationsByID[$0]?.balance
            } ?? Money.zero(currency: observation.balance.currency)
            guard let expected = try? observation.balance.subtracting(previous),
                  expected == record.balanceDifference else {
                throw LiabilityBalanceHistoryError.invalidBalanceDifference
            }
        }
        self.observations = observations
        self.reconciliationRecords = reconciliationRecords.sorted {
            if $0.createdAt != $1.createdAt {
                return $0.createdAt < $1.createdAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    public func observations(
        for liabilityID: UUID
    ) -> [LiabilityBalanceObservation] {
        observations.filter { $0.liabilityID == liabilityID }
    }

    public func currentObservation(
        for liabilityID: UUID
    ) -> LiabilityBalanceObservation? {
        observations.last { $0.liabilityID == liabilityID }
    }

    public func effectiveObservation(
        for liabilityID: UUID,
        workflowHistory: ReconciliationWorkflowHistory
    ) -> LiabilityBalanceObservation? {
        let inactiveObservationIDs = Set(
            reconciliationRecords.compactMap { record in
                let status = workflowHistory.status(for: record.id)
                return status == .undone || status == .superseded
                    ? record.observationID
                    : nil
            }
        )
        return observations.last {
            $0.liabilityID == liabilityID
                && !inactiveObservationIDs.contains($0.id)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case observations, reconciliationRecords
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            observations: prismDecodeBoundedArray(
                LiabilityBalanceObservation.self,
                from: container,
                forKey: .observations,
                maximumCount: Self.maximumObservationCount,
                description: "Liability balance observations exceed their limit."
            ),
            reconciliationRecords: prismDecodeBoundedArray(
                LiabilityReconciliationRecord.self,
                from: container,
                forKey: .reconciliationRecords,
                maximumCount: Self.maximumReconciliationRecordCount,
                description: "Liability reconciliation records exceed their limit."
            )
        )
    }
}

public struct LiabilityReconciliationInput: Equatable, Sendable {
    public let liabilityID: UUID
    public let asOf: FinancialDate
    public let balance: Money
    public let sourceLabel: String?

    public init(
        liabilityID: UUID,
        asOf: FinancialDate,
        balance: Money,
        sourceLabel: String?
    ) throws {
        guard balance.amount >= 0 else {
            throw LiabilityBalanceHistoryError.negativeBalance
        }
        let sourceLabel = sourceLabel.map(normalizedLedgerName)
        if let sourceLabel {
            guard sourceLabel.utf8.count <= 128,
                  sourceLabel.rangeOfCharacter(from: .controlCharacters) == nil
            else {
                throw LiabilityBalanceHistoryError.invalidSourceLabel
            }
        }
        self.liabilityID = liabilityID
        self.asOf = asOf
        self.balance = balance
        self.sourceLabel = sourceLabel.flatMap { $0.isEmpty ? nil : $0 }
    }
}

public struct LiabilityReconciliationPreview: Equatable, Sendable {
    public let recordID: UUID
    public let sourceLedgerRevision: Int
    public let liability: Liability
    public let previousObservation: LiabilityBalanceObservation?
    public let observation: LiabilityBalanceObservation
    public let balanceDifference: Money
}

func liabilityObservationPrecedes(
    _ lhs: LiabilityBalanceObservation,
    _ rhs: LiabilityBalanceObservation
) -> Bool {
    if lhs.liabilityID != rhs.liabilityID {
        return lhs.liabilityID.uuidString < rhs.liabilityID.uuidString
    }
    let lhsDate = lhs.asOf.year * 10_000 + lhs.asOf.month * 100 + lhs.asOf.day
    let rhsDate = rhs.asOf.year * 10_000 + rhs.asOf.month * 100 + rhs.asOf.day
    if lhsDate != rhsDate { return lhsDate < rhsDate }
    if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
    let lhsSourceOrder = liabilityObservationSourceOrder(lhs.sourceType)
    let rhsSourceOrder = liabilityObservationSourceOrder(rhs.sourceType)
    if lhsSourceOrder != rhsSourceOrder {
        return lhsSourceOrder < rhsSourceOrder
    }
    return lhs.id.uuidString < rhs.id.uuidString
}

private func liabilityObservationSourceOrder(
    _ source: LiabilityBalanceObservationSourceType
) -> Int {
    switch source {
    case .legacyMigration: 0
    case .creation: 1
    case .editorUpdate: 2
    case .manualReconciliation: 3
    }
}

func liabilityInitialObservation(
    for liability: Liability,
    ledgerUpdatedAt: Date
) throws -> LiabilityBalanceObservation {
    guard let components = BusinessDateValidator.supportedComponents(
        for: ledgerUpdatedAt,
        calendar: BusinessDateValidator.utcGregorianCalendar()
    ) else {
        throw LiabilityBalanceHistoryError.invalidCreatedAt
    }
    let date = try FinancialDate(
        year: components.year,
        month: components.month,
        day: components.day
    )
    return try LiabilityBalanceObservation(
        id: deterministicLiabilityObservationID(
            liabilityID: liability.id,
            asOf: date
        ),
        liabilityID: liability.id,
        asOf: date,
        balance: liability.balance,
        sourceType: .legacyMigration,
        sourceLabel: nil,
        createdAt: ledgerUpdatedAt
    )
}

private func deterministicLiabilityObservationID(
    liabilityID: UUID,
    asOf: FinancialDate
) -> UUID {
    let source = "\(liabilityID.uuidString.lowercased())|"
        + String(format: "%04d-%02d-%02d", asOf.year, asOf.month, asOf.day)
        + "|liability-initial-observation-v1"
    var bytes = Array(SHA256.hash(data: Data(source.utf8)).prefix(16))
    bytes[6] = (bytes[6] & 0x0F) | 0x50
    bytes[8] = (bytes[8] & 0x3F) | 0x80
    return UUID(uuid: (
        bytes[0], bytes[1], bytes[2], bytes[3],
        bytes[4], bytes[5], bytes[6], bytes[7],
        bytes[8], bytes[9], bytes[10], bytes[11],
        bytes[12], bytes[13], bytes[14], bytes[15]
    ))
}
