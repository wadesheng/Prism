import CryptoKit
import Foundation

public struct AssetImportService: Sendable {
    private static let standardHeaders = [
        "name", "category", "market", "currency", "liquidity",
        "currentValue", "valuationDate", "costBasis", "quantity"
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
        sourceName: String,
        existingFingerprints: Set<String> = []
    ) -> ImportPreview {
        let records: [CSVRecord]
        do {
            records = try parser.parse(csv)
        } catch let error as CSVParseError {
            return ImportPreview(globalErrors: [.parseFailure(error)])
        } catch {
            return ImportPreview(globalErrors: [])
        }

        guard let headerRecord = records.first else {
            return ImportPreview(globalErrors: [.emptyFile])
        }

        let headerResult = analyzeHeaders(headerRecord.fields)
        guard headerResult.errors.isEmpty else {
            return ImportPreview(globalErrors: headerResult.errors, warnings: headerResult.warnings)
        }

        var validRows: [ValidImportRow] = []
        var invalidRows: [InvalidImportRow] = []
        var duplicateFingerprints: [String] = []
        var seenFingerprints = existingFingerprints

        for record in records.dropFirst() {
            guard record.fields.count == headerRecord.fields.count else {
                invalidRows.append(InvalidImportRow(
                    sourceRow: record.physicalStartRow,
                    rawFields: record.fields,
                    errors: [.fieldCount(expected: headerRecord.fields.count, actual: record.fields.count)]
                ))
                continue
            }

            let values = standardValues(from: record.fields, indices: headerResult.indices)
            let mapped = mapRow(values: values, sourceName: sourceName)
            guard mapped.errors.isEmpty, let asset = mapped.asset, let valuation = mapped.valuation,
                  let fingerprint = fingerprint(for: values, mapped: mapped) else {
                invalidRows.append(InvalidImportRow(
                    sourceRow: record.physicalStartRow,
                    rawFields: record.fields,
                    errors: mapped.errors
                ))
                continue
            }

            if seenFingerprints.contains(fingerprint) {
                duplicateFingerprints.append(fingerprint)
                invalidRows.append(InvalidImportRow(
                    sourceRow: record.physicalStartRow,
                    rawFields: record.fields,
                    errors: [.duplicateFingerprint(fingerprint)]
                ))
                continue
            }

            seenFingerprints.insert(fingerprint)
            validRows.append(ValidImportRow(
                sourceRow: record.physicalStartRow,
                asset: asset,
                valuation: valuation,
                fingerprint: fingerprint
            ))
        }

        return ImportPreview(
            validRows: validRows,
            invalidRows: invalidRows,
            warnings: headerResult.warnings,
            duplicateFingerprints: duplicateFingerprints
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

    private func standardValues(from fields: [String], indices: [String: Int]) -> [String: String] {
        var values: [String: String] = [:]
        for header in Self.standardHeaders {
            let normalized = Self.normalizeHeader(header)
            if let index = indices[normalized], fields.indices.contains(index) {
                values[header] = fields[index].trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return values
    }

    private func mapRow(values: [String: String], sourceName: String) -> MappedRow {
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
                costBasis: try costBasis.map { try Money($0, currency: currency) }
            )
            let valuation = try Valuation(
                assetID: asset.id,
                value: try Money(currentValue, currency: currency),
                asOf: valuationDate,
                source: sourceName,
                method: .manual
            )
            return MappedRow(
                asset: asset,
                valuation: valuation,
                category: category,
                market: market,
                currency: currency,
                liquidity: liquidity,
                currentValue: currentValue,
                valuationDate: valuationDate,
                costBasis: costBasis,
                quantity: quantity,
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
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var date = formatter.date(from: value)
        if date == nil {
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            date = formatter.date(from: value)
        }
        guard let date, date.timeIntervalSinceReferenceDate.isFinite else {
            errors.append(.invalidValue(field: "valuationDate", value: value))
            return nil
        }
        return date
    }

    private func fingerprint(for values: [String: String], mapped: MappedRow) -> String? {
        guard let category = mapped.category, let market = mapped.market, let currency = mapped.currency,
              let liquidity = mapped.liquidity, let currentValue = mapped.currentValue,
              let valuationDate = mapped.valuationDate else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let canonicalFields = [
            values["name", default: ""].trimmingCharacters(in: .whitespacesAndNewlines),
            category.rawValue,
            market.rawValue,
            currency.rawValue,
            liquidity.rawValue,
            Self.canonicalDecimal(currentValue),
            formatter.string(from: valuationDate),
            mapped.costBasis.map(Self.canonicalDecimal) ?? "",
            mapped.quantity.map(Self.canonicalDecimal) ?? ""
        ]
        let digest = SHA256.hash(data: Data(canonicalFields.joined(separator: "\u{1F}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func normalizeHeader(_ header: String) -> String {
        header.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func canonicalDecimal(_ decimal: Decimal) -> String {
        NSDecimalNumber(decimal: decimal).stringValue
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
    let category: AssetCategory?
    let market: Market?
    let currency: Currency?
    let liquidity: LiquidityLevel?
    let currentValue: Decimal?
    let valuationDate: Date?
    let costBasis: Decimal?
    let quantity: Decimal?
    let errors: [ImportValidationError]

    init(
        asset: Asset? = nil,
        valuation: Valuation? = nil,
        category: AssetCategory? = nil,
        market: Market? = nil,
        currency: Currency? = nil,
        liquidity: LiquidityLevel? = nil,
        currentValue: Decimal? = nil,
        valuationDate: Date? = nil,
        costBasis: Decimal? = nil,
        quantity: Decimal? = nil,
        errors: [ImportValidationError]
    ) {
        self.asset = asset
        self.valuation = valuation
        self.category = category
        self.market = market
        self.currency = currency
        self.liquidity = liquidity
        self.currentValue = currentValue
        self.valuationDate = valuationDate
        self.costBasis = costBasis
        self.quantity = quantity
        self.errors = errors
    }
}
