import Foundation
import Testing
@testable import Prism

@Suite("DashboardPresentationTests")
struct DashboardPresentationTests {
    private let date = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test("Empty ledger produces authoritative zeros without a fabricated change")
    func empty() throws {
        let dashboard = DashboardPresenter().present(try snapshot(), referenceDate: date)

        #expect(dashboard.assets.value == .complete(Money.zero(currency: .cny)))
        #expect(dashboard.liabilities.value == .complete(Money.zero(currency: .cny)))
        #expect(dashboard.netWorth == .available(Money.zero(currency: .cny)))
        #expect(dashboard.assets.activeAssetCount == 0)
        #expect(dashboard.liabilities.activeLiabilityCount == 0)
        #expect(dashboard.allocation == .available([]))
        #expect(dashboard.comparableChange == .unavailable(.noCompatibleBaseline))
        #expect(dashboard.isEmpty)
    }

    @Test("Normal snapshot calculates totals, counts and quality counts")
    func normal() throws {
        let account = try account(id: UUID(10), name: "主要账户")
        let cash = try asset(id: UUID(1), name: "现金", category: .cash, currency: .cny)
        let stock = try asset(id: UUID(2), name: "美股", category: .stock, currency: .usd, cost: 80)
        let archived = try asset(id: UUID(3), name: "归档", category: .bond, currency: .cny, archived: true)
        let card = try Liability(name: "信用卡", kind: .creditCard, balance: Money(300, currency: .cny), annualInterestRate: 0)
        let rate = try ExchangeRate(base: .usd, quote: .cny, rate: 7, asOf: date, source: "test")
        let dashboard = DashboardPresenter().present(try snapshot(
            assets: [cash, stock, archived],
            liabilities: [card],
            valuations: [valuation(cash, 1_000), valuation(stock, 100)],
            rates: [rate],
            accounts: [account]
        ), referenceDate: date)

        let expectedAssets = try Money(1_700, currency: .cny)
        let expectedLiabilities = try Money(300, currency: .cny)
        let expectedNetWorth = try Money(1_400, currency: .cny)
        #expect(dashboard.assets.value == .complete(expectedAssets))
        #expect(dashboard.liabilities.value == .complete(expectedLiabilities))
        #expect(dashboard.netWorth == .available(expectedNetWorth))
        #expect(dashboard.activeAccountCount == 1)
        #expect(dashboard.assets.activeAssetCount == 2)
        #expect(dashboard.liabilities.activeLiabilityCount == 1)
        #expect(dashboard.unassignedAssetCount == 2)
        #expect(dashboard.quality == .available(criticalCount: 0, warningCount: 0))
        #expect(dashboard.reviewDue.count == 2)
        let earliest = try #require(dashboard.reviewDue.earliest)
        #expect(
            DashboardReviewNavigation.target(for: earliest)
                == .account(account.id)
        )
    }

    @Test("Sparse ledger keeps a single unassigned asset authoritative")
    func sparse() throws {
        let cash = try asset(id: UUID(1), name: "备用金", category: .cash)
        let dashboard = DashboardPresenter().present(try snapshot(
            assets: [cash],
            valuations: [valuation(cash, 250)]
        ), referenceDate: date)
        let expected = try Money(250, currency: .cny)

        #expect(dashboard.assets.value == .complete(expected))
        #expect(dashboard.liabilities.value == .complete(Money.zero(currency: .cny)))
        #expect(dashboard.netWorth == .available(expected))
        #expect(dashboard.activeAccountCount == 0)
        #expect(dashboard.assets.activeAssetCount == 1)
        #expect(dashboard.unassignedAssetCount == 1)
        #expect(!dashboard.isEmpty)
    }

    @Test("Missing exchange rate degrades only the dependent summaries")
    func missingRate() throws {
        let stock = try asset(id: UUID(1), name: "美股", category: .stock, currency: .usd, cost: 50)
        let dashboard = DashboardPresenter().present(try snapshot(
            assets: [stock],
            valuations: [valuation(stock, 100)]
        ), referenceDate: date)

        #expect(dashboard.assets.value == .unavailable)
        #expect(dashboard.assets.missingExchangeRateAssetIDs == [stock.id])
        #expect(dashboard.liabilities.value == .complete(Money.zero(currency: .cny)))
        #expect(dashboard.netWorth == .unavailable(.assetCoverageIncomplete))
        #expect(dashboard.assets.activeAssetCount == 1)
        #expect(dashboard.unassignedAssetCount == 1)
    }

    @Test("Required-data gaps expose only explicitly covered asset value")
    func requiredDataGapsExposeCoveredValue() throws {
        let covered = try asset(id: UUID(1), name: "已覆盖现金", category: .cash)
        let missingValuation = try asset(id: UUID(2), name: "缺少估值", category: .fund)
        let missingRate = try asset(
            id: UUID(3),
            name: "缺少汇率",
            category: .stock,
            currency: .usd,
            cost: 40
        )
        let liability = try Liability(
            name: "信用卡",
            kind: .creditCard,
            balance: Money(30, currency: .cny),
            annualInterestRate: 0
        )

        let dashboard = DashboardPresenter().present(try snapshot(
            assets: [covered, missingValuation, missingRate],
            liabilities: [liability],
            valuations: [valuation(covered, 100), valuation(missingRate, 50)]
        ), referenceDate: date)
        let expectedCoveredAssets = try Money(100, currency: .cny)
        let expectedLiabilities = try Money(30, currency: .cny)

        #expect(dashboard.assets.value == .partial(expectedCoveredAssets))
        #expect(dashboard.assets.activeAssetCount == 3)
        #expect(dashboard.assets.includedAssetIDs == [covered.id])
        #expect(dashboard.assets.excludedAssetCount == 2)
        #expect(dashboard.assets.missingValuationAssetIDs == [missingValuation.id])
        #expect(dashboard.assets.missingExchangeRateAssetIDs == [missingRate.id])
        #expect(dashboard.liabilities.value == .complete(expectedLiabilities))
        #expect(dashboard.netWorth == .unavailable(.assetCoverageIncomplete))
        #expect(dashboard.comparableChange == .unavailable(.noCompatibleBaseline))
        #expect(dashboard.allocation == .unavailableDueToCoverage)
        #expect(dashboard.quality == .available(criticalCount: 2, warningCount: 1))
    }

    @Test("An existing baseline reports the current net-worth gap independently")
    func baselineWithCurrentNetWorthGap() throws {
        let baseline = try archivedReport(
            kind: .monthly,
            generatedAt: date.addingTimeInterval(-86_400),
            currency: .cny,
            assetValue: 100,
            idSuffix: 9
        )
        let history = try PeriodicReportHistory.empty.appending(baseline)
        let missing = try asset(id: UUID(1), name: "缺少估值", category: .fund)
        let dashboard = DashboardPresenter().present(try snapshot(
            assets: [missing],
            reportHistory: history,
            revision: 2
        ), referenceDate: date)

        #expect(dashboard.netWorth == .unavailable(.assetCoverageIncomplete))
        #expect(dashboard.comparableChange == .unavailable(.currentNetWorthUnavailable))
    }

    @Test("A liability rate gap preserves authoritative asset facts and counts")
    func liabilityGapIsIsolated() throws {
        let cash = try asset(id: UUID(1), name: "现金", category: .cash)
        let mortgage = try Liability(
            id: UUID(2),
            name: "外币贷款",
            kind: .mortgage,
            balance: Money(100, currency: .usd),
            annualInterestRate: 0
        )
        let dashboard = DashboardPresenter().present(try snapshot(
            assets: [cash],
            liabilities: [mortgage],
            valuations: [valuation(cash, 500)]
        ), referenceDate: date)
        let expectedAssets = try Money(500, currency: .cny)

        #expect(dashboard.assets.value == .complete(expectedAssets))
        #expect(dashboard.liabilities.value == .unavailable)
        #expect(dashboard.liabilities.missingExchangeRateLiabilityIDs == [mortgage.id])
        #expect(dashboard.netWorth == .unavailable(.liabilityCoverageIncomplete))
        #expect(dashboard.assets.activeAssetCount == 1)
        #expect(dashboard.liabilities.activeLiabilityCount == 1)
        #expect(dashboard.unassignedAssetCount == 1)
    }

    @Test("Allocation groups categories by converted value and sorts deterministically")
    func allocationOrdering() throws {
        let stock = try asset(id: UUID(1), name: "股票", category: .stock)
        let cash = try asset(id: UUID(2), name: "现金", category: .cash)
        let secondCash = try asset(id: UUID(3), name: "备用金", category: .cash)
        let bond = try asset(id: UUID(4), name: "债券", category: .bond)
        let dashboard = DashboardPresenter().present(try snapshot(
            assets: [stock, cash, secondCash, bond],
            valuations: [valuation(stock, 500), valuation(cash, 200), valuation(secondCash, 300), valuation(bond, 500)]
        ), referenceDate: date)

        let allocation = try #require(dashboard.allocation.availableValue)
        #expect(allocation.map(\.category) == [.bond, .cash, .stock])
        let expectedValue = try Money(500, currency: .cny)
        #expect(allocation.map(\.value) == [expectedValue, expectedValue, expectedValue])
    }

    @Test("Comparable change selects the latest compatible archived fact across restored revisions")
    func latestCompatibleBaseline() throws {
        let validBaselineDate = date.addingTimeInterval(-4 * 86_400)
        let valid = try archivedReport(
            kind: .quarterly,
            generatedAt: validBaselineDate,
            currency: .cny,
            assetValue: 900,
            idSuffix: 20
        )
        let missingNetWorth = try archivedReport(
            kind: .monthly,
            generatedAt: date.addingTimeInterval(-3 * 86_400),
            currency: .cny,
            assetValue: nil,
            idSuffix: 21
        )
        let wrongCurrency = try archivedReport(
            kind: .annual,
            generatedAt: date.addingTimeInterval(-2 * 86_400),
            currency: .usd,
            assetValue: 1_000,
            idSuffix: 22
        )
        let notEarlier = try archivedReport(
            kind: .monthly,
            generatedAt: date,
            currency: .cny,
            assetValue: 1_050,
            idSuffix: 23
        )
        let history = try [
            valid, missingNetWorth, wrongCurrency, notEarlier,
        ].reduce(
            PeriodicReportHistory.empty
        ) { try $0.appending($1) }
        let current = try asset(id: UUID(1), name: "当前现金", category: .cash)
        let dashboard = DashboardPresenter().present(try snapshot(
            assets: [current],
            valuations: [valuation(current, 1_200)],
            reportHistory: history,
            revision: 10
        ), referenceDate: date)

        guard case .available(let change) = dashboard.comparableChange else {
            Issue.record("Expected the latest compatible archived baseline")
            return
        }
        let expectedChange = try Money(300, currency: .cny)
        #expect(change.value == expectedChange)
        #expect(change.baselineReportID == valid.id)
        #expect(valid.sourceLedgerRevision > 10)
        #expect(change.baselineDate == validBaselineDate)
        #expect(change.periodStart == validBaselineDate)
        #expect(change.periodEnd == date)
    }

    @Test("Chinese currency formatter uses Foundation locale-aware formatting")
    func formatting() throws {
        let formatter = MoneyFormatter(locale: Locale(identifier: "zh_CN"))
        let money = try Money(12_345.6, currency: .cny)
        let text = formatter.string(from: money)

        #expect(text.contains("12,345.60"))
        #expect(text.contains("¥") || text.contains("CN¥") || text.contains("CNY"))
        #expect(formatter.accessibilityString(from: money).contains("人民币"))
    }

    @Test("Quality warnings use the injected reference date rather than snapshot update time")
    func injectedReferenceDateDetectsStaleValuation() throws {
        let fund = try asset(id: UUID(1), name: "基金", category: .fund, cost: 100)
        let dashboard = DashboardPresenter().present(
            try snapshot(assets: [fund], valuations: [valuation(fund, 100)]),
            referenceDate: date.addingTimeInterval(31 * 86_400)
        )

        #expect(dashboard.quality == .available(criticalCount: 0, warningCount: 1))
    }

    private func snapshot(
        assets: [Asset] = [], liabilities: [Liability] = [], valuations: [Valuation] = [],
        rates: [ExchangeRate] = [], accounts: [Account] = [],
        reportingCurrency: Currency = .cny,
        reportHistory: PeriodicReportHistory = .empty,
        revision: Int = 2,
        updatedAt: Date? = nil
    ) throws -> LedgerSnapshot {
        let updatedAt = updatedAt ?? date
        return try LedgerSnapshot(
            portfolio: Portfolio(assets: assets, liabilities: liabilities, valuations: valuations),
            exchangeRateBook: ExchangeRateBook(rates: rates, snapshotDate: updatedAt),
            reportingCurrency: reportingCurrency,
            reportHistory: reportHistory,
            accounts: accounts,
            revision: revision,
            updatedAt: updatedAt
        )
    }

    private func archivedReport(
        kind: PeriodicReportKind,
        generatedAt: Date,
        currency: Currency,
        assetValue: Decimal?,
        idSuffix: UInt8
    ) throws -> PeriodicReport {
        let cash = try asset(
            id: UUID(idSuffix),
            name: "归档现金 \(idSuffix)",
            category: .cash,
            currency: currency
        )
        let valuations = try assetValue.map {
            [try valuation(cash, $0, asOf: generatedAt)]
        } ?? []
        let ledger = try snapshot(
            assets: [cash],
            valuations: valuations,
            reportingCurrency: currency,
            revision: Int(idSuffix),
            updatedAt: generatedAt
        )
        return try PeriodicReportGenerator(timeZone: TimeZone(secondsFromGMT: 0)!).generate(
            kind: kind,
            ledger: ledger,
            generatedAt: generatedAt,
            baseline: nil
        )
    }

    private func account(id: UUID, name: String) throws -> Account {
        try Account(
            id: id,
            name: name,
            type: .bank,
            baseCurrency: .cny,
            purpose: .dailySpending,
            accessibility: .immediatelyAvailable
        )
    }

    private func asset(
        id: UUID, name: String, category: AssetCategory, currency: Currency = .cny,
        cost: Decimal? = nil, archived: Bool = false
    ) throws -> Asset {
        try Asset(
            id: id, name: name, category: category, market: .notApplicable, currency: currency,
            liquidity: .high, costBasis: try cost.map { try Money($0, currency: currency) }, isArchived: archived
        )
    }

    private func valuation(
        _ asset: Asset,
        _ amount: Decimal,
        asOf: Date? = nil
    ) throws -> Valuation {
        try Valuation(
            assetID: asset.id,
            value: Money(amount, currency: asset.currency),
            asOf: asOf ?? date,
            source: "test",
            method: .manual
        )
    }
}

private extension UUID {
    init(_ suffix: UInt8) {
        self.init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, suffix))
    }
}
