import CryptoKit
import Foundation

public struct AssetImportService: Sendable {
    private static let standardHeaders = [
        "name", "category", "market", "currency", "liquidity",
        "currentValue", "valuationDate", "costBasis", "quantity", "externalId",
        "accountName"
    ]
    private static let requiredHeaders = Array(standardHeaders.prefix(7))
    private static let normalizedStandardHeaders = Dictionary(
        uniqueKeysWithValues: standardHeaders.map { ($0.lowercased(), $0) }
    )

    private let parser: CSVParser

    public init(parser: CSVParser = CSVParser()) {
        self.parser = parser
    }

    public func preview(
        csv: String,
        source: ImportSource,
        existingIdentityFingerprints: Set<String> = [],
        existingCandidateFingerprints: Set<String> = [],
        accounts: [Account] = []
    ) -> ImportPreview {
        let normalizedSourceID = source.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isSafeSourceText(normalizedSourceID, maximum: 128) else {
            return ImportPreview(globalErrors: [.invalidSourceID])
        }
        let normalizedDisplayName = source.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isSafeSourceText(normalizedDisplayName, maximum: 255) else {
            return ImportPreview(globalErrors: [.invalidSourceDisplayName])
        }

        let records: [CSVRecord]
        do {
            records = try parser.parse(csv)
        } catch let error {
            return ImportPreview(globalErrors: [.parseFailure(error)])
        }

        guard let headerRecord = records.first else {
            return ImportPreview(globalErrors: [.emptyFile])
        }

        let headerResult = analyzeHeaders(headerRecord.fields)
        guard headerResult.errors.isEmpty else {
            return ImportPreview(globalErrors: headerResult.errors, warnings: headerResult.warnings)
        }

        let assignments = Dictionary(uniqueKeysWithValues: AssetImportColumn.allCases.compactMap {
            column in
            headerResult.indices[Self.normalizeHeader(column.rawValue)].map { (column, $0) }
        })
        guard let mapping = try? AssetImportMapping(assignments: assignments) else {
            return ImportPreview(globalErrors: [.missingRequiredHeaders(Self.requiredHeaders)])
        }
        return buildPreview(
            records: records,
            sourceID: normalizedSourceID,
            sourceDisplayName: normalizedDisplayName,
            mapping: mapping,
            accounts: accounts,
            warnings: headerResult.warnings,
            existingIdentityFingerprints: existingIdentityFingerprints,
            existingCandidateFingerprints: existingCandidateFingerprints
        )
    }

    public func preview(
        csv: String,
        source: ImportSource,
        mapping: AssetImportMapping,
        existingIdentityFingerprints: Set<String> = [],
        existingCandidateFingerprints: Set<String> = [],
        accounts: [Account] = []
    ) -> ImportPreview {
        let normalizedSourceID = source.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isSafeSourceText(normalizedSourceID, maximum: 128) else {
            return ImportPreview(globalErrors: [.invalidSourceID], mapping: mapping)
        }
        let normalizedDisplayName = source.displayName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard Self.isSafeSourceText(normalizedDisplayName, maximum: 255) else {
            return ImportPreview(globalErrors: [.invalidSourceDisplayName], mapping: mapping)
        }

        let records: [CSVRecord]
        do {
            records = try parser.parse(csv)
        } catch let error {
            return ImportPreview(globalErrors: [.parseFailure(error)], mapping: mapping)
        }
        guard let header = records.first else {
            return ImportPreview(globalErrors: [.emptyFile], mapping: mapping)
        }
        for (column, index) in mapping.assignments where !header.fields.indices.contains(index) {
            return ImportPreview(
                globalErrors: [.mappedColumnOutOfRange(column: column, index: index)],
                mapping: mapping
            )
        }
        let usedIndices = Set(mapping.assignments.values)
        let warnings = header.fields.enumerated().compactMap { index, value in
            usedIndices.contains(index)
                ? nil
                : ImportWarning.unknownHeader(
                    value.trimmingCharacters(in: .whitespacesAndNewlines)
                )
        }
        return buildPreview(
            records: records,
            sourceID: normalizedSourceID,
            sourceDisplayName: normalizedDisplayName,
            mapping: mapping,
            accounts: accounts,
            warnings: warnings,
            existingIdentityFingerprints: existingIdentityFingerprints,
            existingCandidateFingerprints: existingCandidateFingerprints
        )
    }

