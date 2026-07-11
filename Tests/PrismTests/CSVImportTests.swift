import Foundation
import Testing
@testable import Prism

@Suite("CSVImportTests")
struct CSVImportTests {
    private let header = "name,category,market,currency,liquidity,currentValue,valuationDate,costBasis,quantity"

    private func source(_ id: String = "test", displayName: String? = nil) -> ImportSource {
        ImportSource(id: id, displayName: displayName ?? id)
    }

    @Test("Explicit mapping supports renamed columns and rejects reused source columns")
    func explicitColumnMapping() throws {
        let csv = "Asset,Kind,Region,ISO,Liquid,Value,As Of\nCash,cash,notApplicable,CNY,high,18,2026-07-09T00:00:00Z"
        let mapping = try AssetImportMapping(assignments: [
            .name: 0,
            .category: 1,
            .market: 2,
            .currency: 3,
            .liquidity: 4,
            .currentValue: 5,
            .valuationDate: 6
        ])

        let preview = AssetImportService().preview(
            csv: csv,
            source: source(),
            mapping: mapping
        )

        #expect(preview.globalErrors.isEmpty)
        #expect(preview.validRows.first?.asset.name == "Cash")
        #expect(preview.mapping == mapping)
        let proposal = try AssetImportService().proposal(
            preview: preview,
            source: source(),
            fileName: "renamed.csv",
            fileFingerprint: String(repeating: "f", count: 64),
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let decoded = try JSONDecoder().decode(
            ImportBatch.self,
            from: JSONEncoder().encode(proposal.batch)
        )
        #expect(decoded.mapping == mapping)
        #expect(throws: AssetImportMappingError.duplicateSourceColumn(0)) {
            try AssetImportMapping(assignments: [
                .name: 0,
                .category: 0,
                .market: 2,
                .currency: 3,
                .liquidity: 4,
                .currentValue: 5,
                .valuationDate: 6
            ])
        }
        #expect(throws: AssetImportMappingError.missingRequiredColumn(.valuationDate)) {
            try AssetImportMapping(assignments: [
                .name: 0,
                .category: 1,
                .market: 2,
                .currency: 3,
                .liquidity: 4,
                .currentValue: 5
            ])
        }
    }

    @Test("Proposal includes unique rows and only explicitly selected possible duplicates")
    func proposalSelectionAndMetadata() throws {
        let row = "Cash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let preview = AssetImportService().preview(
            csv: header + "\n" + row + "\n" + row,
            source: source("manual", displayName: "Manual snapshot")
        )
        let proposal = try AssetImportService().proposal(
            preview: preview,
            source: source("manual", displayName: "Manual snapshot"),
            fileName: "positions.csv",
            fileFingerprint: String(repeating: "a", count: 64),
            includedPossibleDuplicateRows: [3],
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        #expect(proposal.batch.acceptedRows.map(\.sourceRow) == [2, 3])
        #expect(proposal.batch.rejectedRowCount == 0)
        #expect(proposal.batch.warningCount == 1)
        #expect(proposal.batch.sourceID == "manual")
        #expect(proposal.batch.fileName == "positions.csv")

        #expect(throws: AssetImportProposalError.unselectedSourceRow(99)) {
            try AssetImportService().proposal(
                preview: preview,
                source: source("manual", displayName: "Manual snapshot"),
                fileName: "positions.csv",
                fileFingerprint: String(repeating: "b", count: 64),
                includedPossibleDuplicateRows: [99],
                createdAt: Date(timeIntervalSince1970: 1_800_000_000)
            )
        }
    }

    @Test("Proposal rejects an already active file fingerprint")
    func proposalBlocksRepeatedFile() {
        let csv = header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let preview = AssetImportService().preview(csv: csv, source: source())
        let fingerprint = String(repeating: "c", count: 64)

        #expect(throws: AssetImportProposalError.duplicateActiveFileFingerprint(fingerprint)) {
            try AssetImportService().proposal(
                preview: preview,
                source: source(),
                fileName: "positions.csv",
                fileFingerprint: fingerprint,
                existingActiveFileFingerprints: [fingerprint],
                createdAt: Date(timeIntervalSince1970: 1_800_000_000)
            )
        }
    }

    @Test("Proposal cannot substitute a different source after preview")
    func proposalSourceMustMatchPreview() {
        let csv = header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let preview = AssetImportService().preview(csv: csv, source: source("original"))

        #expect(throws: AssetImportProposalError.sourceMismatch) {
            try AssetImportService().proposal(
                preview: preview,
                source: source("substituted"),
                fileName: "positions.csv",
                fileFingerprint: String(repeating: "e", count: 64),
                createdAt: Date(timeIntervalSince1970: 1_800_000_000)
            )
        }
    }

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

        let preview = AssetImportService().preview(csv: csv, source: source("broker-id", displayName: "broker.csv"))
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

        let preview = AssetImportService().preview(csv: csv, source: source())

        #expect(preview.globalErrors.isEmpty)
        #expect(preview.validRows.count == 1)
    }

    @Test("Missing and duplicate required headers are global errors")
    func reportsHeaderErrors() {
        let missing = AssetImportService().preview(
            csv: "name,category,market,currency,liquidity,currentValue\nCash,cash,notApplicable,CNY,high,1",
            source: source()
        )
        let duplicate = AssetImportService().preview(
            csv: "name,category,market,currency,liquidity,currentValue,valuationDate, NAME\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,Other",
            source: source()
        )

        #expect(missing.globalErrors == [.missingRequiredHeaders(["valuationDate"])])
        #expect(duplicate.globalErrors == [.duplicateHeader("name")])
        #expect(missing.validRows.isEmpty)
        #expect(duplicate.validRows.isEmpty)
    }

    @Test("Unknown headers produce warnings without blocking valid rows")
    func warnsAboutUnknownHeaders() {
        let csv = header + ",Account ID\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,,abc"

        let preview = AssetImportService().preview(csv: csv, source: source())

        #expect(preview.warnings == [.unknownHeader("Account ID")])
        #expect(preview.validRows.count == 1)
    }

    @Test("Invalid decimal, currency, enum, and date are collected per row")
    func collectsRowValidationErrors() throws {
        let csv = header + "\nBad,not-a-category,Mars,EUR,wat,12oops,not-a-date,,"

        let preview = AssetImportService().preview(csv: csv, source: source())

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

        let preview = AssetImportService().preview(csv: csv, source: source())
        let errors = try #require(preview.invalidRows.first).errors

        #expect(errors.contains(.negativeValue(field: "currentValue")))
        #expect(errors.contains(.negativeValue(field: "costBasis")))
        #expect(errors.contains(.negativeValue(field: "quantity")))
    }

    @Test("Required blank values are row errors while optional values may be blank")
    func validatesRequiredValues() throws {
        let invalidCSV = header + "\n,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let validCSV = header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"

        let invalid = AssetImportService().preview(csv: invalidCSV, source: source())
        let valid = AssetImportService().preview(csv: validCSV, source: source())

        #expect(try #require(invalid.invalidRows.first).errors == [.missingValue(field: "name")])
        #expect(valid.validRows.count == 1)
        #expect(valid.validRows.first?.asset.costBasis == nil)
        #expect(valid.validRows.first?.asset.quantity == nil)
    }

    @Test("Field count mismatch invalidates only that row and processing continues")
    func reportsFieldCountAndContinues() throws {
        let csv = header + "\nToo,Few\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"

        let preview = AssetImportService().preview(csv: csv, source: source())

        #expect(preview.validRows.count == 1)
        #expect(try #require(preview.invalidRows.first).errors == [.fieldCount(expected: 9, actual: 2)])
    }

    @Test("Rows without externalId remain reviewable as possible duplicates")
    func preservesCandidateDuplicates() throws {
        let row = "Cash,cash,notApplicable,CNY,high,1.00,2026-07-09T00:00:00Z,,"
        let preview = AssetImportService().preview(csv: header + "\n" + row + "\n" + row, source: source())

        let first = try #require(preview.validRows.first)
        let second = try #require(preview.validRows.dropFirst().first)
        #expect(preview.validRows.count == 2)
        #expect(preview.invalidRows.isEmpty)
        #expect(first.duplicateDisposition == .unique)
        #expect(second.duplicateDisposition == .possibleDuplicate)
        #expect(first.identityFingerprint == nil)
        #expect(first.candidateFingerprint == second.candidateFingerprint)
        #expect(preview.candidateDuplicateFingerprints == [second.candidateFingerprint])
        #expect(preview.confirmedDuplicateFingerprints.isEmpty)
    }

    @Test("An existing candidate fingerprint does not invalidate the row")
    func preservesExistingCandidateDuplicates() throws {
        let csv = header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let initial = AssetImportService().preview(csv: csv, source: source("stable"))
        let candidate = try #require(initial.validRows.first).candidateFingerprint

        let preview = AssetImportService().preview(
            csv: csv,
            source: source("stable"),
            existingCandidateFingerprints: [candidate]
        )

        #expect(preview.validRows.first?.duplicateDisposition == .possibleDuplicate)
        #expect(preview.invalidRows.isEmpty)
        #expect(preview.candidateDuplicateFingerprints == [candidate])
    }

    @Test("Fingerprint is stable across generated UUIDs and canonical numeric spelling")
    func fingerprintIsStable() throws {
        let first = AssetImportService().preview(
            csv: header + "\n Cash ,cash,notApplicable,CNY,high,1.0,2026-07-09T00:00:00Z,2.00,3.0",
            source: source("stable", displayName: "First display")
        )
        let second = AssetImportService().preview(
            csv: header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,2,3",
            source: source("stable", displayName: "Second display")
        )
        let firstRow = try #require(first.validRows.first)
        let secondRow = try #require(second.validRows.first)

        #expect(firstRow.asset.id != secondRow.asset.id)
        #expect(firstRow.candidateFingerprint == secondRow.candidateFingerprint)
    }

    @Test("Candidate fingerprint uses stable source ID rather than display name")
    func candidateFingerprintUsesSourceID() throws {
        let csv = header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let first = AssetImportService().preview(csv: csv, source: source(" stable-id ", displayName: "Broker A"))
        let second = AssetImportService().preview(csv: csv, source: source("other-id", displayName: "Broker A"))
        let firstRow = try #require(first.validRows.first)
        let secondRow = try #require(second.validRows.first)

        #expect(firstRow.valuation.source == "Broker A")
        #expect(firstRow.candidateFingerprint != secondRow.candidateFingerprint)
    }

    @Test("Optional externalId distinguishes otherwise identical rows")
    func fingerprintIncludesExternalID() throws {
        let externalHeader = header + ",externalId"
        let row = "Cash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"
        let preview = AssetImportService().preview(
            csv: externalHeader + "\n" + row + ",account-1\n" + row + ",account-2",
            source: source("broker-id", displayName: "Broker")
        )

        #expect(preview.warnings.isEmpty)
        #expect(preview.validRows.count == 2)
        let firstRow = try #require(preview.validRows.first)
        let secondRow = try #require(preview.validRows.dropFirst().first)
        #expect(firstRow.identityFingerprint != secondRow.identityFingerprint)
        #expect(preview.confirmedDuplicateFingerprints.isEmpty)
    }

    @Test("Repeated externalId is a confirmed duplicate and is blocked")
    func blocksConfirmedIdentityDuplicates() throws {
        let externalHeader = header + ",externalId"
        let row = "Cash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,,account-1"
        let preview = AssetImportService().preview(
            csv: externalHeader + "\n" + row + "\n" + row,
            source: source("broker-id")
        )
        let identity = try #require(preview.validRows.first?.identityFingerprint)

        #expect(preview.validRows.count == 1)
        #expect(preview.invalidRows.first?.errors == [.duplicateFingerprint(identity)])
        #expect(preview.confirmedDuplicateFingerprints == [identity])
    }

    @Test("Fingerprint uses rounded domain money values")
    func fingerprintUsesFinalDomainMoney() throws {
        let first = AssetImportService().preview(
            csv: header + "\nCash,cash,notApplicable,CNY,high,1.001,2026-07-09T00:00:00Z,,",
            source: source("same")
        )
        let second = AssetImportService().preview(
            csv: header + "\nCash,cash,notApplicable,CNY,high,1.002,2026-07-09T00:00:00Z,,",
            source: source("same")
        )
        let firstRow = try #require(first.validRows.first)
        let secondRow = try #require(second.validRows.first)

        #expect(firstRow.valuation.value.amount == 1)
        #expect(secondRow.valuation.value.amount == 1)
        #expect(firstRow.candidateFingerprint == secondRow.candidateFingerprint)
    }

    @Test("Blank source IDs and display names are distinct global errors")
    func rejectsInvalidImportSources() {
        let csv = header + "\nCash,cash,notApplicable,CNY,high,1,2026-07-09T00:00:00Z,,"

        let invalidID = AssetImportService().preview(
            csv: csv,
            source: ImportSource(id: " \n ", displayName: "Broker")
        )
        let invalidName = AssetImportService().preview(
            csv: csv,
            source: ImportSource(id: "stable", displayName: " \n ")
        )

        #expect(invalidID.globalErrors == [.invalidSourceID])
        #expect(invalidName.globalErrors == [.invalidSourceDisplayName])
        #expect(AssetImportService().preview(
            csv: csv,
            source: ImportSource(id: "unsafe\u{0000}", displayName: "Broker")
        ).globalErrors == [.invalidSourceID])
    }

    @Test("Strict ISO8601 accepts one through three fractional digits")
    func acceptsStrictISO8601Dates() {
        let dates = [
            "2026-07-09T12:30:00Z",
            "2026-07-09T12:30:00.1Z",
            "2026-07-09T12:30:00.12+08:00",
            "2026-07-09T12:30:00.123+08:00"
        ]

        for date in dates {
            let csv = header + "\nCash,cash,notApplicable,CNY,high,1,\(date),,"
            #expect(AssetImportService().preview(csv: csv, source: source()).validRows.count == 1)
        }
    }

    @Test("Strict ISO8601 rejects junk, missing timezone, invalid dates, and excessive fractions")
    func rejectsInvalidISO8601Dates() throws {
        let dates = [
            "2026-07-09T12:30:00Zjunk",
            "2026-07-09T12:30:00",
            "2026-02-30T12:30:00Z",
            "2026-07-09T12:30:00.1234Z",
            "2026-07-09T12:30:00.123456789Z"
        ]

        for date in dates {
            let csv = header + "\nCash,cash,notApplicable,CNY,high,1,\(date),,"
            let preview = AssetImportService().preview(csv: csv, source: source())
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
        let empty = AssetImportService().preview(csv: "", source: source())
        let headerOnly = AssetImportService().preview(csv: header, source: source())

        #expect(empty.globalErrors == [.emptyFile])
        #expect(headerOnly.globalErrors.isEmpty)
        #expect(headerOnly.validRows.isEmpty)
        #expect(headerOnly.invalidRows.isEmpty)
    }

    @Test("CSV parse failures are global errors")
    func reportsParseFailureGlobally() {
        let preview = AssetImportService().preview(csv: header + "\n\"open", source: source())

        #expect(preview.globalErrors == [.parseFailure(.unclosedQuote(logicalRow: 2, physicalRow: 2))])
        #expect(preview.validRows.isEmpty)
    }
}
