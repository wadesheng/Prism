import Foundation

public enum SecuritiesReconciliationColumn:
    String,
    CaseIterable,
    Codable,
    Hashable,
    Sendable
{
    case reconciliationDate
    case name
    case market
    case code
    case externalID
    case currency
    case quantity
    case currentValue
    case unitPrice
    case totalCost
    case unitCost
    case rowType

    public var isRequired: Bool {
        switch self {
        case .reconciliationDate, .currency, .currentValue:
            true
        default:
            false
        }
    }
}

public enum SecuritiesReconciliationMappingError: Error, Equatable, Sendable {
    case missingRequiredColumn(SecuritiesReconciliationColumn)
    case duplicateSourceColumn(Int)
    case invalidSourceColumn(Int)
}

public struct SecuritiesReconciliationMapping:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumSourceColumnCount = 64
    public static let standard = try! SecuritiesReconciliationMapping(
        assignments: [
            .reconciliationDate: 0,
            .name: 1,
            .market: 2,
            .code: 3,
            .externalID: 4,
            .currency: 5,
            .quantity: 6,
            .currentValue: 7,
            .unitPrice: 8,
            .totalCost: 9,
            .unitCost: 10,
            .rowType: 11,
        ]
    )

    public let assignments: [SecuritiesReconciliationColumn: Int]

    public init(
        assignments: [SecuritiesReconciliationColumn: Int]
    ) throws {
        for column in SecuritiesReconciliationColumn.allCases
        where column.isRequired && assignments[column] == nil {
            throw SecuritiesReconciliationMappingError
                .missingRequiredColumn(column)
        }
        var used: Set<Int> = []
        for index in assignments.values {
            guard (0..<Self.maximumSourceColumnCount).contains(index) else {
                throw SecuritiesReconciliationMappingError
                    .invalidSourceColumn(index)
            }
            guard used.insert(index).inserted else {
                throw SecuritiesReconciliationMappingError
                    .duplicateSourceColumn(index)
            }
        }
        self.assignments = assignments
    }

    private enum CodingKeys: String, CodingKey { case assignments }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            assignments: container.decode(
                [SecuritiesReconciliationColumn: Int].self,
                forKey: .assignments
            )
        )
    }
}

public enum SecuritiesMatchRule: String, Codable, Hashable, Sendable {
    case stableIdentifier
    case marketNamespaceAndCode
    case exactAttributes
    case userSelected
}

public enum SecuritiesAmbiguityReason: String, Codable, Hashable, Sendable {
    case duplicateStableIdentifier
    case crossMarketCode
    case currencyConflict
    case multipleExactCandidates
    case similarName
    case insufficientEvidence
}

public enum SecuritiesPositionMatch: Equatable, Hashable, Sendable {
    case matched(assetID: UUID, rule: SecuritiesMatchRule)
    case ambiguous(
        candidateAssetIDs: [UUID],
        reason: SecuritiesAmbiguityReason
    )
    case unmatchedReliableCandidate
}

public enum SecuritiesReconciliationRowType: String, Codable, Sendable {
    case position
    case cash
}

public enum SecuritiesReconciliationCSVError: Error, Equatable, Sendable {
    case invalidFileFingerprint
    case invalidTargetAccount
    case invalidSourceRevision
    case emptyFile
    case parseFailure(CSVParseError)
    case mappedColumnOutOfRange(SecuritiesReconciliationColumn, Int)
    case fieldCount(expected: Int, actual: Int)
    case missingValue(SecuritiesReconciliationColumn)
    case invalidDate(String)
    case invalidCurrency(String)
    case invalidNumber(SecuritiesReconciliationColumn, String)
    case negativeNumber(SecuritiesReconciliationColumn)
    case invalidMarket(String)
    case invalidInstrumentIdentifier(String)
    case invalidRowType(String)
    case invalidPositionEvidence
}

