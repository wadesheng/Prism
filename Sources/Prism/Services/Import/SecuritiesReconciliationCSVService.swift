import CryptoKit
import Foundation

public struct SecuritiesReconciliationCSVService: Sendable {
    public static let maximumCandidateCount = 10_000
    public static let maximumFieldCharacters = 4_096

    private let parser: CSVParser
    private let limits: CSVLimits

    public init(parser: CSVParser = CSVParser()) {
        self.parser = parser
        limits = CSVLimits(
            maxUTF8Bytes: CSVImportFileReader.defaultMaximumByteCount,
            maxRecords: Self.maximumCandidateCount + 1,
            maxColumns:
                SecuritiesReconciliationMapping.maximumSourceColumnCount,
            maxFieldCharacters: Self.maximumFieldCharacters
        )
    }

    public func preview(
        csv: String,
        fileFingerprint: String,
        account: Account,
        mapping: SecuritiesReconciliationMapping,
        assets: [Asset],
        valuations: [Valuation],
        sourceLedgerRevision: Int
    ) -> SecuritiesReconciliationPreview {
        func failed(
            _ error: SecuritiesReconciliationCSVError
        ) -> SecuritiesReconciliationPreview {
            SecuritiesReconciliationPreview(
                account: account,
                globalErrors: [error],
                fileFingerprint: reconciliationIsSHA256(fileFingerprint)
                    ? fileFingerprint
                    : nil,
                mapping: mapping,
                sourceLedgerRevision: sourceLedgerRevision,
                assets: assets,
                valuations: valuations
            )
        }

        guard reconciliationIsSHA256(fileFingerprint) else {
            return failed(.invalidFileFingerprint)
        }
        guard !account.isArchived, account.type == .securities else {
            return failed(.invalidTargetAccount)
        }
        guard sourceLedgerRevision >= 0 else {
            return failed(.invalidSourceRevision)
        }

        let records: [CSVRecord]
        do {
            records = try parser.parse(csv, limits: limits)
        } catch let error {
            return failed(.parseFailure(error))
        }
        guard let header = records.first else {
            return failed(.emptyFile)
        }
        for (column, index) in mapping.assignments
        where !header.fields.indices.contains(index) {
            return failed(.mappedColumnOutOfRange(column, index))
        }

        let scopedAssets = assets.filter {
            !$0.isArchived && $0.accountID == account.id
        }
        var positions: [SecuritiesPositionPreviewRow] = []
        var cashRows: [SecuritiesCashPreviewRow] = []
        var invalidRows: [SecuritiesInvalidPreviewRow] = []

        for record in records.dropFirst() {
            let retained = Self.mappedFields(
                record.fields,
                mapping: mapping
            )
            guard record.fields.count == header.fields.count else {
                invalidRows.append(SecuritiesInvalidPreviewRow(
                    sourceRow: record.physicalStartRow,
                    retainedMappedFields: retained,
                    errors: [
                        .fieldCount(
                            expected: header.fields.count,
                            actual: record.fields.count
                        )
                    ]
                ))
                continue
            }
            let mapped = Self.mapRow(
                retained,
                accountID: account.id
            )
            guard mapped.errors.isEmpty else {
                invalidRows.append(SecuritiesInvalidPreviewRow(
                    sourceRow: record.physicalStartRow,
                    retainedMappedFields: retained,
                    errors: mapped.errors
                ))
                continue
            }
            if let cash = mapped.cashInput {
                cashRows.append(SecuritiesCashPreviewRow(
                    sourceRow: record.physicalStartRow,
                    input: cash,
                    normalizedSnapshotFingerprint:
                        Self.cashSnapshotFingerprint(
                            accountID: account.id,
                            input: cash
                        )
                ))
            } else if let snapshot = mapped.position {
                positions.append(SecuritiesPositionPreviewRow(
                    sourceRow: record.physicalStartRow,
                    snapshot: snapshot,
                    match: Self.match(
                        snapshot,
                        assets: scopedAssets
                    )
                ))
            }
        }

        return SecuritiesReconciliationPreview(
            account: account,
            positionRows: positions,
            cashRows: cashRows,
            invalidRows: invalidRows,
            fileFingerprint: fileFingerprint,
            mapping: mapping,
            sourceLedgerRevision: sourceLedgerRevision,
            assets: assets,
            valuations: valuations
        )
    }

