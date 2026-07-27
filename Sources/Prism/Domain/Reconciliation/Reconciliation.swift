import Foundation

public enum ReconciliationSourceType: String, Codable, Hashable, Sendable {
    case manualCash
    case csvCash
}

public enum ReconciliationStatus: String, Codable, Hashable, Sendable {
    case draft
    case partial
    case reconciled
    case undone
    case superseded
}

public enum ReconciliationDomainError: Error, Equatable, Sendable {
    case negativeBalance
    case balanceCurrencyMismatch
    case changeCurrencyMismatch
    case changeAccountMismatch
    case changeDateMismatch
    case invalidSourceRevision
    case invalidResultRevision
    case invalidCreatedAt
    case invalidEvidenceDate
    case invalidBalanceDifference
    case recordAccountMismatch
    case invalidRecordStatus
    case invalidImportAudit
    case duplicateRecord(UUID)
    case historyLimitExceeded
}

public struct ManualCashReconciliationInput: Equatable, Sendable {
    public let accountID: UUID
    public let asOf: FinancialDate
    public let balance: Money
    public let newCashAssetName: String?

    public init(
        accountID: UUID,
        asOf: FinancialDate,
        balance: Money,
        newCashAssetName: String? = nil
    ) throws {
        guard balance.amount >= 0 else {
            throw ReconciliationDomainError.negativeBalance
        }
        self.accountID = accountID
        self.asOf = asOf
        self.balance = balance
        self.newCashAssetName = newCashAssetName
    }
}

public struct ReconciliationSnapshot: Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let accountID: UUID
    public let asOf: FinancialDate
    public let balance: Money
    public let sourceType: ReconciliationSourceType

    public init(
        id: UUID = UUID(),
        accountID: UUID,
        asOf: FinancialDate,
        balance: Money,
        sourceType: ReconciliationSourceType
    ) throws {
        guard balance.amount >= 0 else {
            throw ReconciliationDomainError.negativeBalance
        }
        self.id = id
        self.accountID = accountID
        self.asOf = asOf
        self.balance = balance
        self.sourceType = sourceType
    }

    private enum CodingKeys: String, CodingKey {
        case id, accountID, asOf, balance, sourceType
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            accountID: container.decode(UUID.self, forKey: .accountID),
            asOf: container.decode(FinancialDate.self, forKey: .asOf),
            balance: container.decode(Money.self, forKey: .balance),
            sourceType: container.decode(ReconciliationSourceType.self, forKey: .sourceType)
        )
    }
}

public struct ReconciliationCandidateChange: Codable, Equatable, Hashable, Sendable {
    public let asset: Asset
    public let valuation: Valuation
    public let createsAsset: Bool
    public let previousBalance: Money?
    public let previousEvidenceDate: Date?
    public let balanceDifference: Money
    public let reconciliationDate: FinancialDate

    public init(
        asset: Asset,
        valuation: Valuation,
        createsAsset: Bool,
        previousBalance: Money?,
        previousEvidenceDate: Date?,
        balanceDifference: Money,
        reconciliationDate: FinancialDate
    ) throws {
        guard asset.accountID != nil else {
            throw ReconciliationDomainError.changeAccountMismatch
        }
        guard valuation.assetID == asset.id,
              valuation.value.currency == asset.currency,
              previousBalance?.currency == nil || previousBalance?.currency == asset.currency,
              balanceDifference.currency == asset.currency else {
            throw ReconciliationDomainError.changeCurrencyMismatch
        }
        guard valuation.value.amount >= 0,
              (previousBalance?.amount ?? 0) >= 0,
              let expectedDifference = try? valuation.value.subtracting(
                  previousBalance ?? Money.zero(currency: asset.currency)
              ),
              expectedDifference == balanceDifference else {
            throw ReconciliationDomainError.invalidBalanceDifference
        }
        guard valuation.asOf == reconciliationDate.utcStartDate else {
            throw ReconciliationDomainError.changeDateMismatch
        }
        guard previousEvidenceDate?.timeIntervalSinceReferenceDate.isFinite != false else {
            throw ReconciliationDomainError.invalidEvidenceDate
        }
        self.asset = asset
        self.valuation = valuation
        self.createsAsset = createsAsset
        self.previousBalance = previousBalance
        self.previousEvidenceDate = previousEvidenceDate
        self.balanceDifference = balanceDifference
        self.reconciliationDate = reconciliationDate
    }

    private enum CodingKeys: String, CodingKey {
        case asset, valuation, createsAsset, previousBalance, previousEvidenceDate
        case balanceDifference, reconciliationDate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            asset: container.decode(Asset.self, forKey: .asset),
            valuation: container.decode(Valuation.self, forKey: .valuation),
            createsAsset: container.decode(Bool.self, forKey: .createsAsset),
            previousBalance: container.decodeIfPresent(Money.self, forKey: .previousBalance),
            previousEvidenceDate: container.decodeIfPresent(
                Date.self,
                forKey: .previousEvidenceDate
            ),
            balanceDifference: container.decode(Money.self, forKey: .balanceDifference),
            reconciliationDate: container.decode(
                FinancialDate.self,
                forKey: .reconciliationDate
            )
        )
    }
}

public struct ManualCashReconciliationPreview: Equatable, Sendable {
    public let recordID: UUID
    public let sourceLedgerRevision: Int
    public let snapshot: ReconciliationSnapshot
    public let change: ReconciliationCandidateChange
    public let importAudit: ReconciliationImportAudit?