public struct SecuritiesPositionSnapshot:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let asOf: FinancialDate
    public let name: String
    public let marketNamespace: String?
    public let code: String?
    public let instrumentIdentifier: InstrumentIdentifier?
    public let identifierMatchRule: SecuritiesMatchRule?
    public let currency: Currency
    public let quantity: Decimal?
    public let currentValue: Money
    public let unitPrice: Money?
    public let totalCost: Money?
    public let unitCost: Money?

    public init(
        asOf: FinancialDate,
        name: String,
        marketNamespace: String?,
        code: String?,
        instrumentIdentifier: InstrumentIdentifier?,
        identifierMatchRule: SecuritiesMatchRule?,
        currency: Currency,
        quantity: Decimal?,
        currentValue: Money,
        unitPrice: Money?,
        totalCost: Money?,
        unitCost: Money?
    ) {
        self.asOf = asOf
        self.name = normalizedLedgerName(name)
        self.marketNamespace = marketNamespace
        self.code = code
        self.instrumentIdentifier = instrumentIdentifier
        self.identifierMatchRule = identifierMatchRule
        self.currency = currency
        self.quantity = quantity
        self.currentValue = currentValue
        self.unitPrice = unitPrice
        self.totalCost = totalCost
        self.unitCost = unitCost
    }
}

public struct SecuritiesPositionPreviewRow:
    Equatable,
    Identifiable,
    Sendable
{
    public let sourceRow: Int
    public let snapshot: SecuritiesPositionSnapshot
    public let match: SecuritiesPositionMatch
    public var id: Int { sourceRow }
}

public struct SecuritiesCashPreviewRow:
    Equatable,
    Identifiable,
    Sendable
{
    public let sourceRow: Int
    public let input: ManualCashReconciliationInput
    public let normalizedSnapshotFingerprint: String
    public var id: Int { sourceRow }
}

public struct SecuritiesInvalidPreviewRow:
    Equatable,
    Identifiable,
    Sendable
{
    public let sourceRow: Int
    public let retainedMappedFields: [String: String]
    public let errors: [SecuritiesReconciliationCSVError]
    public var id: Int { sourceRow }
}

public enum SecuritiesRowResolution: Equatable, Sendable {
    case existing(assetID: UUID)
    case unresolved
    case create(category: AssetCategory, liquidity: LiquidityLevel)
}

public enum SecuritiesReconciliationProposalError: Error, Equatable, Sendable {
    case previewHasGlobalErrors
    case noPositionRows
    case invalidSourceLabel
    case invalidResolutionRow(Int)
    case invalidExistingAsset(UUID)
    case newCandidateRequiresInstrument(Int)
    case unverifiedStockCreation(Int)
    case newCandidateConflicts(Int)
    case valuationDateConflict(assetID: UUID, asOf: Date)
    case duplicateValuationDate(assetID: UUID, asOf: Date)
}

public enum SecuritiesDecisionOutcome: String, Codable, Hashable, Sendable {
    case matched
    case created
    case unresolved
}

public struct SecuritiesReconciliationDecision:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public let sourceRow: Int
    public let snapshot: SecuritiesPositionSnapshot
    public let outcome: SecuritiesDecisionOutcome
    public let matchRule: SecuritiesMatchRule?
    public let assetID: UUID?
    public let valuationID: UUID?
    public let quantityDifference: Decimal?
    public let totalCostDifference: Money?
}

