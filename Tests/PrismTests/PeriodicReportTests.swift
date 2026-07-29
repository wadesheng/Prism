import Foundation
import Testing
@testable import Prism

@Suite("Versioned periodic financial reports")
struct PeriodicReportTests {
    private let generatedAt = Date(timeIntervalSince1970: 1_783_756_800) // 2026-07-11 UTC

    @Test("Monthly, quarterly, and annual reports use exact calendar boundaries")
    func periodBoundaries() throws {
        let ledger = try reportLedger()
        let generator = PeriodicReportGenerator(timeZone: TimeZone(secondsFromGMT: 0)!)

        let monthly = try generator.generate(
            kind: .monthly,
            ledger: ledger,
            generatedAt: generatedAt,
            baseline: nil
        )
        let quarterly = try generator.generate(
            kind: .quarterly,
            ledger: ledger,
            generatedAt: generatedAt,
            baseline: nil
        )
        let annual = try generator.generate(
            kind: .annual,
            ledger: ledger,
            generatedAt: generatedAt,
            baseline: nil
        )

        #expect(monthly.period.start == (try FinancialDate(year: 2026, month: 7, day: 1)))
        #expect(quarterly.period.start == (try FinancialDate(year: 2026, month: 7, day: 1)))
        #expect(annual.period.start == (try FinancialDate(year: 2026, month: 1, day: 1)))
        #expect(monthly.period.end == (try FinancialDate(year: 2026, month: 7, day: 11)))
        #expect(monthly.id.contains("monthly:2026-07"))
        #expect(quarterly.id.contains("quarterly:2026-Q3"))
        #expect(annual.id.contains("annual:2026"))
    }

