import Foundation
import Testing
@testable import Prism

private struct SecuritiesReconciliationFixedClock: AppClock {
    let date: Date
    func now() -> Date { date }
}

@Suite("Securities reconciliation")
struct SecuritiesReconciliationTests {
    private let importedAt = Date(timeIntervalSince1970: 1_767_312_000)

    @Test("Generic securities reconciliation cannot create an unverified stock")
    func rejectsUnverifiedStockCreation() throws {
        let account = try makeAccount()
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Apple,XNAS,AAPL,XNAS:AAPL,USD,2,500,250,300,150,position
        """
        let preview =
            SecuritiesReconciliationCSVService()
                .preview(
                    csv: csv,
                    fileFingerprint:
                        String(
                            repeating: "e",
                            count: 64
                        ),
                    account: account,
                    mapping: .standard,
                    assets: [],
                    valuations: [],
                    sourceLedgerRevision: 0
                )
        let row = try #require(
            preview.positionRows.first
        )

        #expect(
            throws:
                SecuritiesReconciliationProposalError
                    .unverifiedStockCreation(
                        row.sourceRow
                    )
        ) {
            try preview.proposal(
                resolutions: [
                    row.sourceRow:
                        .create(
                            category: .stock,
                            liquidity: .high
                        )
                ],
                sourceLabel:
                    "券商月结单"
            )
        }
    }

    @Test("Stable instrument identifiers match before names and duplicate identifiers stay ambiguous")
    func matchesOnlyWithDeterministicEvidence() throws {
        let account = try makeAccount()
        let nasdaq = try makeAsset(
            name: "Apple",
            accountID: account.id,
            venue: .nasdaq,
            symbol: "AAPL",
            quantity: 1
        )
        let renamed = try makeAsset(
            name: "Apple Holdings",
            accountID: account.id,
            venue: .nasdaq,
            symbol: "AAPL"
        )
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Completely Different,XNAS,AAPL,XNAS:AAPL,USD,2,500,,,,position
        """

        let unique = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "a", count: 64),
            account: account,
            mapping: .standard,
            assets: [nasdaq],
            valuations: [],
            sourceLedgerRevision: 4
        )
        let match = try #require(unique.positionRows.sole)
        let expectedMatch = SecuritiesPositionMatch.matched(
            assetID: nasdaq.id,
            rule: .stableIdentifier
        )
        #expect(match.match == expectedMatch)

        let ambiguous = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "b", count: 64),
            account: account,
            mapping: .standard,
            assets: [nasdaq, renamed],
            valuations: [],
            sourceLedgerRevision: 4
        )
        let conflict = try #require(ambiguous.positionRows.sole)
        let expectedConflict = SecuritiesPositionMatch.ambiguous(
            candidateAssetIDs: [nasdaq.id, renamed.id].sorted {
                $0.uuidString < $1.uuidString
            },
            reason: .duplicateStableIdentifier
        )
        #expect(conflict.match == expectedConflict)
    }

    @Test("A cross-market code without a venue and a similar name are never auto-selected")
    func rejectsWeakEvidence() throws {
        let account = try makeAccount()
        let nasdaq = try makeAsset(
            name: "Example Technology",
            accountID: account.id,
            venue: .nasdaq,
            symbol: "ABC"
        )
        let shanghai = try makeAsset(
            name: "示例科技",
            accountID: account.id,
            venue: .shanghai,
            symbol: "ABC"
        )
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Example Tech,,ABC,,USD,1,100,,,,position
        """

        let preview = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "c", count: 64),
            account: account,
            mapping: .standard,
            assets: [nasdaq, shanghai],
            valuations: [],
            sourceLedgerRevision: 0
        )

        let row = try #require(preview.positionRows.sole)
        let expected = SecuritiesPositionMatch.ambiguous(
            candidateAssetIDs: [nasdaq.id, shanghai.id].sorted {
                $0.uuidString < $1.uuidString
            },
            reason: .crossMarketCode
        )
        #expect(row.match == expected)
    }

    @Test("New candidates and matched valuations commit atomically without overwriting quantity or cost")
    @MainActor
    func confirmsBatchAtomically() async throws {
        let account = try makeAccount()
        let existing = try makeAsset(
            name: "Apple",
            accountID: account.id,
            venue: .nasdaq,
            symbol: "AAPL",
            quantity: 1,
            cost: 100
        )
        let oldValuation = try Valuation(
            assetID: existing.id,
            value: Money(120, currency: .usd),
            asOf: Date(timeIntervalSince1970: 1_767_225_600),
            source: "旧估值",
            method: .manual
        )
        let original = try LedgerSnapshot(
            portfolio: Portfolio(assets: [existing], valuations: [oldValuation]),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(timeIntervalSince1970: 1_767_225_600)
            ),
            reportingCurrency: .usd,
            accounts: [account],
            revision: 7,
            updatedAt: Date(timeIntervalSince1970: 1_767_225_600)
        )
        let repository = InMemoryLedgerRepository(snapshot: original)
        let store = AppStore(
            repository: repository,
            clock: SecuritiesReconciliationFixedClock(date: importedAt)
        )
        await store.load()
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Apple,XNAS,AAPL,XNAS:AAPL,USD,2,500,250,300,150,position
        2026-01-02,Vanguard ETF,ARCX,VTI,ARCX:VTI,USD,3,900,300,750,250,position
        """
        let preview = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "d", count: 64),
            account: account,
            mapping: .standard,
            assets: original.portfolio.assets,
            valuations: original.portfolio.valuations,
            sourceLedgerRevision: original.revision
        )
        let newRow = try #require(preview.positionRows.first {
            $0.snapshot.name == "Vanguard ETF"
        })
        let proposal = try preview.proposal(
            resolutions: [
                newRow.sourceRow: .create(
                    category: .fund,
                    liquidity: .high
                )
            ],
            sourceLabel: "券商月结单"
        )

        #expect(
            await store.confirmSecuritiesReconciliation(
                proposal
            )
        )

        let saved = try #require(store.snapshot)
        #expect(saved.revision == 8)
        let unchanged = try #require(saved.portfolio.assets.first {
            $0.id == existing.id
        })
        #expect(unchanged.quantity == 1)
        let expectedCost = try Money(100, currency: .usd)
        #expect(unchanged.costBasis == expectedCost)
        #expect(saved.portfolio.valuations.filter { $0.assetID == existing.id }.count == 2)
        #expect(saved.portfolio.assets.count == 2)
        #expect(saved.portfolio.valuations.count == 3)
        let record = try #require(
            saved.securitiesReconciliationHistory.records.sole
        )
        #expect(record.sourceLedgerRevision == 7)
        #expect(record.resultLedgerRevision == 8)
        #expect(record.unresolvedRowCount == 0)
        let existingDecision = try #require(record.decisions.first {
            $0.assetID == existing.id
        })
        #expect(existingDecision.quantityDifference == 1)
        let expectedCostDifference = try Money(200, currency: .usd)
        #expect(existingDecision.totalCostDifference == expectedCostDifference)
    }

    @Test("Explicit quantity and total-cost confirmation creates immutable adjustments and updates only current facts")
    @MainActor
    func confirmsPositionAndCostAdjustments() async throws {
        let account = try makeAccount()
        let existing = try makeAsset(
            name: "Apple",
            accountID: account.id,
            venue: .nasdaq,
            symbol: "AAPL",
            quantity: 1,
            cost: 100
        )
        let initial = try emptySnapshot(
            account: account,
            assets: [existing],
            revision: 0
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: initial),
            clock: SecuritiesReconciliationFixedClock(
                date: importedAt
            )
        )
        await store.load()
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Apple,XNAS,AAPL,XNAS:AAPL,USD,2,500,250,300,150,position
        """
        let preview = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "6", count: 64),
            account: account,
            mapping: .standard,
            assets: [existing],
            valuations: [],
            sourceLedgerRevision: 0
        )
        let row = try #require(preview.positionRows.sole)
        let unitCandidate = try #require(
            preview.proposal(
                confirmedCostBasisAdjustmentRows: [
                    row.sourceRow: .unit
                ]
            ).costBasisAdjustments.sole
        )
        #expect(unitCandidate.kind == .unit)
        let expectedUnitCostBasis = try Money(
            300,
            currency: .usd
        )
        #expect(unitCandidate.afterCostBasis == expectedUnitCostBasis)
        let proposal = try preview.proposal(
            confirmedQuantityAdjustmentRows: [row.sourceRow],
            confirmedCostBasisAdjustmentRows: [
                row.sourceRow: .total
            ],
            sourceLabel: "Broker Statement"
        )

        #expect(await store.confirmSecuritiesReconciliation(proposal))
        let saved = try #require(store.snapshot)
        let adjusted = try #require(
            saved.portfolio.assets.first { $0.id == existing.id }
        )
        #expect(adjusted.quantity == 2)
        let expectedBeforeCost = try Money(100, currency: .usd)
        let expectedAfterCost = try Money(300, currency: .usd)
        #expect(adjusted.costBasis == expectedAfterCost)
        let position = try #require(
            saved.positionReconciliationAdjustmentHistory
                .positionAdjustments.sole
        )
        let cost = try #require(
            saved.positionReconciliationAdjustmentHistory
                .costBasisAdjustments.sole
        )
        let record = try #require(
            saved.securitiesReconciliationHistory.records.sole
        )
        #expect(position.reconciliationRecordID == record.id)
        #expect(position.beforeQuantity == 1)
        #expect(position.afterQuantity == 2)
        #expect(position.difference == 1)
        #expect(cost.reconciliationRecordID == record.id)
        #expect(cost.beforeCostBasis == expectedBeforeCost)
        #expect(cost.afterCostBasis == expectedAfterCost)
        #expect(cost.kind == .total)
        #expect(saved.analysisInputState.transactions.isEmpty)
        #expect(saved.transfers.isEmpty)

        let analysis = try AnalysisSnapshot(
            ledger: saved,
            referenceDate: importedAt,
            staleAfterDays: 30,
            evidence: .empty
        )
        #expect(
            analysis.portfolioInput
                .reconciliationAdjustedAssetIDs == [existing.id]
        )
        guard case .available(let profitLoss) =
                PortfolioAnalysisEngine().analyze(
                    analysis.portfolioInput
                ).profitLoss else {
            Issue.record("Expected profit/loss section")
            return
        }
        #expect(profitLoss.sole?.historyCoverage == .incomplete)

        let csvExport = try ReadableLedgerExportService()
            .csv(snapshot: saved)
        let csvText = String(decoding: csvExport, as: UTF8.self)
        #expect(csvText.contains(
            "positionReconciliationAdjustment"
        ))
        #expect(csvText.contains(
            "costBasisReconciliationAdjustment"
        ))
        let decoded = try JSONDecoder().decode(
            LedgerSnapshot.self,
            from: JSONEncoder().encode(saved)
        )
        #expect(
            decoded.positionReconciliationAdjustmentHistory
                == saved.positionReconciliationAdjustmentHistory
        )
        let backup = try PrismBackupService(
            iterations: 100_000
        ).seal(
            snapshot: saved,
            passphrase: "adjustment backup",
            exportedAt: importedAt
        )
        #expect(
            try PrismBackupService(iterations: 100_000).open(
                backup,
                passphrase: "adjustment backup"
            ).snapshot.positionReconciliationAdjustmentHistory
                == saved.positionReconciliationAdjustmentHistory
        )
        let advisorInput =
            try DefaultAdvisorAnalysisInputBuilder().build(
                ledger: saved,
                generatedAt: importedAt,
                timeZone: TimeZone(secondsFromGMT: 0)!
            )
        for body in try [
            OpenAIAdvisorRequestFactory().make(
                input: advisorInput,
                apiKey: "test"
            ).httpBody,
            DeepSeekAdvisorRequestFactory().make(
                input: advisorInput,
                apiKey: "test"
            ).httpBody,
        ].compactMap({ $0 }).map({
            String(decoding: $0, as: UTF8.self).lowercased()
        }) {
            #expect(!body.contains("broker statement"))
            #expect(!body.contains(
                "positionreconciliationadjustment"
            ))
            #expect(!body.contains(
                "costbasisreconciliationadjustment"
            ))
        }
    }

    @Test("Cash rows are split into the existing cash-reconciliation input path")
    func reusesCashInput() throws {
        let account = try makeAccount()
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Cash,,,,USD,,88,,,,cash
        """
        let preview = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "e", count: 64),
            account: account,
            mapping: .standard,
            assets: [],
            valuations: [],
            sourceLedgerRevision: 0
        )

        let row = try #require(preview.cashRows.sole)
        #expect(row.input.accountID == account.id)
        let expectedBalance = try Money(88, currency: .usd)
        #expect(row.input.balance == expectedBalance)
        #expect(preview.positionRows.isEmpty)
    }

    @Test("A securities-account cash row confirms through the existing cash reconciliation history")
    @MainActor
    func confirmsCashThroughExistingPath() async throws {
        let account = try makeAccount()
        let initial = try emptySnapshot(account: account, revision: 0)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: initial),
            clock: SecuritiesReconciliationFixedClock(date: importedAt)
        )
        await store.load()
        let fileFingerprint = String(repeating: "4", count: 64)
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Cash,,,,USD,,88,,,,cash
        """
        let imported = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: fileFingerprint,
            account: account,
            mapping: .standard,
            assets: [],
            valuations: [],
            sourceLedgerRevision: 0
        )
        let cash = try #require(imported.cashRows.sole)
        let cashRow = CashReconciliationCSVValidRow(
            sourceRow: cash.sourceRow,
            input: cash.input,
            sourceValue: nil,
            normalizedSnapshotFingerprint:
                cash.normalizedSnapshotFingerprint,
            duplicateDisposition: .unique
        )
        let preview = try store.previewCSVReconciliation(
            row: cashRow,
            fileFingerprint: fileFingerprint,
            mappingTemplateVersionID: nil,
            sourceLabel: "券商月结单",
            newCashAssetName: "证券账户现金"
        )

        #expect(await store.confirmManualCashReconciliation(preview))
        let saved = try #require(store.snapshot)
        #expect(saved.reconciliationHistory.records.count == 1)
        #expect(saved.securitiesReconciliationHistory == .empty)
        #expect(saved.portfolio.assets.sole?.category == .cash)
        #expect(saved.portfolio.assets.sole?.accountID == account.id)
    }

    @Test("Preview is hard-limited to ten thousand candidate rows")
    func limitsPreviewSize() throws {
        let account = try makeAccount()
        let header = "date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType\n"
        let row = "2026-01-02,Apple,XNAS,AAPL,XNAS:AAPL,USD,1,100,,,,position\n"
        let csv = header + String(repeating: row, count: 10_001)

        let preview = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "5", count: 64),
            account: account,
            mapping: .standard,
            assets: [],
            valuations: [],
            sourceLedgerRevision: 0
        )

        #expect(preview.positionRows.isEmpty)
        #expect(preview.globalErrors.count == 1)
        guard case .parseFailure = preview.globalErrors[0] else {
            Issue.record("Expected parser resource-limit failure")
            return
        }
    }

    @Test("The service fails closed outside one explicitly selected active securities account")
    func enforcesAccountScope() throws {
        let bank = try Account(
            name: "银行账户",
            type: .bank,
            baseCurrency: .usd,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
        let archived = try Account(
            name: "旧证券账户",
            type: .securities,
            baseCurrency: .usd,
            purpose: .investment,
            accessibility: .conditional,
            isArchived: true
        )
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Apple,XNAS,AAPL,XNAS:AAPL,USD,1,100,,,,position
        """
        for account in [bank, archived] {
            let preview = SecuritiesReconciliationCSVService().preview(
                csv: csv,
                fileFingerprint: String(repeating: "f", count: 64),
                account: account,
                mapping: .standard,
                assets: [],
                valuations: [],
                sourceLedgerRevision: 0
            )
            #expect(preview.globalErrors == [.invalidTargetAccount])
            #expect(preview.positionRows.isEmpty)
        }
    }

    @Test("Invalid and ambiguous rows do not block valid rows and remain honestly unresolved")
    @MainActor
    func confirmsPartialBatch() async throws {
        let account = try makeAccount()
        let existing = try makeAsset(
            name: "Apple",
            accountID: account.id,
            venue: .nasdaq,
            symbol: "AAPL",
            quantity: 1
        )
        let initial = try emptySnapshot(
            account: account,
            assets: [existing],
            revision: 2
        )
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: initial),
            clock: SecuritiesReconciliationFixedClock(date: importedAt)
        )
        await store.load()
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Apple,XNAS,AAPL,XNAS:AAPL,USD,1,100,,,,position
        2026-01-02,Apple Tech,,AAPL,,USD,1,100,,,,position
        2026-01-02,Broken,XNAS,BAD,XNAS:BAD,USD,1,not-a-number,,,,position
        """
        let preview = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "1", count: 64),
            account: account,
            mapping: .standard,
            assets: [existing],
            valuations: [],
            sourceLedgerRevision: 2
        )

        #expect(preview.positionRows.count == 2)
        #expect(preview.invalidRows.count == 1)
        let proposal = try preview.proposal(sourceLabel: "月结单")
        #expect(proposal.unresolvedRowCount == 1)
        #expect(await store.confirmSecuritiesReconciliation(proposal))
        let record = try #require(
            store.snapshot?.securitiesReconciliationHistory.records.sole
        )
        #expect(record.status == .partial)
        #expect(record.invalidRowCount == 1)
        #expect(record.unresolvedRowCount == 1)
        let workflow = try #require(
            store.snapshot?.reconciliationWorkflowHistory
                .firstEvent(for: record.id)
        )
        #expect(workflow.status == .partial)
        #expect(
            workflow.blockingScopes.contains {
                $0.kind == .invalidValue
                    && $0.itemCount == 1
            }
        )
        #expect(
            workflow.blockingScopes.contains {
                $0.kind == .ambiguousMatch
                    && $0.itemCount == 1
                    && $0.value
                        == (try? Money(100, currency: .usd))
            }
        )
    }

    @Test("A stale preview and repository failure both preserve the complete original batch")
    @MainActor
    func rollsBackOnConcurrencyAndSaveFailure() async throws {
        let account = try makeAccount()
        let initial = try emptySnapshot(account: account, revision: 3)
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Vanguard ETF,ARCX,VTI,ARCX:VTI,USD,3,900,,,,position
        """
        let preview = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "2", count: 64),
            account: account,
            mapping: .standard,
            assets: [],
            valuations: [],
            sourceLedgerRevision: 3
        )
        let row = try #require(preview.positionRows.sole)
        let proposal = try preview.proposal(resolutions: [
            row.sourceRow: .create(category: .fund, liquidity: .high)
        ])

        let staleStore = AppStore(
            repository: InMemoryLedgerRepository(snapshot: initial),
            clock: SecuritiesReconciliationFixedClock(date: importedAt)
        )
        await staleStore.load()
        let unrelated = try Asset(
            name: "Unrelated",
            category: .cash,
            market: .notApplicable,
            currency: .usd,
            liquidity: .high
        )
        await staleStore.addAsset(unrelated)
        let beforeStaleConfirm = staleStore.snapshot
        let staleResult = await staleStore
            .confirmSecuritiesReconciliation(proposal)
        #expect(!staleResult)
        #expect(staleStore.lastError == .staleSecuritiesReconciliationPreview(
            expected: 3,
            actual: 4
        ))
        #expect(staleStore.snapshot == beforeStaleConfirm)

        let failingRepository = SecuritiesFailingRepository(
            snapshot: initial
        )
        let failingStore = AppStore(
            repository: failingRepository,
            clock: SecuritiesReconciliationFixedClock(date: importedAt)
        )
        await failingStore.load()
        let failedResult = await failingStore
            .confirmSecuritiesReconciliation(proposal)
        #expect(!failedResult)
        #expect(failingStore.snapshot == initial)
        #expect(await failingRepository.persistedSnapshot() == initial)
    }

    @Test("History survives JSON, encrypted backup and CSV export and is searchable without entering cloud requests")
    @MainActor
    func preservesAuditAndPrivacyBoundaries() async throws {
        let account = try makeAccount()
        let initial = try emptySnapshot(account: account, revision: 0)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: initial),
            clock: SecuritiesReconciliationFixedClock(date: importedAt)
        )
        await store.load()
        let csv = """
        date,name,market,code,externalId,currency,quantity,currentValue,unitPrice,totalCost,unitCost,rowType
        2026-01-02,Private Security,ARCX,VTI,ARCX:VTI,USD,3,900,300,750,250,position
        """
        let preview = SecuritiesReconciliationCSVService().preview(
            csv: csv,
            fileFingerprint: String(repeating: "3", count: 64),
            account: account,
            mapping: .standard,
            assets: [],
            valuations: [],
            sourceLedgerRevision: 0
        )
        let row = try #require(preview.positionRows.sole)
        let proposal = try preview.proposal(
            resolutions: [
                row.sourceRow: .create(
                    category: .fund,
                    liquidity: .high
                )
            ],
            sourceLabel: "Private Broker"
        )
        #expect(
            await store.confirmSecuritiesReconciliation(
                proposal
            )
        )
        let saved = try #require(store.snapshot)
        let record = try #require(
            saved.securitiesReconciliationHistory.records.sole
        )
        let export = ReadableLedgerExportService()
        let json = try export.json(
            snapshot: saved,
            advisorReportHistory: [],
            exportedAt: importedAt
        )
        #expect(
            try export.decodeJSON(json).snapshot
                .securitiesReconciliationHistory == saved
                .securitiesReconciliationHistory
        )
        let csvData = try export.csv(snapshot: saved)
        let csvText = try #require(
            String(data: csvData, encoding: .utf8)
        )
        #expect(csvText.contains("securitiesReconciliation"))
        #expect(csvText.contains("securitiesPositionDecision"))
        #expect(
            WorkspaceSearch.results(
                query: "ARCX:VTI",
                in: saved
            ).securitiesReconciliationRecords == [record]
        )
        let backup = try PrismBackupService(
            iterations: 100_000
        ).seal(
            snapshot: saved,
            passphrase: "securities backup",
            exportedAt: importedAt
        )
        let restored = try PrismBackupService(
            iterations: 100_000
        ).open(
            backup,
            passphrase: "securities backup"
        )
        #expect(
            restored.snapshot.securitiesReconciliationHistory
                == saved.securitiesReconciliationHistory
        )

        let advisorInput =
            try DefaultAdvisorAnalysisInputBuilder().build(
                ledger: saved,
                generatedAt: importedAt,
                timeZone: TimeZone(
                    identifier: "Asia/Shanghai"
                )!
            )
        let bodies = try [
            OpenAIAdvisorRequestFactory().make(
                input: advisorInput,
                apiKey: "test"
            ).httpBody,
            DeepSeekAdvisorRequestFactory().make(
                input: advisorInput,
                apiKey: "test"
            ).httpBody,
        ].compactMap { $0 }.map {
            String(decoding: $0, as: UTF8.self).lowercased()
        }
        for body in bodies {
            for forbidden in [
                "private security",
                "private broker",
                "arcx:vti",
                record.id.uuidString.lowercased(),
                proposal.fileFingerprint,
                "securitiesreconciliationhistory",
            ] {
                #expect(!body.contains(forbidden))
            }
        }

        let encoded = try JSONEncoder().encode(saved)
        var legacy = try #require(
            JSONSerialization.jsonObject(with: encoded)
                as? [String: Any]
        )
        legacy.removeValue(
            forKey: "securitiesReconciliationHistory"
        )
        legacy.removeValue(
            forKey: "reconciliationWorkflowHistory"
        )
        let legacyData = try JSONSerialization.data(
            withJSONObject: legacy
        )
        #expect(
            try JSONDecoder().decode(
                LedgerSnapshot.self,
                from: legacyData
            ).securitiesReconciliationHistory == .empty
        )
    }

    private func makeAccount() throws -> Account {
        try Account(
            name: "投资账户",
            type: .securities,
            baseCurrency: .usd,
            purpose: .investment,
            accessibility: .conditional
        )
    }

    private func makeAsset(
        name: String,
        accountID: UUID,
        venue: TradingVenue,
        symbol: String,
        quantity: Decimal? = nil,
        cost: Decimal? = nil
    ) throws -> Asset {
        let instrument = try InstrumentIdentifier(venue: venue, symbol: symbol)
        return try Asset(
            name: name,
            category: .stock,
            market: instrument.market,
            currency: instrument.currency,
            liquidity: .high,
            instrumentIdentifier: instrument,
            quantity: quantity,
            costBasis: try cost.map { try Money($0, currency: instrument.currency) },
            accountID: accountID
        )
    }

    private func emptySnapshot(
        account: Account,
        assets: [Asset] = [],
        revision: Int
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: Date(
                    timeIntervalSince1970: 1_767_225_600
                )
            ),
            reportingCurrency: .usd,
            accounts: [account],
            revision: revision,
            updatedAt: Date(
                timeIntervalSince1970: 1_767_225_600
            )
        )
    }
}

private extension Collection {
    var sole: Element? { count == 1 ? first : nil }
}

private actor SecuritiesFailingRepository: LedgerRepository {
    private var snapshot: LedgerSnapshot

    init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
    }

    func load() async throws -> LedgerSnapshot { snapshot }

    func save(
        _ snapshot: LedgerSnapshot,
        expectedRevision: Int
    ) async throws {
        throw LedgerRepositoryError.saveFailed
    }

    func persistedSnapshot() -> LedgerSnapshot { snapshot }
}
