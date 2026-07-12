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

        let first = try service.json(snapshot: snapshot, exportedAt: exportedAt)
        let second = try service.json(snapshot: snapshot, exportedAt: exportedAt)
        let envelope = try service.decodeJSON(first)

        #expect(first == second)
        #expect(envelope.format == ReadableLedgerExportEnvelope.formatIdentifier)
        #expect(envelope.formatVersion == 1)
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

    @Test("CSV includes assets, all valuations and liabilities with RFC 4180 escaping")
    func csvCoverageAndEscaping() throws {
        let snapshot = try fixture()
        let data = try ReadableLedgerExportService().csv(snapshot: snapshot)
        let text = try #require(String(data: data, encoding: .utf8))
        let records = try CSVParser().parse(text)

        #expect(records.first?.fields == ReadableLedgerExportService.csvHeaders)
        #expect(records.dropFirst().map { $0.fields[0] } == [
            "asset", "valuation", "valuation", "liability", "completeSnapshot"
        ])
        #expect(records[1].fields[3] == "资产, \"安全\"")
        #expect(records[2].fields[7] == "100.00")
        #expect(records[3].fields[7] == "125.50")
        #expect(records[4].fields[3] == "信用卡")
        let details = Data(records[5].fields[18].utf8)
        let decodedSnapshot = try ReadableLedgerExportService().decodeSnapshotJSON(details)
        #expect(decodedSnapshot == snapshot)
        let exportedValuation = try #require(decodedSnapshot.portfolio.valuations.first)
        #expect(exportedValuation.method == .appraisal)
        #expect(exportedValuation.source == "独立评估机构")
        #expect(exportedValuation.note == "估值备注：折价情景已复核")
        #expect(text.contains("估值备注：折价情景已复核"))
        #expect(text.contains("\r\n"))
    }

    @Test("JSON rejects unknown format versions and invalid export dates")
    func jsonValidation() throws {
        let service = ReadableLedgerExportService()
        let data = try service.json(
            snapshot: fixture(),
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
}
