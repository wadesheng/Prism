import Foundation
import Testing
@testable import Prism

@Suite("Cash reconciliation CSV")
struct CashReconciliationCSVTests {
    @Test("Explicit mapping standardizes safe cash rows and discards unmapped financial identifiers")
    func previewsMappedRowsWithoutSensitiveColumns() throws {
        let account = try Account(
            name: "日常账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let mapping = try ReconciliationColumnMapping(assignments: [
            .reconciliationDate: 0,
            .currency: 2,
            .balance: 3,
            .source: 4,
        ])
        let csv = """
        date,account_number,currency,balance,source,card_tail
        2026-01-02,6222020202020202,CNY,2468.56,month-end,9999
        2026-01-03,secret-login,CNY,not-a-number,invalid-row,8888
        """

        let preview = CashReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "a", count: 64),
            account: account,
            mapping: mapping,
            dateFormat: .yearMonthDayHyphen,
            numberFormat: .decimalPoint,
            sourceLabel: "个人银行导出"
        )
        let expectedDate = try FinancialDate(year: 2026, month: 1, day: 2)
        let expectedBalance = try Money(2468.56, currency: .cny)

        #expect(preview.globalErrors.isEmpty)
        let valid = try #require(preview.validRows.only)
        #expect(valid.input.accountID == account.id)
        #expect(valid.input.asOf == expectedDate)
        #expect(valid.input.balance == expectedBalance)
        #expect(valid.sourceValue == "month-end")
        #expect(valid.duplicateDisposition == .unique)
        #expect(valid.normalizedSnapshotFingerprint.count == 64)
        #expect(preview.invalidRows.count == 1)
        let invalid = try #require(preview.invalidRows.first)
        #expect(invalid.sourceRow == 3)
        #expect(invalid.retainedMappedFields == [
            "reconciliationDate": "2026-01-03",
            "currency": "CNY",
            "balance": "not-a-number",
            "source": "invalid-row",
        ])

        let description = String(describing: preview)
        for forbidden in ["6222020202020202", "secret-login", "9999", "8888"] {
            #expect(!description.contains(forbidden))
        }
    }

    @Test("Mapping template edits create immutable traceable versions")
    func versionsMappingTemplates() throws {
        let mapping = try ReconciliationColumnMapping(assignments: [
            .reconciliationDate: 0,
            .currency: 1,
            .balance: 2,
        ])
        let templateID = UUID()
        let first = try ReconciliationMappingTemplateVersion(
            templateID: templateID,
            version: 1,
            name: "银行月末余额",
            mapping: mapping,
            dateFormat: .yearMonthDayHyphen,
            numberFormat: .decimalPoint,
            sourceLabel: "个人银行导出",
            createdAt: Date(timeIntervalSince1970: 1_767_312_000)
        )
        let renamed = try ReconciliationMappingTemplateVersion(
            templateID: templateID,
            version: 2,
            name: "银行余额 CSV",
            mapping: mapping,
            dateFormat: .yearMonthDayHyphen,
            numberFormat: .decimalPoint,
            sourceLabel: "个人银行导出",
            createdAt: Date(timeIntervalSince1970: 1_767_398_400)
        )

        let history = try ReconciliationMappingTemplateHistory(
            versions: [first, renamed]
        )

        #expect(history.versions == [first, renamed])
        #expect(history.latestVersions == [renamed])
        #expect(history.latestVersion(for: templateID) == renamed)
        let decoded = try JSONDecoder().decode(
            ReconciliationMappingTemplateHistory.self,
            from: JSONEncoder().encode(history)
        )
        #expect(decoded == history)
        #expect(throws: ReconciliationMappingTemplateError.invalidVersionSequence(
            templateID: templateID,
            expected: 2,
            actual: 3
        )) {
            try ReconciliationMappingTemplateHistory(versions: [
                first,
                ReconciliationMappingTemplateVersion(
                    templateID: templateID,
                    version: 3,
                    name: "跳号",
                    mapping: mapping,
                    dateFormat: .yearMonthDayHyphen,
                    numberFormat: .decimalPoint,
                    sourceLabel: nil,
                    createdAt: Date(timeIntervalSince1970: 1_767_484_800)
                ),
            ])
        }
    }

    @Test("AppStore persists template versions and deletes only the unused template as one CAS mutation")
    @MainActor
    func persistsAndDeletesUnusedTemplate() async throws {
        let initialInstant = Date(timeIntervalSince1970: 1_767_225_600)
        let mutationInstant = Date(timeIntervalSince1970: 1_767_484_800)
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialInstant),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: initialInstant
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: initial),
            clock: CSVReconciliationFixedClock(date: mutationInstant)
        )
        await store.load()
        let mapping = try ReconciliationColumnMapping(assignments: [
            .reconciliationDate: 0,
            .currency: 1,
            .balance: 2,
        ])
        let templateID = UUID()
        let first = try ReconciliationMappingTemplateVersion(
            templateID: templateID,
            version: 1,
            name: "银行月末余额",
            mapping: mapping,
            dateFormat: .yearMonthDayHyphen,
            numberFormat: .decimalPoint,
            sourceLabel: "个人银行导出",
            createdAt: mutationInstant
        )
        let second = try ReconciliationMappingTemplateVersion(
            templateID: templateID,
            version: 2,
            name: "银行余额 CSV",
            mapping: mapping,
            dateFormat: .yearMonthDayHyphen,
            numberFormat: .decimalPoint,
            sourceLabel: "个人银行导出",
            createdAt: mutationInstant
        )

        #expect(await store.saveReconciliationMappingTemplate(first))
        #expect(await store.saveReconciliationMappingTemplate(second))
        #expect(store.snapshot?.revision == 2)
        #expect(store.snapshot?.reconciliationMappingTemplateHistory.latestVersions
            == [second])

        #expect(await store.deleteReconciliationMappingTemplate(templateID: templateID))
        #expect(store.snapshot?.revision == 3)
        #expect(store.snapshot?.reconciliationMappingTemplateHistory == .empty)

        let encoded = try JSONEncoder().encode(initial)
        var legacyObject = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "reconciliationMappingTemplateHistory")
        let legacy = try JSONSerialization.data(withJSONObject: legacyObject)
        #expect(try JSONDecoder().decode(LedgerSnapshot.self, from: legacy)
            .reconciliationMappingTemplateHistory == .empty)
    }

    @Test("A mapped CSV row reuses the #41 confirmation path and blocks duplicate facts")
    @MainActor
    func confirmsMappedCSVRow() async throws {
        let initialInstant = Date(timeIntervalSince1970: 1_767_225_600)
        let confirmationInstant = Date(timeIntervalSince1970: 1_767_312_000)
        let account = try Account(
            name: "日常账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let asset = try Asset(
            name: "账户现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high,
            accountID: account.id
        )
        let oldValuation = try Valuation(
            assetID: asset.id,
            value: Money(100, currency: .cny),
            asOf: initialInstant,
            source: "手动录入",
            method: .manual
        )
        let mapping = try ReconciliationColumnMapping(assignments: [
            .reconciliationDate: 0,
            .currency: 2,
            .balance: 3,
            .source: 4,
        ])
        let template = try ReconciliationMappingTemplateVersion(
            version: 1,
            name: "银行余额",
            mapping: mapping,
            dateFormat: .yearMonthDayHyphen,
            numberFormat: .decimalPoint,
            sourceLabel: "个人银行导出",
            createdAt: initialInstant
        )
        let original = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: [oldValuation]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: initialInstant),
            reportingCurrency: .cny,
            reconciliationMappingTemplateHistory:
                ReconciliationMappingTemplateHistory(versions: [template]),
            accounts: [account],
            revision: 0,
            updatedAt: initialInstant
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: original),
            clock: CSVReconciliationFixedClock(date: confirmationInstant)
        )
        await store.load()
        let fileFingerprint = String(repeating: "b", count: 64)
        let csv = """
        date,account_number,currency,balance,source
        2026-01-02,6222020202020202,CNY,250.00,month-end
        """
        let importPreview = CashReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: fileFingerprint,
            account: account,
            mapping: mapping,
            dateFormat: template.dateFormat,
            numberFormat: template.numberFormat,
            sourceLabel: template.sourceLabel
        )
        let row = try #require(importPreview.validRows.only)

        let candidate = try store.previewCSVReconciliation(
            row: row,
            fileFingerprint: fileFingerprint,
            mappingTemplateVersionID: template.id,
            sourceLabel: importPreview.sourceLabel
        )
        #expect(candidate.snapshot.sourceType == .csvCash)
        #expect(candidate.importAudit?.sourceValue == "month-end")
        #expect(store.snapshot == original)

        #expect(await store.confirmManualCashReconciliation(candidate))
        let record = try #require(store.snapshot?.reconciliationHistory.records.only)
        #expect(record.importAudit?.fileFingerprint == fileFingerprint)
        #expect(record.importAudit?.normalizedSnapshotFingerprint
            == row.normalizedSnapshotFingerprint)
        #expect(record.importAudit?.mappingTemplateVersionID == template.id)
        #expect(record.snapshot.sourceType == .csvCash)
        #expect(store.snapshot?.revision == 1)

        let saved = try #require(store.snapshot)
        let export = try ReadableLedgerExportService().csv(snapshot: saved)
        let exportRecords = try CSVParser().parse(
            try #require(String(data: export, encoding: .utf8))
        )
        let exportHeaders = try #require(exportRecords.first?.fields)
        let reconciliationFields = try #require(exportRecords.first {
            $0.fields.first == "reconciliation"
        }?.fields)
        let templateFields = try #require(exportRecords.first {
            $0.fields.first == "reconciliationMappingTemplate"
        }?.fields)
        #expect(reconciliationFields[
            try #require(exportHeaders.firstIndex(of: "fileFingerprint"))
        ] == fileFingerprint)
        #expect(reconciliationFields[
            try #require(exportHeaders.firstIndex(of: "snapshotFingerprint"))
        ] == row.normalizedSnapshotFingerprint)
        #expect(reconciliationFields[
            try #require(exportHeaders.firstIndex(of: "mappingTemplateVersionId"))
        ] == template.id.uuidString)
        #expect(templateFields[
            try #require(exportHeaders.firstIndex(of: "templateVersion"))
        ] == "1")
        #expect(templateFields[
            try #require(exportHeaders.firstIndex(of: "name"))
        ] == template.name)
        let sourceSearch = WorkspaceSearch.results(
            query: "month-end",
            in: saved
        )
        #expect(sourceSearch.reconciliationRecords == [record])
        let templateSearch = WorkspaceSearch.results(
            query: template.name,
            in: saved
        )
        #expect(templateSearch.reconciliationMappingTemplates == [template])
        let advisorInput = try DefaultAdvisorAnalysisInputBuilder().build(
            ledger: saved,
            generatedAt: confirmationInstant,
            timeZone: TimeZone(identifier: "Asia/Shanghai")!
        )
        let requestBodies = try [
            OpenAIAdvisorRequestFactory().make(
                input: advisorInput,
                apiKey: "test-key"
            ).httpBody,
            DeepSeekAdvisorRequestFactory().make(
                input: advisorInput,
                apiKey: "test-key"
            ).httpBody,
        ].compactMap { $0 }.map {
            String(decoding: $0, as: UTF8.self).lowercased()
        }
        for body in requestBodies {
            for forbidden in [
                template.name.lowercased(),
                template.id.uuidString.lowercased(),
                template.templateID.uuidString.lowercased(),
                "个人银行导出",
                "month-end",
                fileFingerprint,
                row.normalizedSnapshotFingerprint,
                "csvcash",
            ] {
                #expect(!body.contains(forbidden))
            }
        }

        #expect(throws: AppStoreError.duplicateReconciliationSnapshot(
            row.normalizedSnapshotFingerprint
        )) {
            try store.previewCSVReconciliation(
                row: row,
                fileFingerprint: fileFingerprint,
                mappingTemplateVersionID: template.id,
                sourceLabel: importPreview.sourceLabel
            )
        }
        #expect(await store.deleteReconciliationMappingTemplate(
            templateID: template.templateID
        ) == false)
        #expect(store.lastError == .reconciliationMappingTemplateInUse(
            template.templateID
        ))
        let encoded = String(
            decoding: try JSONEncoder().encode(store.snapshot),
            as: UTF8.self
        )
        #expect(!encoded.contains("6222020202020202"))
        #expect(!encoded.contains("account_number"))
    }

    @Test("Error export includes only mapped fields with CSV escaping and formula protection")
    func exportsSanitizedErrors() throws {
        let account = try Account(
            name: "日常账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let mapping = try ReconciliationColumnMapping(assignments: [
            .reconciliationDate: 0,
            .currency: 2,
            .balance: 3,
            .source: 4,
        ])
        let preview = CashReconciliationCSVService().preview(
            csv: """
            date,account_number,currency,balance,source
            2026-01-02,6222020202020202,CNY,invalid,"=HYPERLINK(""bad"")"
            """,
            fileFingerprint: String(repeating: "c", count: 64),
            account: account,
            mapping: mapping,
            dateFormat: .yearMonthDayHyphen,
            numberFormat: .decimalPoint,
            sourceLabel: nil
        )
        let data = try CashReconciliationErrorCSVExporter().export(
            preview.invalidRows
        )
        let text = try #require(String(data: data, encoding: .utf8))
        let records = try CSVParser().parse(text)

        #expect(records.count == 2)
        #expect(records[1].fields[4] == "'=HYPERLINK(\"bad\")")
        #expect(!text.contains("6222020202020202"))
        #expect(!text.contains("account_number"))
        #expect(text.contains("\r\n"))
    }

    @Test("Preview flags a previously imported file without treating its name as account data")
    func flagsDuplicateFileFingerprint() throws {
        let account = try Account(
            name: "日常账户",
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let mapping = try ReconciliationColumnMapping(assignments: [
            .reconciliationDate: 0,
            .currency: 1,
            .balance: 2,
        ])
        let fingerprint = String(repeating: "d", count: 64)

        let preview = CashReconciliationCSVService().preview(
            csv: "date,currency,balance\n2026-01-02,CNY,100",
            fileFingerprint: fingerprint,
            account: account,
            mapping: mapping,
            dateFormat: .yearMonthDayHyphen,
            numberFormat: .decimalPoint,
            sourceLabel: nil,
            existingFileFingerprints: [fingerprint]
        )

        #expect(preview.isPreviouslyImportedFile)
        #expect(preview.validRows.only?.duplicateDisposition == .unique)
    }

    @Test("The shared safe reader accepts supported BOM encodings and rejects unsafe text")
    func readsOnlySafeCSVFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: "PrismCashCSV-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let csv = "date,currency,balance\n2026-01-02,CNY,100"

        let utf8URL = directory.appending(path: "utf8.csv")
        try Data(csv.utf8).write(to: utf8URL)
        #expect(try CSVImportFileReader().read(url: utf8URL).encoding == .utf8)

        let utf16URL = directory.appending(path: "utf16.csv")
        var utf16 = Data([0xFF, 0xFE])
        utf16.append(try #require(csv.data(using: .utf16LittleEndian)))
        try utf16.write(to: utf16URL)
        #expect(
            try CSVImportFileReader().read(url: utf16URL).encoding
                == .utf16LittleEndian
        )

        let unsafeURL = directory.appending(path: "nul.csv")
        try Data([0x61, 0x00, 0x62]).write(to: unsafeURL)
        #expect(throws: CSVImportFileError.containsNUL) {
            try CSVImportFileReader().read(url: unsafeURL)
        }

        let tooLargeURL = directory.appending(path: "large.csv")
        try Data(repeating: 0x61, count: 9).write(to: tooLargeURL)
        #expect(throws: CSVImportFileError.fileTooLarge(maximum: 8, actual: 9)) {
            try CSVImportFileReader(maximumByteCount: 8).read(url: tooLargeURL)
        }
    }
}

private extension Collection {
    var only: Element? { count == 1 ? first : nil }
}

private struct CSVReconciliationFixedClock: AppClock {
    let date: Date
    func now() -> Date { date }
}