public struct SecuritiesReconciliationRecord:
    Codable,
    Equatable,
    Hashable,
    Identifiable,
    Sendable
{
    public let id: UUID
    public let accountID: UUID
    public let status: ReconciliationStatus
    public let fileFingerprint: String
    public let sourceLabel: String?
    public let decisions: [SecuritiesReconciliationDecision]
    public let createdAssetSnapshots: [Asset]
    public let createdValuationSnapshots: [Valuation]
    public let invalidRowCount: Int
    public let cashRowCount: Int
    public let unresolvedRowCount: Int
    public let sourceLedgerRevision: Int
    public let resultLedgerRevision: Int
    public let createdAt: Date

    public init(
        id: UUID,
        accountID: UUID,
        status: ReconciliationStatus,
        fileFingerprint: String,
        sourceLabel: String?,
        decisions: [SecuritiesReconciliationDecision],
        createdAssetSnapshots: [Asset] = [],
        createdValuationSnapshots: [Valuation] = [],
        invalidRowCount: Int,
        cashRowCount: Int,
        unresolvedRowCount: Int,
        sourceLedgerRevision: Int,
        resultLedgerRevision: Int,
        createdAt: Date
    ) throws {
        let sourceLabel = sourceLabel.map(normalizedLedgerName)
        let (expectedResultRevision, overflow) =
            sourceLedgerRevision.addingReportingOverflow(1)
        let unresolvedDecisions = decisions.filter {
            $0.outcome == .unresolved
        }.count
        let milliseconds = (
            createdAt.timeIntervalSince1970 * 1_000
        ).rounded(.towardZero)
        guard reconciliationIsSHA256(fileFingerprint),
              sourceLabel?.utf8.count ?? 0 <= 128,
              sourceLabel?.rangeOfCharacter(
                from: .controlCharacters
              ) == nil,
              (1...10_000).contains(decisions.count),
              (0...100_000).contains(invalidRowCount),
              (0...10_000).contains(cashRowCount),
              unresolvedRowCount == unresolvedDecisions,
              status == (
                  unresolvedRowCount == 0
                    && invalidRowCount == 0
                      ? .reconciled
                      : .partial
              ),
              sourceLedgerRevision >= 0,
              !overflow,
              resultLedgerRevision == expectedResultRevision,
              milliseconds.isFinite,
              let canonicalMilliseconds = Int64(
                  exactly: milliseconds
              ) else {
            throw SecuritiesReconciliationHistoryError
                .invalidRecord(id)
        }
        var sourceRows: Set<Int> = []
        for decision in decisions {
            let snapshot = decision.snapshot
            let outcomeIsValid: Bool
            switch decision.outcome {
            case .unresolved:
                outcomeIsValid =
                    decision.assetID == nil
                    && decision.valuationID == nil
                    && decision.matchRule == nil
                    && decision.quantityDifference == nil
                    && decision.totalCostDifference == nil
            case .matched:
                outcomeIsValid =
                    decision.assetID != nil
                    && decision.matchRule != nil
            case .created:
                outcomeIsValid =
                    decision.assetID != nil
                    && decision.valuationID != nil
                    && decision.matchRule == nil
                    && decision.quantityDifference == nil
                    && decision.totalCostDifference == nil
            }
            guard decision.sourceRow >= 2,
                  sourceRows.insert(decision.sourceRow).inserted,
                  !snapshot.name.isEmpty,
                  snapshot.name.utf8.count <= 255,
                  snapshot.currentValue.currency
                    == snapshot.currency,
                  snapshot.unitPrice?.currency == nil
                    || snapshot.unitPrice?.currency
                        == snapshot.currency,
                  snapshot.totalCost?.currency == nil
                    || snapshot.totalCost?.currency
                        == snapshot.currency,
                  snapshot.unitCost?.currency == nil
                    || snapshot.unitCost?.currency
                        == snapshot.currency,
                  snapshot.quantity?.isNaN != true,
                  decision.quantityDifference?.isNaN != true,
                  decision.totalCostDifference?.currency == nil
                    || decision.totalCostDifference?.currency
                        == snapshot.currency,
                  outcomeIsValid else {
                throw SecuritiesReconciliationHistoryError
                    .invalidRecord(id)
            }
        }
        let createdDecisionAssetIDs = Set(decisions.compactMap {
            $0.outcome == .created ? $0.assetID : nil
        })
        let decisionValuationIDs = Set(
            decisions.compactMap(\.valuationID)
        )
        guard Set(createdAssetSnapshots.map(\.id)).count
                == createdAssetSnapshots.count,
              (createdAssetSnapshots.isEmpty
                  || Set(createdAssetSnapshots.map(\.id))
                    == createdDecisionAssetIDs),
              createdAssetSnapshots.allSatisfy({
                  !$0.isArchived && $0.accountID == accountID
              }),
              Set(createdValuationSnapshots.map(\.id)).count
                == createdValuationSnapshots.count,
              (createdValuationSnapshots.isEmpty
                  || Set(createdValuationSnapshots.map(\.id))
                    == decisionValuationIDs),
              createdValuationSnapshots.allSatisfy({
                  decisionValuationIDs.contains($0.id)
              }) else {
            throw SecuritiesReconciliationHistoryError
                .invalidRecord(id)
        }
        self.id = id
        self.accountID = accountID
        self.status = status
        self.fileFingerprint = fileFingerprint
        self.sourceLabel = sourceLabel.flatMap {
            $0.isEmpty ? nil : $0
        }
        self.decisions = decisions
        self.createdAssetSnapshots = createdAssetSnapshots
        self.createdValuationSnapshots =
            createdValuationSnapshots
        self.invalidRowCount = invalidRowCount
        self.cashRowCount = cashRowCount
        self.unresolvedRowCount = unresolvedRowCount
        self.sourceLedgerRevision = sourceLedgerRevision
        self.resultLedgerRevision = resultLedgerRevision
        self.createdAt = Date(
            timeIntervalSince1970:
                Double(canonicalMilliseconds) / 1_000
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, accountID, status, fileFingerprint, sourceLabel
        case decisions, invalidRowCount, cashRowCount
        case unresolvedRowCount, sourceLedgerRevision
        case resultLedgerRevision, createdAt
        case createdAssetSnapshots, createdValuationSnapshots
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            accountID: container.decode(UUID.self, forKey: .accountID),
            status: container.decode(
                ReconciliationStatus.self,
                forKey: .status
            ),
            fileFingerprint: container.decode(
                String.self,
                forKey: .fileFingerprint
            ),
            sourceLabel: container.decodeIfPresent(
                String.self,
                forKey: .sourceLabel
            ),
            decisions: prismDecodeBoundedArray(
                SecuritiesReconciliationDecision.self,
                from: container,
                forKey: .decisions,
                maximumCount: 10_000,
                description:
                    "Securities reconciliation decisions exceed their limit."
            ),
            createdAssetSnapshots: container.contains(
                .createdAssetSnapshots
            ) ? prismDecodeBoundedArray(
                Asset.self,
                from: container,
                forKey: .createdAssetSnapshots,
                maximumCount: 10_000,
                description:
                    "Created asset snapshots exceed their limit."
            ) : [],
            createdValuationSnapshots: container.contains(
                .createdValuationSnapshots
            ) ? prismDecodeBoundedArray(
                Valuation.self,
                from: container,
                forKey: .createdValuationSnapshots,
                maximumCount: 10_000,
                description:
                    "Created valuation snapshots exceed their limit."
            ) : [],
            invalidRowCount: container.decode(
                Int.self,
                forKey: .invalidRowCount
            ),
            cashRowCount: container.decode(
                Int.self,
                forKey: .cashRowCount
            ),
            unresolvedRowCount: container.decode(
                Int.self,
                forKey: .unresolvedRowCount
            ),
            sourceLedgerRevision: container.decode(
                Int.self,
                forKey: .sourceLedgerRevision
            ),
            resultLedgerRevision: container.decode(
                Int.self,
                forKey: .resultLedgerRevision
            ),
            createdAt: container.decode(
                Date.self,
                forKey: .createdAt
            )
        )
    }
}