    public init(
        recordID: UUID = UUID(),
        sourceLedgerRevision: Int,
        snapshot: ReconciliationSnapshot,
        change: ReconciliationCandidateChange,
        importAudit: ReconciliationImportAudit? = nil
    ) throws {
        guard sourceLedgerRevision >= 0 else {
            throw ReconciliationDomainError.invalidSourceRevision
        }
        guard snapshot.accountID == change.asset.accountID else {
            throw ReconciliationDomainError.changeAccountMismatch
        }
        guard snapshot.balance == change.valuation.value else {
            throw ReconciliationDomainError.balanceCurrencyMismatch
        }
        guard (snapshot.sourceType == .manualCash && importAudit == nil)
                || (snapshot.sourceType == .csvCash && importAudit != nil) else {
            throw ReconciliationDomainError.invalidImportAudit
        }
        self.recordID = recordID
        self.sourceLedgerRevision = sourceLedgerRevision
        self.snapshot = snapshot
        self.change = change
        self.importAudit = importAudit
    }
}

public struct ReconciliationRecord: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let accountID: UUID
    public let status: ReconciliationStatus
    public let snapshot: ReconciliationSnapshot
    public let confirmedChange: ReconciliationCandidateChange
    public let sourceLedgerRevision: Int
    public let resultLedgerRevision: Int
    public let createdAt: Date
    public let importAudit: ReconciliationImportAudit?

    public init(
        id: UUID,
        accountID: UUID,
        status: ReconciliationStatus,
        snapshot: ReconciliationSnapshot,
        confirmedChange: ReconciliationCandidateChange,
        sourceLedgerRevision: Int,
        resultLedgerRevision: Int,
        createdAt: Date,
        importAudit: ReconciliationImportAudit? = nil
    ) throws {
        guard sourceLedgerRevision >= 0 else {
            throw ReconciliationDomainError.invalidSourceRevision
        }
        let (expectedResultRevision, overflow) =
            sourceLedgerRevision.addingReportingOverflow(1)
        guard !overflow, resultLedgerRevision == expectedResultRevision else {
            throw ReconciliationDomainError.invalidResultRevision
        }
        guard createdAt.timeIntervalSinceReferenceDate.isFinite else {
            throw ReconciliationDomainError.invalidCreatedAt
        }
        guard accountID == snapshot.accountID,
              accountID == confirmedChange.asset.accountID else {
            throw ReconciliationDomainError.recordAccountMismatch
        }
        guard status == .reconciled else {
            throw ReconciliationDomainError.invalidRecordStatus
        }
        guard (snapshot.sourceType == .manualCash && importAudit == nil)
                || (snapshot.sourceType == .csvCash && importAudit != nil) else {
            throw ReconciliationDomainError.invalidImportAudit
        }
        self.id = id
        self.accountID = accountID
        self.status = status
        self.snapshot = snapshot
        self.confirmedChange = confirmedChange
        self.sourceLedgerRevision = sourceLedgerRevision
        self.resultLedgerRevision = resultLedgerRevision
        self.createdAt = createdAt
        self.importAudit = importAudit
    }

    private enum CodingKeys: String, CodingKey {
        case id, accountID, status, snapshot, confirmedChange
        case sourceLedgerRevision, resultLedgerRevision, createdAt
        case importAudit
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            accountID: container.decode(UUID.self, forKey: .accountID),
            status: container.decode(ReconciliationStatus.self, forKey: .status),
            snapshot: container.decode(ReconciliationSnapshot.self, forKey: .snapshot),
            confirmedChange: container.decode(
                ReconciliationCandidateChange.self,
                forKey: .confirmedChange
            ),
            sourceLedgerRevision: container.decode(Int.self, forKey: .sourceLedgerRevision),
            resultLedgerRevision: container.decode(Int.self, forKey: .resultLedgerRevision),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            importAudit: container.decodeIfPresent(
                ReconciliationImportAudit.self,
                forKey: .importAudit
            )
        )
    }
}

public struct ReconciliationHistory: Codable, Equatable, Hashable, Sendable {
    public static let maximumRecordCount = 10_000
    public static let empty = try! ReconciliationHistory()

    public let records: [ReconciliationRecord]

    public init(records: [ReconciliationRecord] = []) throws {
        guard records.count <= Self.maximumRecordCount else {
            throw ReconciliationDomainError.historyLimitExceeded
        }
        var identifiers: Set<UUID> = []
        for record in records {
            guard identifiers.insert(record.id).inserted else {
                throw ReconciliationDomainError.duplicateRecord(record.id)
            }
        }
        self.records = records
    }

    private enum CodingKeys: String, CodingKey {
        case records
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let records = try prismDecodeBoundedArray(
            ReconciliationRecord.self,
            from: container,
            forKey: .records,
            maximumCount: Self.maximumRecordCount,
            description: "Reconciliation history exceeds its limit."
        )
        try self.init(records: records)
    }
}

extension FinancialDate {
    var utcStartDate: Date {
        BusinessDateValidator.startOfDay(
            year: year,
            month: month,
            day: day,
            calendar: BusinessDateValidator.utcGregorianCalendar()
        )!
    }

    func isAfter(_ other: FinancialDate) -> Bool {
        (year, month, day) > (other.year, other.month, other.day)
    }
}

extension AccountType {
    var supportsManualCashReconciliation: Bool {
        switch self {
        case .bank, .cash, .electronicWallet, .securities:
            true
        case .retirement, .other:
            false
        }
    }
}
