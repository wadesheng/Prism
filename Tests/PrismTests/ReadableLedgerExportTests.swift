import Foundation
import Testing
@testable import Prism

@Suite("Readable ledger exports")
struct ReadableLedgerExportTests {
    @Test("JSON is deterministic, versioned and round-trips the complete snapshot")
    func jsonRoundTrip() throws {
        let snapshot = try fixture()
        let exportedAt = Date(timeIntervalSince1970: 1_800_000_000.123)
        let service = ReadableLedgerExportService()

        let first = try service.json(
            snapshot: snapshot,
            advisorReportHistory: [],
            exportedAt: exportedAt
        )
        let second = try service.json(
            snapshot: snapshot,
            advisorReportHistory: [],
            exportedAt: exportedAt
        )
        let envelope = try service.decodeJSON(first)

        #expect(first == second)
        #expect(envelope.format == ReadableLedgerExportEnvelope.formatIdentifier)
        #expect(envelope.formatVersion == 2)
        #expect(envelope.exportedAt == exportedAt)
        #expect(envelope.snapshot == snapshot)
        let exportedValuation = try #require(envelope.snapshot.portfolio.valuations.first)
        #expect(exportedValuation.method == .appraisal)
        #expect(exportedValuation.source == "独立评估机构")
        #expect(exportedValuation.note == "估值备注：折价情景已复核")
        let text = try #require(String(data: first, encoding: .utf8))
        #expect(text.contains("\"format\" : \"Prism Readable Ledger Export\""))
        #expect(text.contains("资产, \\\"安全\\\""))
        #expect(text.contains("估值备注：折价情景已复核"))
        #expect(!text.localizedCaseInsensitiveContains("apiKey"))
        #expect(!text.contains("/Users/"))
    }

