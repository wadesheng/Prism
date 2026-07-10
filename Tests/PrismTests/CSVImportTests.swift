import Foundation
import Testing
@testable import Prism

@Suite("CSVImportTests")
struct CSVImportTests {
    private let header = "name,category,market,currency,liquidity,currentValue,valuationDate,costBasis,quantity"

    @Test("Parser supports quoted commas, escaped quotes, and multiline fields")
    func parserSupportsRFC4180QuotedFields() throws {
        let csv = "name,notes\r\n\"Fund, A\",\"said \"\"hello\"\"\nand more\"\r\n"

        let records = try CSVParser().parse(csv)

        #expect(records.count == 2, Comment(rawValue: String(describing: records)))
        let dataRecord = try #require(records.count == 2 ? records[1] : nil)
        #expect(dataRecord.fields == ["Fund, A", "said \"hello\"\nand more"])
        #expect(dataRecord.logicalRow == 2)
        #expect(dataRecord.physicalStartRow == 2)
        #expect(dataRecord.physicalEndRow == 3)
    }

    @Test("Parser strips BOM and accepts LF and CRLF")
    func parserStripsBOMAndAcceptsNewlines() throws {
        let records = try CSVParser().parse("\u{FEFF}a,b\r\nc,d\ne,f")

        #expect(records.map(\.fields) == [["a", "b"], ["c", "d"], ["e", "f"]])
        #expect(records.map(\.physicalStartRow) == [1, 2, 3])
    }