    private static func mappedFields(
        _ fields: [String],
        mapping: SecuritiesReconciliationMapping
    ) -> [String: String] {
        var retained: [String: String] = [:]
        for (column, index) in mapping.assignments
        where fields.indices.contains(index) {
            retained[column.rawValue] = fields[index]
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return retained
    }

    private static func mapRow(
        _ fields: [String: String],
        accountID: UUID
    ) -> (
        position: SecuritiesPositionSnapshot?,
        cashInput: ManualCashReconciliationInput?,
        errors: [SecuritiesReconciliationCSVError]
    ) {
        var errors: [SecuritiesReconciliationCSVError] = []
        for column in SecuritiesReconciliationColumn.allCases
        where column.isRequired
            && fields[column.rawValue, default: ""].isEmpty {
            errors.append(.missingValue(column))
        }

        let rawDate = fields[
            SecuritiesReconciliationColumn.reconciliationDate.rawValue,
            default: ""
        ]
        let date = financialDate(rawDate)
        if !rawDate.isEmpty, date == nil {
            errors.append(.invalidDate(rawDate))
        }
        let rawCurrency = fields[
            SecuritiesReconciliationColumn.currency.rawValue,
            default: ""
        ]
        let currency = Currency(rawValue: rawCurrency.uppercased())
        if !rawCurrency.isEmpty, currency == nil {
            errors.append(.invalidCurrency(rawCurrency))
        }
        let rawType = fields[
            SecuritiesReconciliationColumn.rowType.rawValue,
            default: ""
        ]
        let rowType: SecuritiesReconciliationRowType?
        if rawType.isEmpty {
            rowType = .position
        } else {
            rowType = SecuritiesReconciliationRowType(
                rawValue: rawType.lowercased()
            )
            if rowType == nil {
                errors.append(.invalidRowType(rawType))
            }
        }

        var values: [SecuritiesReconciliationColumn: Decimal] = [:]
        for column in [
            SecuritiesReconciliationColumn.quantity,
            .currentValue,
            .unitPrice,
            .totalCost,
            .unitCost,
        ] {
            let raw = fields[column.rawValue, default: ""]
            guard !raw.isEmpty else { continue }
            guard let value = decimal(raw) else {
                errors.append(.invalidNumber(column, raw))
                continue
            }
            guard value >= 0 else {
                errors.append(.negativeNumber(column))
                continue
            }
            values[column] = value
        }

        guard errors.isEmpty,
              let date,
              let currency,
              let rowType,
              let currentValue = values[.currentValue] else {
            return (nil, nil, errors)
        }

        if rowType == .cash {
            do {
                return (
                    nil,
                    try ManualCashReconciliationInput(
                        accountID: accountID,
                        asOf: date,
                        balance: Money(
                            currentValue,
                            currency: currency
                        )
                    ),
                    []
                )
            } catch {
                return (nil, nil, [.invalidNumber(
                    .currentValue,
                    fields[
                        SecuritiesReconciliationColumn.currentValue.rawValue,
                        default: ""
                    ]
                )])
            }
        }

        let name = normalizedLedgerName(
            fields[SecuritiesReconciliationColumn.name.rawValue, default: ""]
        )
        if name.isEmpty {
            errors.append(.missingValue(.name))
        }
        let rawMarket = fields[
            SecuritiesReconciliationColumn.market.rawValue,
            default: ""
        ].uppercased()
        let rawCode = fields[
            SecuritiesReconciliationColumn.code.rawValue,
            default: ""
        ]
        let code = try? InstrumentIdentifier(
            venue: .nasdaq,
            symbol: rawCode
        ).symbol
        if !rawCode.isEmpty, code == nil {
            errors.append(.invalidInstrumentIdentifier(rawCode))
        }
        let rawExternalID = fields[
            SecuritiesReconciliationColumn.externalID.rawValue,
            default: ""
        ]
        let externalInstrument = instrumentIdentifier(
            canonical: rawExternalID
        )
        if !rawExternalID.isEmpty, externalInstrument == nil {
            errors.append(.invalidInstrumentIdentifier(rawExternalID))
        }
        let marketVenue = TradingVenue(rawValue: rawMarket)
        let broadMarket = Market.allCases.first {
            $0.rawValue.uppercased() == rawMarket
        }
        if !rawMarket.isEmpty,
           marketVenue == nil,
           broadMarket == nil {
            errors.append(.invalidMarket(rawMarket))
        }
        let namespaceInstrument: InstrumentIdentifier?
        if let marketVenue, let code {
            namespaceInstrument = try? InstrumentIdentifier(
                venue: marketVenue,
                symbol: code
            )
        } else {
            namespaceInstrument = nil
        }
        if let externalInstrument,
           let namespaceInstrument,
           externalInstrument != namespaceInstrument {
            errors.append(.invalidInstrumentIdentifier(rawExternalID))
        }
        let instrument = externalInstrument ?? namespaceInstrument
        if instrument == nil,
           code == nil,
           broadMarket == nil {
            errors.append(.invalidPositionEvidence)
        }
        guard errors.isEmpty else {
            return (nil, nil, errors)
        }

        do {
            return (
                SecuritiesPositionSnapshot(
                    asOf: date,
                    name: name,
                    marketNamespace: rawMarket.isEmpty
                        ? nil
                        : rawMarket,
                    code: code,
                    instrumentIdentifier: instrument,
                    identifierMatchRule: externalInstrument == nil
                        ? (namespaceInstrument == nil
                            ? nil
                            : .marketNamespaceAndCode)
                        : .stableIdentifier,
                    currency: currency,
                    quantity: values[.quantity],
                    currentValue: try Money(
                        currentValue,
                        currency: currency
                    ),
                    unitPrice: try values[.unitPrice].map {
                        try Money($0, currency: currency)
                    },
                    totalCost: try values[.totalCost].map {
                        try Money($0, currency: currency)
                    },
                    unitCost: try values[.unitCost].map {
                        try Money($0, currency: currency)
                    }
                ),
                nil,
                []
            )
        } catch {
            return (nil, nil, [.invalidNumber(
                .currentValue,
                fields[
                    SecuritiesReconciliationColumn.currentValue.rawValue,
                    default: ""
                ]
            )])
        }
    }

    private static func match(
        _ snapshot: SecuritiesPositionSnapshot,
        assets: [Asset]
    ) -> SecuritiesPositionMatch {
        let ordered: ([Asset]) -> [Asset] = {
            $0.sorted { $0.id.uuidString < $1.id.uuidString }
        }
        if let instrument = snapshot.instrumentIdentifier {
            let candidates = ordered(assets.filter {
                $0.instrumentIdentifier == instrument
            })
            if !candidates.isEmpty {
                let ids = candidates.map(\.id)
                if candidates.contains(where: {
                    $0.currency != snapshot.currency
                }) {
                    return .ambiguous(
                        candidateAssetIDs: ids,
                        reason: .currencyConflict
                    )
                }
                if candidates.count > 1 {
                    return .ambiguous(
                        candidateAssetIDs: ids,
                        reason: .duplicateStableIdentifier
                    )
                }
                return .matched(
                    assetID: candidates[0].id,
                    rule: snapshot.identifierMatchRule
                        ?? .stableIdentifier
                )
            }
            guard instrument.currency == snapshot.currency else {
                let sameCode = ordered(assets.filter {
                    $0.instrumentIdentifier?.symbol == instrument.symbol
                }).map(\.id)
                return .ambiguous(
                    candidateAssetIDs: sameCode,
                    reason: .currencyConflict
                )
            }
        }

        if let code = snapshot.code {
            let sameCode = ordered(assets.filter {
                $0.instrumentIdentifier?.symbol == code
            })
            if !sameCode.isEmpty,
               snapshot.instrumentIdentifier == nil {
                let venues = Set(
                    sameCode.compactMap {
                        $0.instrumentIdentifier?.venue
                    }
                )
                return .ambiguous(
                    candidateAssetIDs: sameCode.map(\.id),
                    reason: venues.count > 1
                        ? .crossMarketCode
                        : .insufficientEvidence
                )
            }
        }

        let broadMarket = snapshot.marketNamespace.flatMap { raw in
            Market.allCases.first {
                $0.rawValue.uppercased() == raw.uppercased()
            }
        }
        let exact = ordered(assets.filter {
            ledgerNameComparisonKey($0.name)
                == ledgerNameComparisonKey(snapshot.name)
                && $0.currency == snapshot.currency
                && (broadMarket == nil || $0.market == broadMarket)
        })
        if exact.count == 1 {
            return .matched(
                assetID: exact[0].id,
                rule: .exactAttributes
            )
        }
        if exact.count > 1 {
            return .ambiguous(
                candidateAssetIDs: exact.map(\.id),
                reason: .multipleExactCandidates
            )
        }

        let foldedName = ledgerNameComparisonKey(snapshot.name)
        let similar = ordered(assets.filter {
            let candidate = ledgerNameComparisonKey($0.name)
            return candidate.contains(foldedName)
                || foldedName.contains(candidate)
        })
        if !similar.isEmpty {
            return .ambiguous(
                candidateAssetIDs: similar.map(\.id),
                reason: .similarName
            )
        }
        return snapshot.instrumentIdentifier == nil
            ? .ambiguous(
                candidateAssetIDs: [],
                reason: .insufficientEvidence
            )
            : .unmatchedReliableCandidate
    }

    private static func decimal(_ raw: String) -> Decimal? {
        guard raw.range(
            of: #"^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$"#,
            options: .regularExpression
        ) != nil,
        let value = Decimal(
            string: raw,
            locale: Locale(identifier: "en_US_POSIX")
        ),
        !value.isNaN else {
            return nil
        }
        return value
    }

    private static func financialDate(
        _ raw: String
    ) -> FinancialDate? {
        let parts = raw.split(
            separator: "-",
            omittingEmptySubsequences: false
        )
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        return try? FinancialDate(
            year: year,
            month: month,
            day: day
        )
    }

    private static func instrumentIdentifier(
        canonical: String
    ) -> InstrumentIdentifier? {
        guard !canonical.isEmpty else { return nil }
        let parts = canonical.split(
            separator: ":",
            omittingEmptySubsequences: false
        )
        guard parts.count == 2,
              let venue = TradingVenue(
                rawValue: String(parts[0]).uppercased()
              ) else {
            return nil
        }
        return try? InstrumentIdentifier(
            venue: venue,
            symbol: String(parts[1])
        )
    }

    private static func cashSnapshotFingerprint(
        accountID: UUID,
        input: ManualCashReconciliationInput
    ) -> String {
        let canonical = [
            accountID.uuidString.lowercased(),
            String(
                format: "%04d-%02d-%02d",
                input.asOf.year,
                input.asOf.month,
                input.asOf.day
            ),
            input.balance.currency.rawValue,
            NSDecimalNumber(
                decimal: input.balance.amount
            ).stringValue,
        ].joined(separator: "\u{1F}")
        return SHA256.hash(data: Data(canonical.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