public enum SecuritiesReconciliationHistoryError:
    Error,
    Equatable,
    Sendable
{
    case tooManyRecords
    case duplicateRecord(UUID)
    case duplicateFileFingerprint(String)
    case tooManyDecisions
    case invalidRecord(UUID)
}

public struct SecuritiesReconciliationHistory:
    Codable,
    Equatable,
    Hashable,
    Sendable
{
    public static let maximumRecordCount = 1_000
    public static let maximumDecisionCount = 100_000
    public static let empty = try! SecuritiesReconciliationHistory()

    public let records: [SecuritiesReconciliationRecord]

    public init(
        records: [SecuritiesReconciliationRecord] = []
    ) throws {
        guard records.count <= Self.maximumRecordCount else {
            throw SecuritiesReconciliationHistoryError.tooManyRecords
        }
        guard records.reduce(0, { $0 + $1.decisions.count })
                <= Self.maximumDecisionCount else {
            throw SecuritiesReconciliationHistoryError.tooManyDecisions
        }
        var ids: Set<UUID> = []
        var fingerprints: Set<String> = []
        for record in records {
            let unresolvedCount = record.decisions.filter({
                $0.outcome == .unresolved
            }).count
            guard ids.insert(record.id).inserted else {
                throw SecuritiesReconciliationHistoryError
                    .duplicateRecord(record.id)
            }
            guard fingerprints.insert(record.fileFingerprint).inserted else {
                throw SecuritiesReconciliationHistoryError
                    .duplicateFileFingerprint(record.fileFingerprint)
            }
            let expectedResult = record.sourceLedgerRevision + 1
            guard record.sourceLedgerRevision >= 0,
                  record.resultLedgerRevision == expectedResult,
                  record.createdAt.timeIntervalSinceReferenceDate.isFinite,
                  reconciliationIsSHA256(record.fileFingerprint),
                  !record.decisions.isEmpty,
                  record.decisions.count <= 10_000,
                  record.unresolvedRowCount == unresolvedCount,
                  record.status == (
                    record.unresolvedRowCount == 0
                        && record.invalidRowCount == 0
                        ? .reconciled
                        : .partial
                  ) else {
                throw SecuritiesReconciliationHistoryError
                    .invalidRecord(record.id)
            }
        }
        self.records = records
    }

    public func appending(
        _ record: SecuritiesReconciliationRecord
    ) throws -> SecuritiesReconciliationHistory {
        try SecuritiesReconciliationHistory(records: records + [record])
    }

    private enum CodingKeys: String, CodingKey { case records }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )
        try self.init(
            records: prismDecodeBoundedArray(
                SecuritiesReconciliationRecord.self,
                from: container,
                forKey: .records,
                maximumCount: Self.maximumRecordCount,
                description:
                    "Securities reconciliation history exceeds its limit."
            )
        )
    }
}

