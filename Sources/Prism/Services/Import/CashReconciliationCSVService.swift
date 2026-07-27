import CryptoKit
import Foundation

public struct CashReconciliationCSVService: Sendable {
    public static let maximumCandidateCount = 10_000
    public static let maximumFieldCharacters = 4_096
    public static let maximumSourceTextBytes = 128

    private let parser: CSVParser
    private let limits: CSVLimits

    public init(parser: CSVParser = CSVParser()) {
        self.parser = parser
        limits = CSVLimits(
            maxUTF8Bytes: CSVImportFileReader.defaultMaximumByteCount,
            maxRecords: Self.maximumCandidateCount + 1,
            maxColumns: ReconciliationColumnMapping.maximumSourceColumnCount,
            maxFieldCharacters: Self.maximumFieldCharacters
        )
    }

    public func preview(
        csv: String,
        fileFingerprint: String,
        account: Account,
        mapping: ReconciliationColumnMapping,
        dateFormat: ReconciliationDateFormat,
        numberFormat: ReconciliationNumberFormat,
        sourceLabel: String?,
        existingNormalizedSnapshotFingerprints: Set<String> = [],
        existingFileFingerprints: Set<String> = []
    ) -> CashReconciliationCSVPreview {
        guard Self.isFingerprint(fileFingerprint) else {
            return CashReconciliationCSVPreview(
                globalErrors: [.invalidFileFingerprint],
                mapping: mapping,
                dateFormat: dateFormat,
                numberFormat: numberFormat
            )
        }
        guard !account.isArchived, account.type.supportsManualCashReconciliation else {
            return CashReconciliationCSVPreview(
                globalErrors: [.invalidTargetAccount],
                fileFingerprint: fileFingerprint,
                mapping: mapping,
                dateFormat: dateFormat,
                numberFormat: numberFormat
            )
        }
        let normalizedSourceLabel: String?
        if let sourceLabel {
            let value = normalizedLedgerName(sourceLabel)
            guard value.isEmpty || Self.isSafeSourceText(value) else {
                return CashReconciliationCSVPreview(
                    globalErrors: [.invalidSourceLabel],
                    fileFingerprint: fileFingerprint,
                    mapping: mapping,
                    dateFormat: dateFormat,
                    numberFormat: numberFormat
                )
            }
            normalizedSourceLabel = value.isEmpty ? nil : value
        } else {
            normalizedSourceLabel = nil
        }

        let records: [CSVRecord]
        do {
            records = try parser.parse(csv, limits: limits)
        } catch let error {
            return CashReconciliationCSVPreview(
                globalErrors: [.parseFailure(error)],
                fileFingerprint: fileFingerprint,
                mapping: mapping,
                dateFormat: dateFormat,
                numberFormat: numberFormat,
                sourceLabel: normalizedSourceLabel
            )
        }
        guard let header = records.first else {
            return CashReconciliationCSVPreview(
                globalErrors: [.emptyFile],
                fileFingerprint: fileFingerprint,
                mapping: mapping,
                dateFormat: dateFormat,
                numberFormat: numberFormat,
                sourceLabel: normalizedSourceLabel
            )
        }
        for (column, index) in mapping.assignments where !header.fields.indices.contains(index) {
            return CashReconciliationCSVPreview(
                globalErrors: [.mappedColumnOutOfRange(column, index)],
                fileFingerprint: fileFingerprint,
                mapping: mapping,
                dateFormat: dateFormat,
                numberFormat: numberFormat,
                sourceLabel: normalizedSourceLabel
            )
        }

        var seen = existingNormalizedSnapshotFingerprints
        var validRows: [CashReconciliationCSVValidRow] = []
        var invalidRows: [CashReconciliationCSVInvalidRow] = []
        for record in records.dropFirst() {
            let retainedFields = Self.mappedFields(
                record.fields,
                mapping: mapping
            )
            guard record.fields.count == header.fields.count else {
                invalidRows.append(CashReconciliationCSVInvalidRow(
                    sourceRow: record.physicalStartRow,
                    retainedMappedFields: retainedFields,
                    errors: [
                        .fieldCount(
                            expected: header.fields.count,
                            actual: record.fields.count
                        )
                    ]
                ))
                continue
            }
            let result = Self.mapRow(
                retainedFields,
                accountID: account.id,
                dateFormat: dateFormat,
                numberFormat: numberFormat
            )
            guard result.errors.isEmpty,
                  let input = result.input else {
                invalidRows.append(CashReconciliationCSVInvalidRow(
                    sourceRow: record.physicalStartRow,
                    retainedMappedFields: retainedFields,
                    errors: result.errors
                ))
                continue
            }
            let fingerprint = Self.snapshotFingerprint(
                accountID: account.id,
                input: input
            )
            let disposition: DuplicateDisposition = seen.insert(fingerprint).inserted
                ? .unique
                : .possibleDuplicate
            validRows.append(CashReconciliationCSVValidRow(
                sourceRow: record.physicalStartRow,
                input: input,
                sourceValue: result.sourceValue,
                normalizedSnapshotFingerprint: fingerprint,
                duplicateDisposition: disposition
            ))
        }
        return CashReconciliationCSVPreview(
            validRows: validRows,
            invalidRows: invalidRows,
            fileFingerprint: fileFingerprint,
            isPreviouslyImportedFile: existingFileFingerprints.contains(
                fileFingerprint
            ),
            mapping: mapping,
            dateFormat: dateFormat,
            numberFormat: numberFormat,
            sourceLabel: normalizedSourceLabel
        )
    }