    public func proposal(
        preview: ImportPreview,
        source: ImportSource,
        fileName: String,
        fileFingerprint: String,
        includedPossibleDuplicateRows: Set<Int> = [],
        existingActiveFileFingerprints: Set<String> = [],
        createdAt: Date
    ) throws -> AssetImportProposal {
        guard preview.globalErrors.isEmpty else {
            throw AssetImportProposalError.previewHasGlobalErrors
        }
        let normalizedSourceID = source.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedDisplayName = source.displayName.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard preview.sourceID == normalizedSourceID,
              preview.sourceDisplayName == normalizedDisplayName else {
            throw AssetImportProposalError.sourceMismatch
        }
        guard !existingActiveFileFingerprints.contains(fileFingerprint) else {
            throw AssetImportProposalError.duplicateActiveFileFingerprint(fileFingerprint)
        }
        let selectableRows = Set(preview.validRows.lazy.filter {
            $0.duplicateDisposition == .possibleDuplicate
        }.map(\.sourceRow))
        if let invalidSelection = includedPossibleDuplicateRows.first(where: {
            !selectableRows.contains($0)
        }) {
            throw AssetImportProposalError.unselectedSourceRow(invalidSelection)
        }
        let selectedRows = preview.validRows.filter {
            $0.duplicateDisposition == .unique
                || includedPossibleDuplicateRows.contains($0.sourceRow)
        }
        guard !selectedRows.isEmpty else {
            throw AssetImportProposalError.noAcceptedRows
        }
        guard selectedRows.count <= ImportBatch.maximumAcceptedRowCount else {
            throw AssetImportProposalError.tooManyAcceptedRows(
                maximum: ImportBatch.maximumAcceptedRowCount,
                actual: selectedRows.count
            )
        }
        let records = try selectedRows.map {
            try ImportedAssetRecord(
                sourceRow: $0.sourceRow,
                asset: $0.asset,
                valuation: $0.valuation,
                identityFingerprint: $0.identityFingerprint,
                candidateFingerprint: $0.candidateFingerprint
            )
        }
        return AssetImportProposal(batch: try ImportBatch(
            sourceID: source.id,
            sourceDisplayName: source.displayName,
            fileName: fileName,
            fileFingerprint: fileFingerprint,
            importedAt: createdAt,
            mapping: preview.mapping,
            acceptedRows: records,
            rejectedRowCount: preview.invalidRows.count,
            warningCount: preview.warnings.count
                + preview.candidateDuplicateFingerprints.count
        ))
    }