public struct SecuritiesReconciliationProposal: Equatable, Sendable {
    public let recordID: UUID
    public let accountID: UUID
    public let fileFingerprint: String
    public let sourceLabel: String?
    public let sourceLedgerRevision: Int
    public let newAssets: [Asset]
    public let valuations: [Valuation]
    public let decisions: [SecuritiesReconciliationDecision]
    public let positionAdjustments:
        [PositionReconciliationAdjustmentCandidate]
    public let costBasisAdjustments:
        [CostBasisReconciliationAdjustmentCandidate]
    public let invalidRowCount: Int
    public let cashRowCount: Int

    public var unresolvedRowCount: Int {
        decisions.filter { $0.outcome == .unresolved }.count
    }
}

public struct SecuritiesReconciliationPreview: Equatable, Sendable {
    public let account: Account
    public let positionRows: [SecuritiesPositionPreviewRow]
    public let cashRows: [SecuritiesCashPreviewRow]
    public let invalidRows: [SecuritiesInvalidPreviewRow]
    public let globalErrors: [SecuritiesReconciliationCSVError]
    public let fileFingerprint: String?
    public let mapping: SecuritiesReconciliationMapping
    public let sourceLedgerRevision: Int
    let assets: [Asset]
    let valuations: [Valuation]

    public init(
        account: Account,
        positionRows: [SecuritiesPositionPreviewRow] = [],
        cashRows: [SecuritiesCashPreviewRow] = [],
        invalidRows: [SecuritiesInvalidPreviewRow] = [],
        globalErrors: [SecuritiesReconciliationCSVError] = [],
        fileFingerprint: String? = nil,
        mapping: SecuritiesReconciliationMapping,
        sourceLedgerRevision: Int,
        assets: [Asset] = [],
        valuations: [Valuation] = []
    ) {
        self.account = account
        self.positionRows = positionRows
        self.cashRows = cashRows
        self.invalidRows = invalidRows
        self.globalErrors = globalErrors
        self.fileFingerprint = fileFingerprint
        self.mapping = mapping
        self.sourceLedgerRevision = sourceLedgerRevision
        self.assets = assets
        self.valuations = valuations
    }