    @Test("A Shanghai report uses the same local date as its cash forecast")
    func shanghaiCashForecastDate() throws {
        let shanghai = try #require(
            TimeZone(
                identifier: "Asia/Shanghai"
            )
        )
        var calendar =
            Calendar(identifier: .gregorian)
        calendar.timeZone = shanghai
        let localOneAM = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 7,
                    day: 1,
                    hour: 1
                )
            )
        )
        let source = try reportLedger(
            referenceDate: localOneAM
        )
        let generatedForecast = try
            CashSafetyForecastEngine()
                .forecast(
                    ledger: source,
                    analysisDate:
                        FinancialDate(
                            year: 2026,
                            month: 7,
                            day: 1
                        ),
                    reportingCurrency:
                        .cny,
                    createdAt:
                        localOneAM,
                    timeZone:
                        shanghai
                )
        let forecast = try
            CashSafetyForecast(
                id: generatedForecast.id,
                baselineID:
                    generatedForecast.baselineID,
                sourceLedgerRevision:
                    generatedForecast
                        .sourceLedgerRevision,
                analysisDate:
                    generatedForecast.analysisDate,
                reportingCurrency:
                    generatedForecast
                        .reportingCurrency,
                createdAt:
                    generatedForecast.createdAt,
                eventVersionIDs:
                    generatedForecast
                        .eventVersionIDs,
                occurrenceIDs:
                    generatedForecast.occurrenceIDs,
                points: generatedForecast.points,
                accountForecasts:
                    generatedForecast
                        .accountForecasts,
                unassignedOccurrenceCount:
                    generatedForecast
                        .unassignedOccurrenceCount,
                unassignedNetLowerAmount:
                    generatedForecast
                        .unassignedNetLowerAmount,
                unassignedNetUpperAmount:
                    generatedForecast
                        .unassignedNetUpperAmount,
                gaps: []
            )
        let ledger = try replacingCashForecasts(
            in: source,
            with:
                CashSafetyForecastHistory(
                    forecasts: [forecast]
                )
        )

        let report = try
            PeriodicReportGenerator(
                timeZone: shanghai
            ).generate(
                kind: .monthly,
                ledger: ledger,
                generatedAt: localOneAM,
                baseline: nil
            )
        let julyFirst = try FinancialDate(
            year: 2026,
            month: 7,
            day: 1
        )

        #expect(
            report.period.start
                == julyFirst
        )
        #expect(
            report.cashSafetyFact?
                .forecastID == forecast.id
        )
        #expect(
            !report.dataGaps.contains(
                .cashSafetyForecastMissing
            )
        )
    }

    @Test("Reports capture compact evidence and never invent a missing baseline")
    func compactEvidence() throws {
        let ledger = try reportLedger()
        let report = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .quarterly,
            ledger: ledger,
            generatedAt: generatedAt,
            baseline: nil
        )

        #expect(report.snapshot.netWorth == (try Money(95_000, currency: .cny)))
        #expect(report.snapshot.netCashFlow == (try Money(8_000, currency: .cny)))
        #expect(report.snapshot.emergencyFundMonths == Decimal(1))
        #expect(report.snapshot.goals.count == 1)
        #expect(report.snapshot.allocations.count == AssetCategory.allCases.count)
        #expect(
            report.snapshot.riskProfile?.riskProfileID
                == ledger.analysisInputState.riskProfileVersion?.id
        )
        #expect(report.comparison == nil)
        #expect(report.dataGaps.contains(.baselineMissing))
        #expect(report.dataGaps.contains(.planExecutionEvidenceMissing))
        #expect(report.status == .partial)

        let encoded = try JSONEncoder().encode(report)
        #expect(encoded.count < 128_000)
        #expect(try JSONDecoder().decode(PeriodicReport.self, from: encoded) == report)
    }

    @Test("Comparison uses only archived facts and keeps causal attribution unavailable")
    func archivedComparison() throws {
        let generator = PeriodicReportGenerator(timeZone: TimeZone(secondsFromGMT: 0)!)
        let baseline = try generator.generate(
            kind: .monthly,
            ledger: reportLedger(cashValue: 10_000, goalPrepared: 20_000),
            generatedAt: generatedAt,
            baseline: nil
        )
        let current = try generator.generate(
            kind: .monthly,
            ledger: reportLedger(cashValue: 15_000, goalPrepared: 25_000, revision: 2),
            generatedAt:
                generatedAt.addingTimeInterval(
                    31 * 86_400
                ),
            baseline: baseline
        )

        #expect(current.comparison?.baselineReportID == baseline.id)
        #expect(current.comparison?.netWorthChange == (try Money(5_000, currency: .cny)))
        #expect(current.comparison?.goalPreparedChanges.first?.change == (try Money(5_000, currency: .cny)))
        #expect(current.dataGaps.contains(.changeAttributionUnavailable))
        #expect(!current.dataGaps.contains(.baselineMissing))
    }

    @Test("Baselines must use the same currency and strictly precede the report")
    func baselineCompatibility() throws {
        let generator = PeriodicReportGenerator(timeZone: TimeZone(secondsFromGMT: 0)!)
        let baseline = try generator.generate(
            kind: .monthly,
            ledger: reportLedger(revision: 0),
            generatedAt: generatedAt,
            baseline: nil
        )
        let usdLedger = try reportLedger(revision: 1, reportingCurrency: .usd)

        do {
            _ = try generator.generate(
                kind: .monthly,
                ledger: usdLedger,
                generatedAt: generatedAt.addingTimeInterval(1),
                baseline: baseline
            )
            Issue.record("A baseline in another reporting currency was accepted.")
        } catch {
            #expect(error is PeriodicReportError)
        }
        do {
            _ = try generator.generate(
                kind: .monthly,
                ledger: reportLedger(revision: 1),
                generatedAt: generatedAt,
                baseline: baseline
            )
            Issue.record("A baseline at the same instant was accepted.")
        } catch {
            #expect(error is PeriodicReportError)
        }
    }

    @Test("History evicts the oldest report, rejects duplicates, and old ledgers decode empty")
    func historyAndLegacy() throws {
        let generator = PeriodicReportGenerator(timeZone: TimeZone(secondsFromGMT: 0)!)
        var history = PeriodicReportHistory.empty
        for revision in 0...PeriodicReportHistory.maximumReportCount {
            let report = try generator.generate(
                kind: .monthly,
                ledger: reportLedger(revision: revision),
                generatedAt: generatedAt.addingTimeInterval(TimeInterval(revision)),
                baseline: nil
            )
            history = try history.appending(report)
        }
        #expect(history.reports.count == PeriodicReportHistory.maximumReportCount)
        #expect(history.reports.first?.sourceLedgerRevision == 1)
        #expect(throws: PeriodicReportHistoryError.duplicateReportID) {
            try history.appending(try #require(history.reports.last))
        }

        let ledger = try reportLedger()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = try encoder.encode(ledger)
        var legacyText = try #require(String(data: encoded, encoding: .utf8))
        legacyText = legacyText.replacingOccurrences(
            of: "\"reportHistory\":{\"reports\":[]},",
            with: ""
        )
        legacyText = legacyText.replacingOccurrences(
            of: ",\"reportHistory\":{\"reports\":[]}",
            with: ""
        )
        let legacy = Data(legacyText.utf8)
        #expect(legacy != encoded)
        #expect(try JSONDecoder().decode(LedgerSnapshot.self, from: legacy).reportHistory == .empty)
    }

    @Test("AppStore archives one report in one CAS revision and skips unchanged facts")
    @MainActor
    func appStorePersistence() async throws {
        let repository = PeriodicReportRecordingRepository(snapshot: try reportLedger(revision: 0))
        let store = AppStore(
            repository: repository,
            clock: PeriodicReportFixedClock(value: generatedAt)
        )
        await store.load()

        #expect(await store.generatePeriodicReport(kind: .monthly, at: generatedAt))
        #expect(store.snapshot?.revision == 1)
        #expect(store.snapshot?.reportHistory.reports.count == 1)
        #expect(await repository.saveCount == 1)

        #expect(await store.generatePeriodicReport(kind: .monthly, at: generatedAt))
        #expect(store.snapshot?.revision == 1)
        #expect(await repository.saveCount == 1)
    }

    @Test("Same-period deduplication includes intrinsic data gaps")
    @MainActor
    func evidenceAwareDeduplication() async throws {
        let ledger = try reportLedger(revision: 0)
        let generated = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .monthly,
            ledger: ledger,
            generatedAt: generatedAt,
            baseline: nil
        )
        let staleArchive = try PeriodicReport(
            id: generated.id,
            kind: generated.kind,
            period: generated.period,
            generatedAt: generated.generatedAt,
            sourceLedgerRevision: generated.sourceLedgerRevision,
            reportingCurrency: generated.reportingCurrency,
            snapshot: generated.snapshot,
            comparison: nil,
            dataGaps: [.baselineMissing, .staleData],
            status: .partial
        )
        let source = try reportLedger(
            revision: 0,
            reportHistory: PeriodicReportHistory(reports: [staleArchive])
        )
        let repository = PeriodicReportRecordingRepository(snapshot: source)
        let store = AppStore(
            repository: repository,
            clock: PeriodicReportFixedClock(value: generatedAt.addingTimeInterval(1))
        )
        await store.load()

        #expect(await store.generatePeriodicReport(
            kind: .monthly,
            at: generatedAt.addingTimeInterval(1),
            timeZone: TimeZone(secondsFromGMT: 0)!
        ))
        #expect(store.snapshot?.reportHistory.reports.count == 2)
        #expect(await repository.saveCount == 1)
    }

    @Test("A reporting-currency change starts a new honest comparison baseline")
    @MainActor
    func reportingCurrencyChange() async throws {
        let generator = PeriodicReportGenerator(timeZone: TimeZone(secondsFromGMT: 0)!)
        let cnyLedger = try reportLedger(revision: 0)
        let cnyBaseline = try generator.generate(
            kind: .monthly,
            ledger: cnyLedger,
            generatedAt: generatedAt,
            baseline: nil
        )
        let history = try PeriodicReportHistory.empty.appending(cnyBaseline)
        let usdLedger = try reportLedger(
            revision: 1,
            reportHistory: history,
            reportingCurrency: .usd
        )
        let repository = PeriodicReportRecordingRepository(snapshot: usdLedger)
        let store = AppStore(
            repository: repository,
            clock: PeriodicReportFixedClock(value: generatedAt.addingTimeInterval(1))
        )
        await store.load()

        #expect(await store.generatePeriodicReport(
            kind: .monthly,
            at: generatedAt.addingTimeInterval(1),
            timeZone: TimeZone(secondsFromGMT: 0)!
        ))
        let report = try #require(store.snapshot?.reportHistory.reports.last)
        #expect(report.reportingCurrency == .usd)
        #expect(report.comparison == nil)
        #expect(report.dataGaps.contains(.baselineMissing))
    }

    @Test("Readable Markdown export contains report evidence and explicit limitations")
    func markdownExport() throws {
        let report = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .annual,
            ledger: reportLedger(),
            generatedAt: generatedAt,
            baseline: nil
        )

        let data = try PeriodicReportMarkdownExporter().export(report)
        let text = try #require(String(data: data, encoding: .utf8))

        #expect(text.contains("# Prism 年度回顾"))
        #expect(text.contains("净资产"))
        #expect(text.contains("数据缺口"))
        #expect(text.contains("不代表交易建议"))
        #expect(text.contains("未加密"))
        #expect(text.contains(PeriodicReport.formulaVersion))
        #expect(!text.contains("API Key"))
        #expect(!text.contains("Application Support"))
        #expect(data.count < 1_000_000)
    }

    @Test("Tampered formula and derived status are rejected during decoding")
    func tamperResistance() throws {
        let report = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .monthly,
            ledger: reportLedger(),
            generatedAt: generatedAt,
            baseline: nil
        )
        let encoded = try JSONEncoder().encode(report)
        let object = try #require(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )

        var changedFormula = object
        changedFormula["formulaVersion"] = "periodic-report-v0"
        let formulaData = try JSONSerialization.data(withJSONObject: changedFormula)
        #expect(throws: PeriodicReportError.invalidFormulaVersion) {
            try JSONDecoder().decode(PeriodicReport.self, from: formulaData)
        }

        var changedStatus = object
        changedStatus["status"] = PeriodicReportStatus.complete.rawValue
        let statusData = try JSONSerialization.data(withJSONObject: changedStatus)
        #expect(throws: PeriodicReportError.invalidCollection) {
            try JSONDecoder().decode(PeriodicReport.self, from: statusData)
        }

        let baseline = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .monthly,
            ledger: reportLedger(revision: 0),
            generatedAt: generatedAt,
            baseline: nil
        )
        let compared = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .monthly,
            ledger: reportLedger(revision: 1),
            generatedAt:
                generatedAt.addingTimeInterval(
                    31 * 86_400
                ),
            baseline: baseline
        )
        let comparedData = try JSONEncoder().encode(compared)
        var crossKind = try #require(
            JSONSerialization.jsonObject(with: comparedData) as? [String: Any]
        )
        var comparison = try #require(crossKind["comparison"] as? [String: Any])
        comparison["baselineReportID"] = "annual:2026:r0:t0"
        crossKind["comparison"] = comparison
        let crossKindData = try JSONSerialization.data(withJSONObject: crossKind)
        #expect(throws: PeriodicReportError.invalidCollection) {
            try JSONDecoder().decode(PeriodicReport.self, from: crossKindData)
        }

        var impossibleTotals = object
        var snapshot = try #require(impossibleTotals["snapshot"] as? [String: Any])
        var netWorth = try #require(snapshot["netWorth"] as? [String: Any])
        netWorth["amount"] = 123
        snapshot["netWorth"] = netWorth
        impossibleTotals["snapshot"] = snapshot
        #expect(throws: PeriodicReportError.invalidCollection) {
            try JSONDecoder().decode(
                PeriodicReport.self,
                from: JSONSerialization.data(withJSONObject: impossibleTotals)
            )
        }

        var invalidGoal = object
        var goalSnapshot = try #require(invalidGoal["snapshot"] as? [String: Any])
        var goals = try #require(goalSnapshot["goals"] as? [[String: Any]])
        var prepared = try #require(goals[0]["preparedAmount"] as? [String: Any])
        prepared["amount"] = -1
        goals[0]["preparedAmount"] = prepared
        goalSnapshot["goals"] = goals
        invalidGoal["snapshot"] = goalSnapshot
        #expect(throws: PeriodicReportError.invalidCollection) {
            try JSONDecoder().decode(
                PeriodicReport.self,
                from: JSONSerialization.data(withJSONObject: invalidGoal)
            )
        }

        var invalidAllocation = object
        var allocationSnapshot = try #require(
            invalidAllocation["snapshot"] as? [String: Any]
        )
        var allocations = try #require(
            allocationSnapshot["allocations"] as? [[String: Any]]
        )
        allocations[0]["currentWeight"] = 2
        allocationSnapshot["allocations"] = allocations
        invalidAllocation["snapshot"] = allocationSnapshot
        #expect(throws: PeriodicReportError.invalidCollection) {
            try JSONDecoder().decode(
                PeriodicReport.self,
                from: JSONSerialization.data(withJSONObject: invalidAllocation)
            )
        }

        var forgedAllocationStatus = object
        var statusSnapshot = try #require(
            forgedAllocationStatus["snapshot"] as? [String: Any]
        )
        var statusAllocations = try #require(
            statusSnapshot["allocations"] as? [[String: Any]]
        )
        statusAllocations[0]["status"] = AllocationRangeStatus.aboveMaximum.rawValue
        statusSnapshot["allocations"] = statusAllocations
        forgedAllocationStatus["snapshot"] = statusSnapshot
        #expect(throws: PeriodicReportError.invalidCollection) {
            try JSONDecoder().decode(
                PeriodicReport.self,
                from: JSONSerialization.data(withJSONObject: forgedAllocationStatus)
            )
        }

        var forgedAdjustment = object
        var adjustmentSnapshot = try #require(
            forgedAdjustment["snapshot"] as? [String: Any]
        )
        var adjustmentAllocations = try #require(
            adjustmentSnapshot["allocations"] as? [[String: Any]]
        )
        var adjustment = try #require(
            adjustmentAllocations[0]["adjustmentToTarget"] as? [String: Any]
        )
        adjustment["amount"] = 999
        adjustmentAllocations[0]["adjustmentToTarget"] = adjustment
        adjustmentSnapshot["allocations"] = adjustmentAllocations
        forgedAdjustment["snapshot"] = adjustmentSnapshot
        #expect(throws: PeriodicReportError.invalidCollection) {
            try JSONDecoder().decode(
                PeriodicReport.self,
                from: JSONSerialization.data(withJSONObject: forgedAdjustment)
            )
        }

        let comparisonHistory = try PeriodicReportHistory(reports: [baseline, compared])
        let historyData = try JSONEncoder().encode(comparisonHistory)
        var historyObject = try #require(
            JSONSerialization.jsonObject(with: historyData) as? [String: Any]
        )
        var reports = try #require(historyObject["reports"] as? [[String: Any]])
        var storedComparison = try #require(reports[1]["comparison"] as? [String: Any])
        var storedChange = try #require(
            storedComparison["netWorthChange"] as? [String: Any]
        )
        storedChange["amount"] = 999
        storedComparison["netWorthChange"] = storedChange
        reports[1]["comparison"] = storedComparison
        historyObject["reports"] = reports
        #expect(throws: PeriodicReportError.invalidCollection) {
            try JSONDecoder().decode(
                PeriodicReportHistory.self,
                from: JSONSerialization.data(withJSONObject: historyObject)
            )
        }

        var missingBaselineHistory = try #require(
            JSONSerialization.jsonObject(with: historyData) as? [String: Any]
        )
        var missingReports = try #require(
            missingBaselineHistory["reports"] as? [[String: Any]]
        )
        var missingComparison = try #require(
            missingReports[1]["comparison"] as? [String: Any]
        )
        missingComparison["baselineReportID"] = "monthly:forged"
        missingReports[1]["comparison"] = missingComparison
        missingBaselineHistory["reports"] = missingReports
        #expect(throws: PeriodicReportError.invalidCollection) {
            try JSONDecoder().decode(
                PeriodicReportHistory.self,
                from: JSONSerialization.data(withJSONObject: missingBaselineHistory)
            )
        }

        let samePeriodCompared =
            try PeriodicReport(
                id: compared.id,
                kind: compared.kind,
                period: baseline.period,
                generatedAt:
                    compared.generatedAt,
                sourceLedgerRevision:
                    compared
                        .sourceLedgerRevision,
                reportingCurrency:
                    compared.reportingCurrency,
                monthEndBaselineID:
                    compared.monthEndBaselineID,
                cashSafetyFact:
                    compared.cashSafetyFact,
                longTermFact:
                    compared.longTermFact,
                snapshot: compared.snapshot,
                comparison:
                    compared.comparison,
                dataGaps: compared.dataGaps,
                status: compared.status
            )
        #expect(
            throws:
                PeriodicReportError
                    .invalidCollection
        ) {
            try PeriodicReportHistory(
                reports: [
                    baseline,
                    samePeriodCompared,
                ]
            )
        }
        var samePeriodHistory = try #require(
            JSONSerialization
                .jsonObject(with: historyData)
                as? [String: Any]
        )
        var samePeriodReports = try #require(
            samePeriodHistory["reports"]
                as? [[String: Any]]
        )
        samePeriodReports[1]["period"] =
            samePeriodReports[0]["period"]
        samePeriodHistory["reports"] =
            samePeriodReports
        #expect(
            throws:
                PeriodicReportError
                    .invalidCollection
        ) {
            try JSONDecoder().decode(
                PeriodicReportHistory.self,
                from:
                    JSONSerialization.data(
                        withJSONObject:
                            samePeriodHistory
                    )
            )
        }
    }

    @Test("Archived reports survive encrypted backup, readable export, and restore")
    @MainActor
    func portableArchiveRoundTrip() async throws {
        let source = try reportLedger()
        let report = try PeriodicReportGenerator(
            timeZone: TimeZone(secondsFromGMT: 0)!
        ).generate(
            kind: .annual,
            ledger: source,
            generatedAt: generatedAt,
            baseline: nil
        )
        let history = try PeriodicReportHistory.empty.appending(report)
        let archived = try reportLedger(reportHistory: history)

        let backup = PrismBackupService(iterations: 100_000)
        let encrypted = try backup.seal(
            snapshot: archived,
            passphrase: "correct horse battery staple",
            exportedAt: generatedAt
        )
        #expect(
            try backup.open(
                encrypted,
                passphrase: "correct horse battery staple"
            ).snapshot.reportHistory == history
        )

        let readable = ReadableLedgerExportService()
        let json = try readable.json(
            snapshot: archived,
            advisorReportHistory: [],
            exportedAt: generatedAt
        )
        #expect(try readable.decodeJSON(json).snapshot.reportHistory == history)
        let csv = try readable.csv(snapshot: archived)
        let records = try CSVParser().parse(try #require(String(data: csv, encoding: .utf8)))
        let details = try #require(records.last?.fields.last).data(using: .utf8)
        #expect(try readable.decodeSnapshotJSON(try #require(details)).reportHistory == history)

        let repository = PeriodicReportRecordingRepository(
            snapshot: try reportLedger(revision: 10)
        )
        let store = AppStore(
            repository: repository,
            clock: PeriodicReportFixedClock(value: generatedAt)
        )
        await store.load()
        #expect(await store.restoreLedger(from: archived))
        #expect(store.snapshot?.reportHistory == history)
        #expect(store.snapshot?.revision == 11)
    }

    private func reportLedger(
        cashValue: Decimal = 10_000,
        goalPrepared: Decimal = 20_000,
        revision: Int = 1,
        reportHistory: PeriodicReportHistory = .empty,
        reportingCurrency: Currency = .cny,
        referenceDate: Date? = nil
    ) throws -> LedgerSnapshot {
        let referenceDate =
            referenceDate ?? generatedAt
        let cash = try Asset(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000001")!,
            name: "现金",
            category: .cash,
            market: .notApplicable,
            currency: .cny,
            liquidity: .high
        )
        let stock = try Asset(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000002")!,
            name: "权益",
            category: .stock,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .low
        )
        let valuations = try [
            Valuation(
                assetID: cash.id,
                value: Money(cashValue, currency: .cny),
                asOf: referenceDate.addingTimeInterval(-60),
                source: "手动",
                method: .manual
            ),
            Valuation(
                assetID: stock.id,
                value: Money(90_000, currency: .cny),
                asOf: referenceDate.addingTimeInterval(-60),
                source: "手动",
                method: .manual
            )
        ]
        let liability = try Liability(
            name: "负债",
            kind: .consumerLoan,
            balance: Money(5_000, currency: .cny),
            annualInterestRate: Decimal(string: "0.05")!
        )
        let zero = try Money(0, currency: .cny)
        let cashFlow = try CashFlowProfile(
            currency: .cny,
            stableMonthlyIncome: Money(20_000, currency: .cny),
            variableMonthlyIncome: zero,
            necessaryFixedMonthlyExpenses: Money(10_000, currency: .cny),
            discretionaryFixedMonthlyExpenses: Money(2_000, currency: .cny),
            necessaryVariableMonthlyExpenses: zero,
            discretionaryVariableMonthlyExpenses: zero,
            monthlyDebtPayments: zero,
            asOf: referenceDate.addingTimeInterval(-60)
        )
        let goal = try FinancialGoal(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000003")!,
            name: "旅行",
            kind: .majorPurchase,
            targetAmount: Money(50_000, currency: .cny),
            preparedAmount: Money(goalPrepared, currency: .cny),
            targetDate: FinancialDate(year: 2026, month: 12, day: 31),
            priority: .medium,
            acceptableDelayDays: 0
        )
        let risk = try RiskProfileVersion(
            id: UUID(uuidString: "10000000-0000-0000-0000-000000000004")!,
            questionnaireVersion: "beta-v1",
            effectiveAt: referenceDate.addingTimeInterval(-86_400),
            riskCapacityScore: 60,
            riskWillingnessScore: 55,
            investmentHorizonYears: 10,
            liquidityNeedScore: 40,
            maximumAcceptableDrawdown: Decimal(string: "0.2")!
        )
        let policy = try AllocationPolicy(
            effectiveAt: referenceDate.addingTimeInterval(-86_400),
            ranges: [
                CategoryAllocationRange(
                    category: .cash,
                    minimumWeight: Decimal(string: "0.1")!,
                    targetWeight: Decimal(string: "0.2")!,
                    maximumWeight: Decimal(string: "0.3")!
                ),
                CategoryAllocationRange(
                    category: .stock,
                    minimumWeight: Decimal(string: "0.7")!,
                    targetWeight: Decimal(string: "0.8")!,
                    maximumWeight: Decimal(string: "0.9")!
                )
            ],
            basedOnRiskProfileVersion: risk
        )
        let state = try AnalysisInputState(
            cashFlowProfile: cashFlow,
            goals: [goal],
            allocationPolicy: policy,
            riskProfileVersion: risk
        )
        return try LedgerSnapshot(
            portfolio: Portfolio(
                assets: [cash, stock],
                liabilities: [liability],
                valuations: valuations
            ),
            exchangeRateBook: ExchangeRateBook(
                rates: [],
                snapshotDate: referenceDate
            ),
            reportingCurrency: reportingCurrency,
            analysisInputState: state,
            reportHistory: reportHistory,
            revision: revision,
            updatedAt: referenceDate.addingTimeInterval(-30)
        )
    }

    private func replacingCashForecasts(
        in source: LedgerSnapshot,
        with history: CashSafetyForecastHistory
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: source.portfolio,
            exchangeRateBook:
                source.exchangeRateBook,
            reportingCurrency:
                source.reportingCurrency,
            analysisInputState:
                source.analysisInputState,
            importHistory: source.importHistory,
            reportHistory: source.reportHistory,
            actionPlanHistory:
                source.actionPlanHistory,
            reconciliationHistory:
                source.reconciliationHistory,
            reconciliationMappingTemplateHistory:
                source
                    .reconciliationMappingTemplateHistory,
            liabilityBalanceHistory:
                source.liabilityBalanceHistory,
            securitiesReconciliationHistory:
                source
                    .securitiesReconciliationHistory,
            reviewCadenceHistory:
                source.reviewCadenceHistory,
            positionReconciliationAdjustmentHistory:
                source
                    .positionReconciliationAdjustmentHistory,
            reconciliationWorkflowHistory:
                source
                    .reconciliationWorkflowHistory,
            monthEndBaselineHistory:
                source.monthEndBaselineHistory,
            expectedCashEventHistory:
                source.expectedCashEventHistory,
            expectedCashOccurrenceHistory:
                source
                    .expectedCashOccurrenceHistory,
            cashSafetyForecastHistory:
                history,
            longTermWealthHistory:
                source.longTermWealthHistory,
            financialReviewSessionHistory:
                source
                    .financialReviewSessionHistory,
            onboardingProgress:
                source.onboardingProgress,
            institutions: source.institutions,
            accounts: source.accounts,
            transfers: source.transfers,
            referencedInstitutionIDs:
                source.referencedInstitutionIDs,
            referencedAccountIDs:
                source.referencedAccountIDs,
            revision: source.revision + 1,
            updatedAt: max(
                source.updatedAt,
                history.forecasts
                    .last?.createdAt
                    ?? source.updatedAt
            ),
            restoredHistorySourceRevisionCeiling:
                source
                    .restoredHistorySourceRevisionCeiling,
            restoredHistorySourceUpdatedAt:
                source
                    .restoredHistorySourceUpdatedAt
        )
    }
}

private struct PeriodicReportFixedClock: AppClock {
    let value: Date
    func now() -> Date { value }
}

private actor PeriodicReportRecordingRepository: LedgerRepository {
    private var snapshot: LedgerSnapshot
    private(set) var saveCount = 0

    init(snapshot: LedgerSnapshot) { self.snapshot = snapshot }

    func load() -> LedgerSnapshot { snapshot }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) throws {
        guard self.snapshot.revision == expectedRevision else {
            throw LedgerRepositoryError.staleRevision(
                current: self.snapshot.revision,
                attempted: expectedRevision
            )
        }
        self.snapshot = snapshot
        saveCount += 1
    }
}