    private static func mappedFields(
        _ fields: [String],
        mapping: ReconciliationColumnMapping
    ) -> [String: String] {
        var result: [String: String] = [:]
        for (column, index) in mapping.assignments where fields.indices.contains(index) {
            result[column.rawValue] = fields[index].trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        }
        return result
    }

    private static func mapRow(
        _ fields: [String: String],
        accountID: UUID,
        dateFormat: ReconciliationDateFormat,
        numberFormat: ReconciliationNumberFormat
    ) -> (
        input: ManualCashReconciliationInput?,
        sourceValue: String?,
        errors: [CashReconciliationCSVError]
    ) {
        var errors: [CashReconciliationCSVError] = []
        for column in ReconciliationColumn.allCases where column.isRequired {
            if fields[column.rawValue, default: ""].isEmpty {
                errors.append(.missingValue(column))
            }
        }
        let rawDate = fields[ReconciliationColumn.reconciliationDate.rawValue, default: ""]
        let rawCurrency = fields[ReconciliationColumn.currency.rawValue, default: ""]
        let rawBalance = fields[ReconciliationColumn.balance.rawValue, default: ""]
        let rawSource = fields[ReconciliationColumn.source.rawValue, default: ""]

        let date = rawDate.isEmpty ? nil : financialDate(rawDate, format: dateFormat)
        if !rawDate.isEmpty, date == nil {
            errors.append(.invalidDate(rawDate))
        }
        let currency = Currency(rawValue: rawCurrency.uppercased())
        if !rawCurrency.isEmpty, currency == nil {
            errors.append(.invalidCurrency(rawCurrency))
        }
        let balance = rawBalance.isEmpty
            ? nil
            : decimal(rawBalance, format: numberFormat)
        if !rawBalance.isEmpty, balance == nil {
            errors.append(.invalidBalance(rawBalance))
        } else if let balance, balance < 0 {
            errors.append(.negativeBalance)
        }
        let sourceValue: String?
        if rawSource.isEmpty {
            sourceValue = nil
        } else if isSafeSourceText(rawSource) {
            sourceValue = rawSource
        } else {
            sourceValue = nil
            errors.append(.invalidSourceValue)
        }
        guard errors.isEmpty,
              let date,
              let currency,
              let balance,
              let money = try? Money(balance, currency: currency),
              let input = try? ManualCashReconciliationInput(
                  accountID: accountID,
                  asOf: date,
                  balance: money
              ) else {
            return (nil, sourceValue, errors)
        }
        return (input, sourceValue, [])
    }

    private static func financialDate(
        _ value: String,
        format: ReconciliationDateFormat
    ) -> FinancialDate? {
        switch format {
        case .yearMonthDayHyphen, .yearMonthDaySlash:
            let separator: Character = format == .yearMonthDayHyphen ? "-" : "/"
            let parts = value.split(separator: separator, omittingEmptySubsequences: false)
            guard parts.count == 3,
                  parts[0].count == 4,
                  parts[1].count == 2,
                  parts[2].count == 2,
                  let year = Int(parts[0]),
                  let month = Int(parts[1]),
                  let day = Int(parts[2]) else {
                return nil
            }
            return try? FinancialDate(year: year, month: month, day: day)
        case .iso8601:
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let date = formatter.date(from: value) ?? {
                formatter.formatOptions = [.withInternetDateTime]
                return formatter.date(from: value)
            }()
            guard let date,
                  let components = BusinessDateValidator.supportedComponents(
                      for: date,
                      calendar: BusinessDateValidator.utcGregorianCalendar()
                  ) else {
                return nil
            }
            return try? FinancialDate(
                year: components.year,
                month: components.month,
                day: components.day
            )
        }
    }

    private static func decimal(
        _ value: String,
        format: ReconciliationNumberFormat
    ) -> Decimal? {
        let normalized: String
        switch format {
        case .decimalPoint:
            guard value.range(
                of: #"^(?:\d+(?:\.\d*)?|\.\d+)$"#,
                options: .regularExpression
            ) != nil else {
                return nil
            }
            normalized = value
        case .decimalComma:
            guard value.range(
                of: #"^(?:\d+(?:,\d*)?|,\d+)$"#,
                options: .regularExpression
            ) != nil else {
                return nil
            }
            normalized = value.replacingOccurrences(of: ",", with: ".")
        }
        guard let result = Decimal(
            string: normalized,
            locale: Locale(identifier: "en_US_POSIX")
        ), !result.isNaN else {
            return nil
        }
        return result
    }

    private static func snapshotFingerprint(
        accountID: UUID,
        input: ManualCashReconciliationInput
    ) -> String {
        let canonical = [
            accountID.uuidString.lowercased(),
            String(format: "%04d-%02d-%02d", input.asOf.year, input.asOf.month, input.asOf.day),
            input.balance.currency.rawValue,
            NSDecimalNumber(decimal: input.balance.amount).stringValue,
        ].joined(separator: "\u{1F}")
        return SHA256.hash(data: Data(canonical.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func isFingerprint(_ value: String) -> Bool {
        value.range(
            of: #"^[0-9a-f]{64}$"#,
            options: .regularExpression
        ) != nil
    }

    private static func isSafeSourceText(_ value: String) -> Bool {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !normalized.isEmpty
            && normalized.utf8.count <= maximumSourceTextBytes
            && normalized.rangeOfCharacter(from: .controlCharacters) == nil
    }
}
