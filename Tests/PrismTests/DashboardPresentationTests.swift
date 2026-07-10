import Foundation
import Testing
@testable import Prism

@Suite("DashboardPresentationTests")
struct DashboardPresentationTests {
    private let date = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test("Empty ledger produces an available zero presentation")
    func empty() throws {
        let presentation = DashboardPresenter().present(try snapshot(), referenceDate: date)

        guard case .available(let dashboard) = presentation else {
            Issue.record("Expected an available empty dashboard")
            return
        }
        #expect(dashboard.totalAssets == Money.zero(currency: .cny))
        #expect(dashboard.totalLiabilities == Money.zero(currency: .cny))
        #expect(dashboard.netWorth == Money.zero(currency: .cny))
        #expect(dashboard.activeAssetCount == 0)
        #expect(dashboard.activeLiabilityCount == 0)
        #expect(dashboard.allocation.isEmpty)
        #expect(dashboard.emptyMessage == "还没有资产或负债记录")
    }

    @Test("Normal snapshot calculates totals, counts and quality counts")
    func normal() throws {
        let cash = try asset(id: UUID(1), name: "现金", category: .cash, currency: .cny)
        let stock = try asset(id: UUID(2), name: "美股", category: .stock, currency: .usd, cost: 80)
        let archived = try asset(id: UUID(3), name: "归档", category: .bond, currency: .cny, archived: true)
        let card = try Liability(name: "信用卡", kind: .creditCard, balance: Money(300, currency: .cny), annualInterestRate: 0)
        let rate = try ExchangeRate(base: .usd, quote: .cny, rate: 7, asOf: date, source: "test")
        let presentation = DashboardPresenter().present(try snapshot(
            assets: [cash, stock, archived],
            liabilities: [card],
            valuations: [valuation(cash, 1_000), valuation(stock, 100)],
            rates: [rate]
        ), referenceDate: date)

        let dashboard = try #require(presentation.availableValue)
        let expectedAssets = try Money(1_700, currency: .cny)
        let expectedLiabilities = try Money(300, currency: .cny)
        let expectedNetWorth = try Money(1_400, currency: .cny)
        #expect(dashboard.totalAssets == expectedAssets)
        #expect(dashboard.totalLiabilities == expectedLiabilities)
        #expect(dashboard.netWorth == expectedNetWorth)
        #expect(dashboard.activeAssetCount == 2)
        #expect(dashboard.activeLiabilityCount == 1)
        #expect(dashboard.qualityCriticalCount == 0)
        #expect(dashboard.qualityWarningCount == 0)
    }

    @Test("Missing exchange rate returns explicit unavailable state")
    func missingRate() throws {
        let stock = try asset(id: UUID(1), name: "美股", category: .stock, currency: .usd, cost: 50)
        let presentation = DashboardPresenter().present(try snapshot(
            assets: [stock],
            valuations: [valuation(stock, 100)]
        ), referenceDate: date)

        guard case .unavailable(let reason) = presentation else {
            Issue.record("Expected unavailable, not a fabricated zero")
            return
        }
        #expect(reason == .missingExchangeRate)
    }

    @Test("Allocation groups categories by converted value and sorts deterministically")
    func allocationOrdering() throws {
        let stock = try asset(id: UUID(1), name: "股票", category: .stock)
        let cash = try asset(id: UUID(2), name: "现金", category: .cash)
        let secondCash = try asset(id: UUID(3), name: "备用金", category: .cash)
        let bond = try asset(id: UUID(4), name: "债券", category: .bond)
        let dashboard = try #require(DashboardPresenter().present(try snapshot(
            assets: [stock, cash, secondCash, bond],
            valuations: [valuation(stock, 500), valuation(cash, 200), valuation(secondCash, 300), valuation(bond, 500)]
        ), referenceDate: date).availableValue)

        #expect(dashboard.allocation.map(\.category) == [.bond, .cash, .stock])
        let expectedValue = try Money(500, currency: .cny)
        #expect(dashboard.allocation.map(\.value) == [expectedValue, expectedValue, expectedValue])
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
        let dashboard = try #require(DashboardPresenter().present(
            try snapshot(assets: [fund], valuations: [valuation(fund, 100)]),
            referenceDate: date.addingTimeInterval(31 * 86_400)
        ).availableValue)

        #expect(dashboard.qualityWarningCount == 1)
    }

    private func snapshot(
        assets: [Asset] = [], liabilities: [Liability] = [], valuations: [Valuation] = [], rates: [ExchangeRate] = []
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: assets, liabilities: liabilities, valuations: valuations),
            exchangeRateBook: ExchangeRateBook(rates: rates, snapshotDate: date),
            reportingCurrency: .cny,
            revision: 2,
            updatedAt: date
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

    private func valuation(_ asset: Asset, _ amount: Decimal) throws -> Valuation {
        try Valuation(assetID: asset.id, value: Money(amount, currency: asset.currency), asOf: date, source: "test", method: .manual)
    }
}

private extension UUID {
    init(_ suffix: UInt8) {
        self.init(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, suffix))
    }
}