    private func buildPreview(
        records: [CSVRecord],
        sourceID: String,
        sourceDisplayName: String,
        mapping: AssetImportMapping,
        accounts: [Account],
        warnings: [ImportWarning],
        existingIdentityFingerprints: Set<String>,
        existingCandidateFingerprints: Set<String>
    ) -> ImportPreview {
        guard let headerRecord = records.first else {
            return ImportPreview(globalErrors: [.emptyFile], mapping: mapping)
        }

        var validRows: [ValidImportRow] = []
        var invalidRows: [InvalidImportRow] = []
        var confirmedDuplicateFingerprints: [String] = []
        var candidateDuplicateFingerprints: [String] = []
        var seenIdentityFingerprints = existingIdentityFingerprints
        var seenCandidateFingerprints = existingCandidateFingerprints

        for record in records.dropFirst() {
            guard record.fields.count == headerRecord.fields.count else {
                invalidRows.append(InvalidImportRow(
                    sourceRow: record.physicalStartRow,
                    rawFields: record.fields,
                    errors: [.fieldCount(expected: headerRecord.fields.count, actual: record.fields.count)]
                ))
                continue
            }

            let values = standardValues(from: record.fields, mapping: mapping)
            let mapped = mapRow(
                values: values,
                sourceDisplayName: sourceDisplayName,
                accounts: accounts
            )
            guard mapped.errors.isEmpty, let asset = mapped.asset, let valuation = mapped.valuation else {
                invalidRows.append(InvalidImportRow(
                    sourceRow: record.physicalStartRow,
                    rawFields: record.fields,
                    errors: mapped.errors
                ))
                continue
            }
            let candidateFingerprint = candidateFingerprint(
                sourceID: sourceID,
                asset: asset,
                valuation: valuation
            )
            let externalID = values["externalId", default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
            let identityFingerprint = externalID.isEmpty
                ? nil
                : identityFingerprint(sourceID: sourceID, externalID: externalID)

            if let identityFingerprint, seenIdentityFingerprints.contains(identityFingerprint) {
                confirmedDuplicateFingerprints.append(identityFingerprint)
                invalidRows.append(InvalidImportRow(
                    sourceRow: record.physicalStartRow,
                    rawFields: record.fields,
                    errors: [.duplicateFingerprint(identityFingerprint)]
                ))
                continue
            }

            if let identityFingerprint {
                seenIdentityFingerprints.insert(identityFingerprint)
            }
            let isPossibleDuplicate = identityFingerprint == nil
                && seenCandidateFingerprints.contains(candidateFingerprint)
            if isPossibleDuplicate {
                candidateDuplicateFingerprints.append(candidateFingerprint)
            }
            seenCandidateFingerprints.insert(candidateFingerprint)
            validRows.append(ValidImportRow(
                sourceRow: record.physicalStartRow,
                asset: asset,
                valuation: valuation,
                identityFingerprint: identityFingerprint,
                candidateFingerprint: candidateFingerprint,
                duplicateDisposition: isPossibleDuplicate ? .possibleDuplicate : .unique
            ))
        }

        return ImportPreview(
            validRows: validRows,
            invalidRows: invalidRows,
            warnings: warnings,
            confirmedDuplicateFingerprints: confirmedDuplicateFingerprints,
            candidateDuplicateFingerprints: candidateDuplicateFingerprints,
            mapping: mapping,
            sourceID: sourceID,
            sourceDisplayName: sourceDisplayName
        )
    }

    private func analyzeHeaders(_ headers: [String]) -> HeaderResult {
        var indices: [String: Int] = [:]
        var errors: [ImportValidationError] = []
        var warnings: [ImportWarning] = []

        for (index, originalHeader) in headers.enumerated() {
            let normalized = Self.normalizeHeader(originalHeader)
            if indices[normalized] != nil {
                errors.append(.duplicateHeader(Self.normalizedStandardHeaders[normalized] ?? normalized))
                continue
            }
            indices[normalized] = index
            if Self.normalizedStandardHeaders[normalized] == nil {
                warnings.append(.unknownHeader(originalHeader.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }

        let missing = Self.requiredHeaders.filter { indices[Self.normalizeHeader($0)] == nil }
        if !missing.isEmpty {
            errors.append(.missingRequiredHeaders(missing))
        }
        return HeaderResult(indices: indices, errors: errors, warnings: warnings)
    }

    private func standardValues(
        from fields: [String],
        mapping: AssetImportMapping
    ) -> [String: String] {
        var values: [String: String] = [:]
        for (column, index) in mapping.assignments where fields.indices.contains(index) {
            values[column.rawValue] = fields[index].trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        }
        return values
    }

    private func mapRow(
        values: [String: String],
        sourceDisplayName: String,
        accounts: [Account]
    ) -> MappedRow {
        var errors: [ImportValidationError] = []
        for header in Self.requiredHeaders where values[header, default: ""].isEmpty {
            errors.append(.missingValue(field: header))
        }

        let name = values["name", default: ""]
        let category = enumValue(AssetCategory.self, field: "category", values: values, errors: &errors)
        let market = enumValue(Market.self, field: "market", values: values, errors: &errors)
        let currency = enumValue(Currency.self, field: "currency", values: values, errors: &errors)
        let liquidity = enumValue(LiquidityLevel.self, field: "liquidity", values: values, errors: &errors)
        let currentValue = decimalValue(field: "currentValue", values: values, errors: &errors)
        let costBasis = decimalValue(field: "costBasis", values: values, errors: &errors)
        let quantity = decimalValue(field: "quantity", values: values, errors: &errors)
        let valuationDate = dateValue(values["valuationDate", default: ""], errors: &errors)
        let accountName = values["accountName", default: ""]
        let accountID: UUID?
        if accountName.isEmpty {
            accountID = nil
        } else {
            let matches = accounts.filter {
                !$0.isArchived
                    && ledgerNameComparisonKey($0.name) == ledgerNameComparisonKey(accountName)
            }
            guard !matches.isEmpty else {
                errors.append(.unknownAccountName(accountName))
                return MappedRow(errors: errors)
            }
            guard matches.count == 1 else {
                errors.append(.ambiguousAccountName(accountName))
                return MappedRow(errors: errors)
            }
            accountID = matches[0].id
        }

        guard errors.isEmpty,
              let category, let market, let currency, let liquidity, let currentValue, let valuationDate else {
            return MappedRow(errors: errors)
        }

        do {
            let asset = try Asset(
                name: name,
                category: category,
                market: market,
                currency: currency,
                liquidity: liquidity,
                quantity: quantity,
                costBasis: try costBasis.map { try Money($0, currency: currency) },
                accountID: accountID
            )
            let valuation = try Valuation(
                assetID: asset.id,
                value: try Money(currentValue, currency: currency),
                asOf: valuationDate,
                source: sourceDisplayName,
                method: .manual
            )
            return MappedRow(
                asset: asset,
                valuation: valuation,
                errors: []
            )
        } catch {
            return MappedRow(errors: [.invalidValue(field: "row", value: "domain validation failed")])
        }
    }

    private func enumValue<T: RawRepresentable>(
        _ type: T.Type,
        field: String,
        values: [String: String],
        errors: inout [ImportValidationError]
    ) -> T? where T.RawValue == String {
        let value = values[field, default: ""]
        guard !value.isEmpty else { return nil }
        guard let result = T(rawValue: value) else {
            errors.append(.invalidValue(field: field, value: value))
            return nil
        }
        return result
    }

    private func decimalValue(
        field: String,
        values: [String: String],
        errors: inout [ImportValidationError]
    ) -> Decimal? {
        let value = values[field, default: ""]
        if value.isEmpty { return nil }
        let decimalPattern = #"^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$"#
        guard value.range(of: decimalPattern, options: .regularExpression) != nil,
              let decimal = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")),
              !decimal.isNaN else {
            errors.append(.invalidValue(field: field, value: value))
            return nil
        }
        guard decimal >= 0 else {
            errors.append(.negativeValue(field: field))
            return nil
        }
        return decimal
    }

    private func dateValue(_ value: String, errors: inout [ImportValidationError]) -> Date? {
        guard !value.isEmpty else { return nil }
        let pattern = #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,3})?(?:Z|[+-][0-9]{2}:[0-9]{2})$"#
        guard value.range(of: pattern, options: .regularExpression) != nil,
              Self.hasValidDateComponents(value) else {
            errors.append(.invalidValue(field: "valuationDate", value: value))
            return nil
        }
        let formatter = ISO8601DateFormatter()
        let hasFraction = value.contains(".")
        if hasFraction {
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        } else {
            formatter.formatOptions = [.withInternetDateTime]
        }
        let date = formatter.date(from: value)
        guard let date, date.timeIntervalSinceReferenceDate.isFinite else {
            errors.append(.invalidValue(field: "valuationDate", value: value))
            return nil
        }
        return date
    }

    private func identityFingerprint(sourceID: String, externalID: String) -> String {
        Self.sha256([sourceID, externalID])
    }

    private func candidateFingerprint(sourceID: String, asset: Asset, valuation: Valuation) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let canonicalFields = [
            sourceID,
            asset.name.trimmingCharacters(in: .whitespacesAndNewlines),
            asset.category.rawValue,
            asset.market.rawValue,
            asset.currency.rawValue,
            asset.liquidity.rawValue,
            Self.canonicalDecimal(valuation.value.amount),
            formatter.string(from: valuation.asOf),
            asset.costBasis.map { Self.canonicalDecimal($0.amount) } ?? "",
            asset.quantity.map(Self.canonicalDecimal) ?? ""
        ]
        return Self.sha256(canonicalFields)
    }

    private static func sha256(_ fields: [String]) -> String {
        let digest = SHA256.hash(data: Data(fields.joined(separator: "\u{1F}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func normalizeHeader(_ header: String) -> String {
        header.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func canonicalDecimal(_ decimal: Decimal) -> String {
        NSDecimalNumber(decimal: decimal).stringValue
    }

    private static func isSafeSourceText(_ value: String, maximum: Int) -> Bool {
        !value.isEmpty
            && value.count <= maximum
            && value.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0)
            }
    }

    private static func hasValidDateComponents(_ value: String) -> Bool {
        guard let year = Int(value.prefix(4)),
              let month = Int(value.dropFirst(5).prefix(2)),
              let day = Int(value.dropFirst(8).prefix(2)),
              let hour = Int(value.dropFirst(11).prefix(2)),
              let minute = Int(value.dropFirst(14).prefix(2)),
              let second = Int(value.dropFirst(17).prefix(2)),
              let timeZone = timeZone(from: value) else { return false }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        guard let date = calendar.date(from: components) else { return false }
        let roundTripped = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return roundTripped.year == year
            && roundTripped.month == month
            && roundTripped.day == day
            && roundTripped.hour == hour
            && roundTripped.minute == minute
            && roundTripped.second == second
    }

    private static func timeZone(from value: String) -> TimeZone? {
        if value.hasSuffix("Z") {
            return TimeZone(secondsFromGMT: 0)
        }
        let suffix = String(value.suffix(6))
        guard suffix.count == 6,
              let sign = suffix.first,
              sign == "+" || sign == "-",
              let hours = Int(suffix.dropFirst().prefix(2)),
              let minutes = Int(suffix.suffix(2)),
              hours <= 23,
              minutes <= 59 else { return nil }
        let multiplier = sign == "+" ? 1 : -1
        return TimeZone(secondsFromGMT: multiplier * ((hours * 60 + minutes) * 60))
    }
}

private struct HeaderResult {
    let indices: [String: Int]
    let errors: [ImportValidationError]
    let warnings: [ImportWarning]
}

private struct MappedRow {
    let asset: Asset?
    let valuation: Valuation?
    let errors: [ImportValidationError]

    init(
        asset: Asset? = nil,
        valuation: Valuation? = nil,
        errors: [ImportValidationError]
    ) {
        self.asset = asset
        self.valuation = valuation
        self.errors = errors
    }
}