    public func proposal(
        resolutions: [Int: SecuritiesRowResolution] = [:],
        confirmedQuantityAdjustmentRows: Set<Int> = [],
        confirmedCostBasisAdjustmentRows:
            [Int: CostBasisReconciliationKind] = [:],
        sourceLabel: String? = nil
    ) throws -> SecuritiesReconciliationProposal {
        guard globalErrors.isEmpty, let fileFingerprint else {
            throw SecuritiesReconciliationProposalError
                .previewHasGlobalErrors
        }
        guard !positionRows.isEmpty else {
            throw SecuritiesReconciliationProposalError.noPositionRows
        }
        let normalizedSource = sourceLabel.map(normalizedLedgerName)
        guard normalizedSource?.utf8.count ?? 0 <= 128,
              normalizedSource?.rangeOfCharacter(
                from: .controlCharacters
              ) == nil else {
            throw SecuritiesReconciliationProposalError.invalidSourceLabel
        }
        let rowNumbers = Set(positionRows.map(\.sourceRow))
        if let invalid = resolutions.keys.first(where: {
            !rowNumbers.contains($0)
        }) {
            throw SecuritiesReconciliationProposalError
                .invalidResolutionRow(invalid)
        }
        guard confirmedQuantityAdjustmentRows.isSubset(
            of: rowNumbers
        ),
        Set(confirmedCostBasisAdjustmentRows.keys).isSubset(
            of: rowNumbers
        ) else {
            throw SecuritiesReconciliationProposalError
                .invalidResolutionRow(
                    confirmedQuantityAdjustmentRows
                        .union(confirmedCostBasisAdjustmentRows.keys)
                        .subtracting(rowNumbers).first ?? -1
                )
        }

        let activeAssets = assets.filter {
            !$0.isArchived && $0.accountID == account.id
        }
        var createdAssets: [Asset] = []
        var newValuations: [Valuation] = []
        var decisions: [SecuritiesReconciliationDecision] = []
        var positionAdjustments:
            [PositionReconciliationAdjustmentCandidate] = []
        var costBasisAdjustments:
            [CostBasisReconciliationAdjustmentCandidate] = []
        var usedAssetDates: Set<String> = []
        var reservedInstruments = Set(
            activeAssets.compactMap(\.instrumentIdentifier)
        )

        for row in positionRows {
            let resolution = resolutions[row.sourceRow]
            let selected: (
                asset: Asset?,
                creates: Bool,
                rule: SecuritiesMatchRule?
            )
            switch resolution {
            case .unresolved:
                selected = (nil, false, nil)
            case let .existing(assetID):
                guard let asset = activeAssets.first(where: {
                    $0.id == assetID
                }) else {
                    throw SecuritiesReconciliationProposalError
                        .invalidExistingAsset(assetID)
                }
                selected = (asset, false, .userSelected)
            case let .create(category, liquidity):
                guard category != .stock else {
                    throw SecuritiesReconciliationProposalError
                        .unverifiedStockCreation(
                            row.sourceRow
                        )
                }
                guard let instrument = row.snapshot.instrumentIdentifier else {
                    throw SecuritiesReconciliationProposalError
                        .newCandidateRequiresInstrument(row.sourceRow)
                }
                guard reservedInstruments.insert(instrument).inserted else {
                    throw SecuritiesReconciliationProposalError
                        .newCandidateConflicts(row.sourceRow)
                }
                let asset = try Asset(
                    name: row.snapshot.name,
                    category: category,
                    market: instrument.market,
                    currency: row.snapshot.currency,
                    liquidity: liquidity,
                    instrumentIdentifier: instrument,
                    quantity: row.snapshot.quantity,
                    costBasis: row.snapshot.totalCost,
                    accountID: account.id
                )
                createdAssets.append(asset)
                selected = (asset, true, nil)
            case nil:
                if case let .matched(assetID, rule) = row.match,
                   let asset = activeAssets.first(where: {
                       $0.id == assetID
                   }) {
                    selected = (asset, false, rule)
                } else {
                    selected = (nil, false, nil)
                }
            }

            guard let asset = selected.asset else {
                decisions.append(SecuritiesReconciliationDecision(
                    sourceRow: row.sourceRow,
                    snapshot: row.snapshot,
                    outcome: .unresolved,
                    matchRule: nil,
                    assetID: nil,
                    valuationID: nil,
                    quantityDifference: nil,
                    totalCostDifference: nil
                ))
                continue
            }
            guard asset.currency == row.snapshot.currency else {
                decisions.append(SecuritiesReconciliationDecision(
                    sourceRow: row.sourceRow,
                    snapshot: row.snapshot,
                    outcome: .unresolved,
                    matchRule: nil,
                    assetID: nil,
                    valuationID: nil,
                    quantityDifference: nil,
                    totalCostDifference: nil
                ))
                continue
            }

            let asOf = row.snapshot.asOf.utcStartDate
            let key = "\(asset.id.uuidString)|\(asOf.timeIntervalSince1970)"
            guard usedAssetDates.insert(key).inserted else {
                throw SecuritiesReconciliationProposalError
                    .duplicateValuationDate(assetID: asset.id, asOf: asOf)
            }
            let sameDate = valuations.first {
                $0.assetID == asset.id && $0.asOf == asOf
            }
            let valuation: Valuation?
            if let sameDate {
                guard sameDate.value == row.snapshot.currentValue else {
                    throw SecuritiesReconciliationProposalError
                        .valuationDateConflict(assetID: asset.id, asOf: asOf)
                }
                valuation = nil
            } else {
                valuation = try Valuation(
                    assetID: asset.id,
                    value: row.snapshot.currentValue,
                    asOf: asOf,
                    source: normalizedSource.flatMap {
                        $0.isEmpty ? nil : $0
                    } ?? "证券持仓对账",
                    method: .manual
                )
                newValuations.append(valuation!)
            }
            let quantityDifference = row.snapshot.quantity.map {
                $0 - (asset.quantity ?? 0)
            }
            let costDifference: Money?
            if let totalCost = row.snapshot.totalCost {
                costDifference = try? totalCost.subtracting(
                    asset.costBasis ?? Money.zero(currency: asset.currency)
                )
            } else {
                costDifference = nil
            }
            decisions.append(SecuritiesReconciliationDecision(
                sourceRow: row.sourceRow,
                snapshot: row.snapshot,
                outcome: selected.creates ? .created : .matched,
                matchRule: selected.rule,
                assetID: asset.id,
                valuationID: valuation?.id,
                quantityDifference: selected.creates
                    ? nil
                    : quantityDifference,
                totalCostDifference: selected.creates
                    ? nil
                    : costDifference
            ))
            if !selected.creates,
               confirmedQuantityAdjustmentRows.contains(
                   row.sourceRow
               ),
               let afterQuantity = row.snapshot.quantity,
               let quantityDifference,
               quantityDifference != .zero {
                positionAdjustments.append(
                    PositionReconciliationAdjustmentCandidate(
                        assetID: asset.id,
                        beforeQuantity: asset.quantity,
                        afterQuantity: afterQuantity,
                        difference: quantityDifference,
                        asOf: row.snapshot.asOf
                    )
                )
            }
            if !selected.creates,
               let kind = confirmedCostBasisAdjustmentRows[
                   row.sourceRow
               ] {
                let afterCostBasis: Money?
                switch kind {
                case .total:
                    afterCostBasis = row.snapshot.totalCost
                case .unit:
                    if let unit = row.snapshot.unitCost,
                       let quantity = row.snapshot.quantity {
                        afterCostBasis = try unit.multiplied(
                            by: quantity
                        )
                    } else {
                        afterCostBasis = nil
                    }
                }
                guard let afterCostBasis else {
                    throw SecuritiesReconciliationProposalError
                        .invalidResolutionRow(row.sourceRow)
                }
                let difference = try afterCostBasis.subtracting(
                    asset.costBasis
                        ?? Money.zero(currency: asset.currency)
                )
                if difference.amount != .zero {
                    costBasisAdjustments.append(
                        CostBasisReconciliationAdjustmentCandidate(
                            assetID: asset.id,
                            beforeCostBasis: asset.costBasis,
                            afterCostBasis: afterCostBasis,
                            difference: difference,
                            kind: kind,
                            statedUnitCost:
                                kind == .unit
                                    ? row.snapshot.unitCost
                                    : nil,
                            asOf: row.snapshot.asOf
                        )
                    )
                }
            }
        }

        return SecuritiesReconciliationProposal(
            recordID: UUID(),
            accountID: account.id,
            fileFingerprint: fileFingerprint,
            sourceLabel: normalizedSource.flatMap { $0.isEmpty ? nil : $0 },
            sourceLedgerRevision: sourceLedgerRevision,
            newAssets: createdAssets,
            valuations: newValuations,
            decisions: decisions,
            positionAdjustments: positionAdjustments,
            costBasisAdjustments: costBasisAdjustments,
            invalidRowCount: invalidRows.count,
            cashRowCount: cashRows.count
        )
    }
}