    @Test("Parser rejects an unclosed quote with row information")
    func parserRejectsUnclosedQuote() {
        #expect(throws: CSVParseError.unclosedQuote(logicalRow: 2, physicalRow: 3)) {
            try CSVParser().parse("a,b\n\"open\ncontinued")
        }
    }

    @Test("Parser rejects a bare quote in an unquoted field")
    func parserRejectsBareQuote() {
        #expect(throws: CSVParseError.invalidQuote(logicalRow: 2, physicalRow: 2, column: 3)) {
            try CSVParser().parse("a,b\nab\"cd,e")
        }
    }

    @Test("Parser rejects characters after a quoted field closes")
    func parserRejectsCharacterAfterClosingQuote() {
        #expect(throws: CSVParseError.unexpectedCharacterAfterQuote(logicalRow: 1, physicalRow: 1, column: 8)) {
            try CSVParser().parse("\"value\"x,ok")
        }
    }

    @Test("Parser accepts an empty quoted field")
    func parserAcceptsEmptyQuotedField() throws {
        let records = try CSVParser().parse("\"\",value")

        #expect(records.map(\.fields) == [["", "value"]])
    }

    @Test("Valid CSV maps to an asset and valuation")
    func mapsValidRow() throws {
        let csv = header + "\nUS Fund,fund,unitedStates,USD,medium,1234.50,2026-07-09T12:30:00Z,1000.25,12.5"

        let preview = AssetImportService().preview(csv: csv, sourceName: "broker.csv")
        let expectedCostBasis = try Money(try #require(Decimal(string: "1000.25")), currency: .usd)
        let expectedValue = try Money(try #require(Decimal(string: "1234.50")), currency: .usd)
        let row = try #require(preview.validRows.first)
        #expect(preview.validRows.count == 1)
        #expect(preview.invalidRows.isEmpty)
        #expect(row.sourceRow == 2)
        #expect(row.asset.name == "US Fund")
        #expect(row.asset.category == .fund)
        #expect(row.asset.market == .unitedStates)
        #expect(row.asset.currency == .usd)
        #expect(row.asset.liquidity == .medium)
        #expect(row.asset.costBasis == expectedCostBasis)
        #expect(row.asset.quantity == Decimal(string: "12.5"))
        #expect(row.valuation.assetID == row.asset.id)
        #expect(row.valuation.value == expectedValue)
        #expect(row.valuation.source == "broker.csv")
        #expect(row.valuation.method == .manual)
    }

    @Test("Header normalization permits case and surrounding whitespace")
    func normalizesHeaders() {
        let csv = " Name , CATEGORY , Market , Currency , Liquidity , CurrentValue , ValuationDate , CostBasis , Quantity \nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"

        let preview = AssetImportService().preview(csv: csv, sourceName: "test")

        #expect(preview.globalErrors.isEmpty)
        #expect(preview.validRows.count == 1)
    }

    @Test("Missing and duplicate required headers are global errors")
    func reportsHeaderErrors() {
        let missing = AssetImportService().preview(
            csv: "name,category,market,currency,liquidity,currentValue\nCash,cash,notApplicable,CNY,high,1",
            sourceName: "test"
        )
        let duplicate = AssetImportService().preview(
            csv: "name,category,market,currency,liquidity,currentValue,valuationDate, NAME\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,Other",
            sourceName: "test"
        )

        #expect(missing.globalErrors == [.missingRequiredHeaders(["valuationDate"])])
        #expect(duplicate.globalErrors == [.duplicateHeader("name")])
        #expect(missing.validRows.isEmpty)
        #expect(duplicate.validRows.isEmpty)
    }

    @Test("Unknown headers produce warnings without blocking valid rows")
    func warnsAboutUnknownHeaders() {
        let csv = header + ",Account ID\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,,abc"

        let preview = AssetImportService().preview(csv: csv, sourceName: "test")

        #expect(preview.warnings == [.unknownHeader("Account ID")])
        #expect(preview.validRows.count == 1)
    }

    @Test("Invalid decimal, currency, enum, and date are collected per row")
    func collectsRowValidationErrors() throws {
        let csv = header + "\nBad,not-a-category,Mars,EUR,wat,12oops,not-a-date,,"

        let preview = AssetImportService().preview(csv: csv, sourceName: "test")

        let row = try #require(preview.invalidRows.first)
        #expect(row.sourceRow == 2)
        #expect(row.errors.contains(.invalidValue(field: "category", value: "not-a-category")))
        #expect(row.errors.contains(.invalidValue(field: "market", value: "Mars")))
        #expect(row.errors.contains(.invalidValue(field: "currency", value: "EUR")))
        #expect(row.errors.contains(.invalidValue(field: "liquidity", value: "wat")))
        #expect(row.errors.contains(.invalidValue(field: "currentValue", value: "12oops")))
        #expect(row.errors.contains(.invalidValue(field: "valuationDate", value: "not-a-date")))
    }

    @Test("Negative monetary and quantity values are rejected")
    func rejectsNegativeValues() throws {
        let csv = header + "\nBad,cash,notApplicable,CNY,high,-1,2026-07-09T00:00:00Z,-2,-3"

        let preview = AssetImportService().preview(csv: csv, sourceName: "test")
        let errors = try #require(preview.invalidRows.first).errors

        #expect(errors.contains(.negativeValue(field: "currentValue")))
        #expect(errors.contains(.negativeValue(field: "costBasis")))
        #expect(errors.contains(.negativeValue(field: "quantity")))
    }

    @Test("Required blank values are row errors while optional values may be blank")
    func validatesRequiredValues() throws {
        let invalidCSV = header + "\n,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let validCSV = header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"

        let invalid = AssetImportService().preview(csv: invalidCSV, sourceName: "test")
        let valid = AssetImportService().preview(csv: validCSV, sourceName: "test")

        #expect(try #require(invalid.invalidRows.first).errors == [.missingValue(field: "name")])
        #expect(valid.validRows.count == 1)
        #expect(valid.validRows.first?.asset.costBasis == nil)
        #expect(valid.validRows.first?.asset.quantity == nil)
    }

    @Test("Field count mismatch invalidates only that row and processing continues")
    func reportsFieldCountAndContinues() throws {
        let csv = header + "\nToo,Few\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"

        let preview = AssetImportService().preview(csv: csv, sourceName: "test")

        #expect(preview.validRows.count == 1)
        #expect(try #require(preview.invalidRows.first).errors == [.fieldCount(expected: 9, actual: 2)])
    }

    @Test("Duplicate rows in the same file keep only the first valid row")
    func detectsSameFileDuplicates() throws {
        let row = "Cash,cash,notApplicable,CNY,high,1.00,2026-07-09T00:00:00Z,,"
        let preview = AssetImportService().preview(csv: header + "\n" + row + "\n" + row, sourceName: "test")

        let valid = try #require(preview.validRows.first)
        #expect(preview.validRows.count == 1)
        #expect(preview.invalidRows.count == 1)
        #expect(preview.invalidRows.first?.errors == [.duplicateFingerprint(valid.fingerprint)])
        #expect(preview.duplicateFingerprints == [valid.fingerprint])
    }

    @Test("Existing fingerprints invalidate matching rows")
    func detectsExistingDuplicates() throws {
        let csv = header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let initial = AssetImportService().preview(csv: csv, sourceName: "same")
        let fingerprint = try #require(initial.validRows.first).fingerprint

        let preview = AssetImportService().preview(csv: csv, sourceName: "same", existingFingerprints: [fingerprint])

        #expect(preview.validRows.isEmpty)
        #expect(preview.invalidRows.first?.errors == [.duplicateFingerprint(fingerprint)])
        #expect(preview.duplicateFingerprints == [fingerprint])
    }

    @Test("Fingerprint is stable across generated UUIDs and canonical numeric spelling")
    func fingerprintIsStable() throws {
        let first = AssetImportService().preview(
            csv: header + "\n Cash ,cash,notApplicable,CNY,high,1.0,2026-07-09T00:00:00Z,2.00,3.0",
            sourceName: "same"
        )
        let second = AssetImportService().preview(
            csv: header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,2,3",
            sourceName: "same"
        )
        let firstRow = try #require(first.validRows.first)
        let secondRow = try #require(second.validRows.first)

        #expect(firstRow.asset.id != secondRow.asset.id)
        #expect(firstRow.fingerprint == secondRow.fingerprint)
    }

    @Test("Fingerprint distinguishes source names and trims the source")
    func fingerprintIncludesNormalizedSourceName() throws {
        let csv = header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let first = AssetImportService().preview(csv: csv, sourceName: " broker-a ")
        let second = AssetImportService().preview(csv: csv, sourceName: "broker-b")
        let firstRow = try #require(first.validRows.first)
        let secondRow = try #require(second.validRows.first)

        #expect(firstRow.valuation.source == "broker-a")
        #expect(firstRow.fingerprint != secondRow.fingerprint)
    }

    @Test("Optional externalId distinguishes otherwise identical rows")
    func fingerprintIncludesExternalID() throws {
        let externalHeader = header + ",externalId"
        let row = "Cash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let preview = AssetImportService().preview(
            csv: externalHeader + "\n" + row + ",account-1\n" + row + ",account-2",
            sourceName: "broker"
        )

        #expect(preview.warnings.isEmpty)
        #expect(preview.validRows.count == 2)
        let firstRow = try #require(preview.validRows.first)
        let secondRow = try #require(preview.validRows.dropFirst().first)
        #expect(firstRow.fingerprint != secondRow.fingerprint)
        #expect(preview.duplicateFingerprints.isEmpty)
    }

    @Test("Fingerprint uses rounded domain money values")
    func fingerprintUsesFinalDomainMoney() throws {
        let first = AssetImportService().preview(
            csv: header + "\nCash,cash,notApplicable,CNY,high,1.001,2026-07-09T00:00:00Z,,",
            sourceName: "same"
        )
        let second = AssetImportService().preview(
            csv: header + "\nCash,cash,notApplicable,CNY,high,1.002,2026-07-09T00:00:00Z,,",
            sourceName: "same"
        )
        let firstRow = try #require(first.validRows.first)
        let secondRow = try #require(second.validRows.first)

        #expect(firstRow.valuation.value.amount == 1)
        #expect(secondRow.valuation.value.amount == 1)
        #expect(firstRow.fingerprint == secondRow.fingerprint)
    }

    @Test("Blank source names are global errors")
    func rejectsBlankSourceName() {
        let csv = header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"

        let preview = AssetImportService().preview(csv: csv, sourceName: " \n ")

        #expect(preview.globalErrors == [.invalidSourceName])
        #expect(preview.validRows.isEmpty)
        #expect(preview.invalidRows.isEmpty)
    }

    @Test("Strict ISO8601 accepts timezone and one through nine fractional digits")
    func acceptsStrictISO8601Dates() {
        let dates = [
            "2026-07-09T12:30:00Z",
            "2026-07-09T12:30:00.1Z",
            "2026-07-09T12:30:00.123456789+08:00"
        ]

        for date in dates {
            let csv = header + "\nCash,cash,notApplicable,CNY,high,1,\(date),,"
            #expect(AssetImportService().preview(csv: csv, sourceName: "test").validRows.count == 1)
        }
    }

    @Test("Strict ISO8601 rejects junk, missing timezone, invalid dates, and excessive fractions")
    func rejectsInvalidISO8601Dates() throws {
        let dates = [
            "2026-07-09T12:30:00Zjunk",
            "2026-07-09T12:30:00",
            "2026-02-30T12:30:00Z",
            "2026-07-09T12:30:00.1234567890Z"
        ]

        for date in dates {
            let csv = header + "\nCash,cash,notApplicable,CNY,high,1,\(date),,"
            let preview = AssetImportService().preview(csv: csv, sourceName: "test")
            let errors = try #require(preview.invalidRows.first).errors
            #expect(errors.contains(.invalidValue(field: "valuationDate", value: date)))
        }
    }

    @Test("CSV byte limit accepts the boundary and rejects one byte more")
    func enforcesByteLimit() throws {
        let limits = CSVLimits(maxUTF8Bytes: 3, maxRecords: 10, maxColumns: 10, maxFieldCharacters: 10)
        let parser = CSVParser(limits: limits)

        #expect(try parser.parse("abc").first?.fields == ["abc"])
        #expect(throws: CSVParseError.fileTooLarge(limit: 3, actual: 4)) {
            try parser.parse("abcd")
        }
    }

    @Test("CSV record limit is enforced while parsing")
    func enforcesRecordLimit() throws {
        let parser = CSVParser(limits: CSVLimits(maxUTF8Bytes: 100, maxRecords: 1, maxColumns: 10, maxFieldCharacters: 10))

        #expect(try parser.parse("a").count == 1)
        #expect(throws: CSVParseError.tooManyRecords(limit: 1, logicalRow: 2, physicalRow: 2)) {
            try parser.parse("a\nb")
        }
    }

    @Test("CSV column limit accepts the boundary and rejects another column")
    func enforcesColumnLimit() throws {
        let parser = CSVParser(limits: CSVLimits(maxUTF8Bytes: 100, maxRecords: 10, maxColumns: 2, maxFieldCharacters: 10))

        #expect(try parser.parse("a,b").first?.fields == ["a", "b"])
        #expect(throws: CSVParseError.tooManyColumns(limit: 2, logicalRow: 1, physicalRow: 1, column: 4)) {
            try parser.parse("a,b,c")
        }
    }

    @Test("CSV field length limit accepts the boundary and rejects another character")
    func enforcesFieldLengthLimit() throws {
        let parser = CSVParser(limits: CSVLimits(maxUTF8Bytes: 100, maxRecords: 10, maxColumns: 10, maxFieldCharacters: 3))

        #expect(try parser.parse("abc").first?.fields == ["abc"])
        #expect(throws: CSVParseError.fieldTooLong(limit: 3, logicalRow: 1, physicalRow: 1, column: 4)) {
            try parser.parse("abcd")
        }
    }

    @Test("Empty files and header-only files return no rows")
    func handlesEmptyAndHeaderOnlyFiles() {
        let empty = AssetImportService().preview(csv: "", sourceName: "test")
        let headerOnly = AssetImportService().preview(csv: header, sourceName: "test")

        #expect(empty.globalErrors == [.emptyFile])
        #expect(headerOnly.globalErrors.isEmpty)
        #expect(headerOnly.validRows.isEmpty)
        #expect(headerOnly.invalidRows.isEmpty)
    }

    @Test("CSV parse failures are global errors")
    func reportsParseFailureGlobally() {
        let preview = AssetImportService().preview(csv: header + "\n\"open", sourceName: "test")

        #expect(preview.globalErrors == [.parseFailure(.unclosedQuote(logicalRow: 2, physicalRow: 2))])
        #expect(preview.validRows.isEmpty)
    }
}