    @Test("Readable ledger JSON includes the same versioned Advisor Report History export")
    func jsonIncludesAdvisorHistory() throws {
        let generatedAt = Date(timeIntervalSince1970: 1_783_987_200)
        let advisorFixture = try latestAdvisorFixture(generatedAt: generatedAt)
        let record = try AdvisorReportHistoryRecord(
            id: UUID(uuidString: "d3000000-0000-0000-0000-000000000001")!,
            origin: .manual,
            report: advisorFixture.1,
            input: advisorFixture.0
        )
        let exportedAt = Date(timeIntervalSince1970: 1_800_000_000.123)

        let data = try ReadableLedgerExportService().json(
            snapshot: try fixture(),
            advisorReportHistory: [record],
            exportedAt: exportedAt
        )
        let envelope = try ReadableLedgerExportService().decodeJSON(data)

        #expect(envelope.formatVersion == 2)
        #expect(envelope.advisorReportHistory.formatVersion == 1)
        #expect(envelope.advisorReportHistory.exportedAt == exportedAt)
        #expect(envelope.advisorReportHistory.reports.map(\.id) == [record.id])
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("Prism Advisor Report History Export"))
        #expect(!text.contains("reportData"))
    }

    @Test("Readable ledger JSON streams the complete Advisor history")
    func streamedJSONIncludesAdvisorHistory() async throws {
        let generatedAt = Date(timeIntervalSince1970: 1_783_987_200)
        let advisorFixture = try latestAdvisorFixture(generatedAt: generatedAt)
        let record = try AdvisorReportHistoryRecord(
            id: UUID(uuidString: "d3000000-0000-0000-0000-000000000002")!,
            origin: .manual,
            report: advisorFixture.1,
            input: advisorFixture.0
        )
        let destination = FileManager.default.temporaryDirectory.appending(
            path: "prism-ledger-stream-\(UUID().uuidString).json"
        )
        defer { try? FileManager.default.removeItem(at: destination) }

        try await ReadableLedgerExportService().writeJSON(
            snapshot: try fixture(),
            to: destination,
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000.123)
        ) { visit in
            try visit(record)
        }
        let envelope = try ReadableLedgerExportService().decodeJSON(
            Data(contentsOf: destination)
        )

        #expect(envelope.advisorReportHistory.reports.map(\.id) == [record.id])
    }

    @Test("CSV includes assets, all valuations and liabilities with RFC 4180 escaping")
    func csvCoverageAndEscaping() throws {
        let snapshot = try fixture()
        let data = try ReadableLedgerExportService().csv(snapshot: snapshot)
        let text = try #require(String(data: data, encoding: .utf8))
        let records = try CSVParser().parse(text)

        #expect(records.first?.fields == ReadableLedgerExportService.csvHeaders)
        #expect(records.dropFirst().map { $0.fields[0] } == [
            "asset", "valuation", "valuation", "liability",
            "liabilityBalanceObservation", "completeSnapshot"
        ])
        #expect(records[1].fields[3] == "资产, \"安全\"")
        #expect(records[2].fields[7] == "100.00")
        #expect(records[3].fields[7] == "125.50")
        #expect(records[4].fields[3] == "信用卡")
        let detailsIndex = try #require(
            records.first?.fields.firstIndex(of: "detailsJSON")
        )
        let details = Data(records[6].fields[detailsIndex].utf8)
        let decodedSnapshot = try ReadableLedgerExportService().decodeSnapshotJSON(details)
        #expect(decodedSnapshot == snapshot)
        let exportedValuation = try #require(decodedSnapshot.portfolio.valuations.first)
        #expect(exportedValuation.method == .appraisal)
        #expect(exportedValuation.source == "独立评估机构")
        #expect(exportedValuation.note == "估值备注：折价情景已复核")
        #expect(text.contains("估值备注：折价情景已复核"))
        #expect(text.contains("\r\n"))
    }

    @Test("CSV exposes Institution, Account ownership, and immutable Transfer facts")
    func csvAccountDomainCoverage() throws {
        let institution = try Institution(
            id: UUID(uuidString: "92000000-0000-0000-0000-000000000001")!,
            name: "招商银行"
        )
        let source = try Account(
            id: UUID(uuidString: "92000000-0000-0000-0000-000000000002")!,
            name: "应急储备账户",
            institutionID: institution.id,
            type: .bank,
            baseCurrency: .cny,
            purpose: .emergencyReserve,
            accessibility: .conditional,
            targetCashCeiling: Money(50_000, currency: .cny)
        )
        let destination = try Account(
            id: UUID(uuidString: "92000000-0000-0000-0000-000000000003")!,
            name: "历史证券账户",
            institutionID: institution.id,
            type: .securities,
            baseCurrency: .usd,
            purpose: .investment,
            accessibility: .restricted,
            isArchived: true
        )
        let asset = try Asset(
            id: UUID(uuidString: "92000000-0000-0000-0000-000000000004")!,
            name: "账户现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: source.id
        )
        let effective = try Transfer(
            id: UUID(uuidString: "92000000-0000-0000-0000-000000000005")!,
            date: FinancialDate(year: 2026, month: 7, day: 14),
            sourceAccountID: source.id,
            destinationAccountID: destination.id,
            sentAmount: Money(700, currency: .cny),
            receivedAmount: Money(100, currency: .usd)
        )
        let voided = try Transfer(
            id: UUID(uuidString: "92000000-0000-0000-0000-000000000006")!,
            date: FinancialDate(year: 2026, month: 7, day: 13),
            sourceAccountID: destination.id,
            destinationAccountID: source.id,
            sentAmount: Money(10, currency: .usd),
            receivedAmount: Money(70, currency: .cny),
            isVoided: true
        )
        let snapshot = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset]),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_800_000_000)
            ),
            reportingCurrency: .cny,
            institutions: [institution],
            accounts: [source, destination],
            transfers: [effective, voided],
            revision: 7,
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        let data = try ReadableLedgerExportService().csv(snapshot: snapshot)
        let records = try CSVParser().parse(try #require(String(data: data, encoding: .utf8)))
        let headers = try #require(records.first?.fields)

        #expect(records.dropFirst().map { $0.fields[0] } == [
            "institution", "account", "account", "asset", "transfer", "transfer",
            "completeSnapshot",
        ])
        let institutionRow = records[1].fields
        #expect(try field("name", in: institutionRow, headers: headers) == institution.name)
        let sourceRow = records[2].fields
        #expect(try field("institutionId", in: sourceRow, headers: headers) == institution.id.uuidString)
        #expect(try field("subtype", in: sourceRow, headers: headers) == AccountType.bank.rawValue)
        #expect(try field("currency", in: sourceRow, headers: headers) == Currency.cny.rawValue)
        #expect(try field("purpose", in: sourceRow, headers: headers) == AccountPurpose.emergencyReserve.rawValue)
        #expect(try field("accessibility", in: sourceRow, headers: headers) == AccountAccessibility.conditional.rawValue)
        #expect(try field("targetCashCeiling", in: sourceRow, headers: headers) == "50000.00")
        let assetRow = records[4].fields
        #expect(try field("accountId", in: assetRow, headers: headers) == source.id.uuidString)
        let effectiveRow = records[5].fields
        #expect(try field("asOf", in: effectiveRow, headers: headers) == "2026-07-14")
        #expect(try field("sourceAccountId", in: effectiveRow, headers: headers) == source.id.uuidString)
        #expect(try field("destinationAccountId", in: effectiveRow, headers: headers) == destination.id.uuidString)
        #expect(try field("sentCurrency", in: effectiveRow, headers: headers) == "CNY")
        #expect(try field("sentAmount", in: effectiveRow, headers: headers) == "700.00")
        #expect(try field("receivedCurrency", in: effectiveRow, headers: headers) == "USD")
        #expect(try field("receivedAmount", in: effectiveRow, headers: headers) == "100.00")
        #expect(try field("isVoided", in: effectiveRow, headers: headers) == "false")
        #expect(try field("isVoided", in: records[6].fields, headers: headers) == "true")
        let details = Data(try field("detailsJSON", in: records[7].fields, headers: headers).utf8)
        #expect(try ReadableLedgerExportService().decodeSnapshotJSON(details) == snapshot)
    }

    @Test("JSON rejects unknown format versions and invalid export dates")
    func jsonValidation() throws {
        let service = ReadableLedgerExportService()
        let data = try service.json(
            snapshot: fixture(),
            advisorReportHistory: [],
            exportedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
        var object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        object["formatVersion"] = 99
        let tampered = try JSONSerialization.data(withJSONObject: object)

        #expect(throws: ReadableLedgerExportError.unsupportedVersion(99)) {
            try service.decodeJSON(tampered)
        }
        #expect(throws: ReadableLedgerExportError.invalidExportDate) {
            try service.json(
                snapshot: fixture(),
                advisorReportHistory: [],
                exportedAt: Date(timeIntervalSinceReferenceDate: .infinity)
            )
        }
    }

    @Test("CSV text fields cannot become spreadsheet formulas")
    func csvFormulaHardening() throws {
        let names = [
            "=HYPERLINK(\"https://example.invalid\")",
            "+SUM(1,1)",
            " -1+2",
            "\t@SUM(1,1)"
        ]
        let assets = try names.map { name in
            try Asset(
                name: name,
                category: .cash,
                market: .notApplicable,
                currency: .cny,
                liquidity: .high
            )
        }
        let snapshot = try baseSnapshot(portfolio: Portfolio(assets: assets))
        let text = try #require(String(
            data: ReadableLedgerExportService().csv(snapshot: snapshot),
            encoding: .utf8
        ))
        let records = try CSVParser().parse(text)

        #expect(records.dropFirst().filter { $0.fields[0] == "asset" }.allSatisfy {
            $0.fields[3].hasPrefix("'")
        })
    }

    private func fixture() throws -> LedgerSnapshot {
        let asset = try Asset(
            id: UUID(uuidString: "91000000-0000-0000-0000-000000000001")!,
            name: "资产, \"安全\"",
            category: .fund,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .medium,
            quantity: 2,
            costBasis: Money(90, currency: .cny)
        )
        let valuations = [
            try Valuation(
                id: UUID(uuidString: "91000000-0000-0000-0000-000000000002")!,
                assetID: asset.id,
                value: Money(100, currency: .cny),
                asOf: Date(timeIntervalSince1970: 1_700_000_000.123),
                source: "独立评估机构",
                method: .appraisal,
                note: "估值备注：折价情景已复核"
            ),
            try Valuation(
                id: UUID(uuidString: "91000000-0000-0000-0000-000000000003")!,
                assetID: asset.id,
                value: Money(125.5, currency: .cny),
                asOf: Date(timeIntervalSince1970: 1_800_000_000.456),
                source: "手动",
                method: .manual
            )
        ]
        let liability = try Liability(
            id: UUID(uuidString: "91000000-0000-0000-0000-000000000004")!,
            name: "信用卡",
            kind: .creditCard,
            balance: Money(20, currency: .cny),
            annualInterestRate: 0.18,
            monthlyPayment: Money(5, currency: .cny),
            dueDate: Date(timeIntervalSince1970: 1_900_000_000)
        )
        return try baseSnapshot(
            portfolio: Portfolio(
                assets: [asset],
                liabilities: [liability],
                valuations: valuations
            )
        )
    }

    private func baseSnapshot(portfolio: Portfolio) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: portfolio,
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_800_000_000)
            ),
            reportingCurrency: .cny,
            revision: 7,
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000.789)
        )
    }

    private func field(
        _ name: String,
        in row: [String],
        headers: [String]
    ) throws -> String {
        let index = try #require(headers.firstIndex(of: name))
        return row[index]
    }
}
