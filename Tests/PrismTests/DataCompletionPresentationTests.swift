import Foundation
import Testing
@testable import Prism

@Suite("Data completion presentation")
struct DataCompletionPresentationTests {
    private let referenceDate = Date(
        timeIntervalSince1970: 1_767_225_600
    )

    @Test("Missing cash flow exposes an actionable gap and unavailable health")
    func missingCashFlowGap() throws {
        let ledger = try ledger(cashFlow: nil)
        let items = DataCompletionPresenter().items(
            for: ledger,
            referenceDate: referenceDate
        )
        let item = try #require(items.first)

        #expect(items.count { $0.id == "cashFlow" } == 1)
        #expect(item.id == "cashFlow")
        #expect(item.status == .needsData)
        #expect(item.title == "补充月度现金流")
        #expect(item.missingFields == [
            "月收入",
            "必要支出",
            "月度偿债额（没有债务时填 0）",
        ])
        #expect(item.affectedResults == [
            "应急金月数", "偿债压力", "储蓄率",
        ])
        #expect(item.actionTitle == "补充现金流")
        #expect(item.destination == .cashFlow)
        #expect(item.requirement == .blocking)
        #expect(item.urgency == .critical)
        #expect(!item.completionCondition.isEmpty)

        let presentation = AnalysisPresenter().present(
            try AnalysisPipeline().run(
                ledger: ledger,
                referenceDate: referenceDate,
                staleAfterDays: 30,
                evidence: .empty
            )
        )
        #expect(presentation.healthMetrics.isEmpty)
    }

    @Test("Saving complete cash flow removes its gap and restores health metrics")
    func completeCashFlowRestoresHealth() throws {
        let cashFlow = try CashFlowProfile(
            currency: .cny,
            stableMonthlyIncome: money(10_000),
            variableMonthlyIncome: money(0),
            necessaryFixedMonthlyExpenses: money(3_000),
            discretionaryFixedMonthlyExpenses: money(1_000),
            necessaryVariableMonthlyExpenses: money(1_000),
            discretionaryVariableMonthlyExpenses: money(500),
            monthlyDebtPayments: money(0),
            asOf: referenceDate
        )
        let ledger = try ledger(cashFlow: cashFlow)

        #expect(!DataCompletionPresenter().items(
            for: ledger,
            referenceDate: referenceDate
        ).contains { $0.id == "cashFlow" })

        let presentation = AnalysisPresenter().present(
            try AnalysisPipeline().run(
                ledger: ledger,
                referenceDate: referenceDate,
                staleAfterDays: 30,
                evidence: .empty
            )
        )
        let restoredIDs = Set(
            presentation.healthMetrics
                .filter(\.display.isAvailable)
                .map(\.metricID)
        )
        #expect(restoredIDs.isSuperset(of: [
            .emergencyFundMonths,
            .debtServicePressure,
            .savingsRate,
        ]))
    }

    @Test("Zero denominators identify only the fields still blocking calculation")
    func zeroDenominatorsRemainActionable() throws {
        let cashFlow = try CashFlowProfile(
            currency: .cny,
            stableMonthlyIncome: money(0),
            variableMonthlyIncome: money(0),
            necessaryFixedMonthlyExpenses: money(0),
            discretionaryFixedMonthlyExpenses: money(0),
            necessaryVariableMonthlyExpenses: money(0),
            discretionaryVariableMonthlyExpenses: money(0),
            monthlyDebtPayments: money(0),
            asOf: referenceDate
        )

        let item = try #require(
            DataCompletionPresenter()
                .items(
                    for: try ledger(cashFlow: cashFlow),
                    referenceDate: referenceDate
                )
                .first
        )
        #expect(item.missingFields == [
            "月收入（至少一项大于 0）",
            "必要支出（至少一项大于 0）",
        ])
    }

    @Test("Missing, stale, and future valuations have stable distinct actions")
    func valuationStates() throws {
        let missing = try asset(
            id: "70000000-0000-0000-0000-000000000001",
            name: "缺估值资产"
        )
        let stale = try asset(
            id: "70000000-0000-0000-0000-000000000002",
            name: "过期资产"
        )
        let future = try asset(
            id: "70000000-0000-0000-0000-000000000003",
            name: "未来估值资产"
        )
        let portfolio = try Portfolio(
            assets: [missing, stale, future],
            valuations: [
                try valuation(
                    for: stale,
                    asOf: referenceDate.addingTimeInterval(
                        -31 * 86_400
                    )
                ),
                try valuation(
                    for: future,
                    asOf: referenceDate.addingTimeInterval(
                        86_400
                    )
                ),
            ]
        )
        let items = DataCompletionPresenter().items(
            for: try ledger(
                portfolio: portfolio,
                cashFlow: completeCashFlow()
            ),
            referenceDate: referenceDate
        )

        let missingItem = try #require(items.first {
            $0.id == "missingValuation:asset:\(missing.id.uuidString.lowercased())"
        })
        #expect(missingItem.status == .needsData)
        #expect(missingItem.requirement == .blocking)
        #expect(missingItem.urgency == .critical)
        #expect(missingItem.destination == .assetValuation(missing.id))
        #expect(missingItem.affectedResults == [
            "总资产", "净资产", "资产配置", "财务健康与压力分析",
        ])

        let staleItem = try #require(items.first {
            $0.id == "staleValuation:asset:\(stale.id.uuidString.lowercased())"
        })
        #expect(staleItem.status == .pendingUpdate)
        #expect(staleItem.requirement == .enhancement)
        #expect(staleItem.urgency == .warning)
        #expect(staleItem.destination == .assetValuation(stale.id))

        let futureItem = try #require(items.first {
            $0.id == "missingValuation:asset:\(future.id.uuidString.lowercased())"
        })
        #expect(futureItem.title.contains("不可验证"))
        #expect(futureItem.detail.contains("晚于分析日"))
        #expect(futureItem.destination == .assetValuation(future.id))

        let restoredPortfolio = try Portfolio(
            assets: [missing],
            valuations: [
                try valuation(
                    for: missing,
                    asOf: referenceDate
                ),
            ]
        )
        #expect(!DataCompletionPresenter().items(
            for: try ledger(
                portfolio: restoredPortfolio,
                cashFlow: completeCashFlow()
            ),
            referenceDate: referenceDate
        ).contains { $0.id == missingItem.id })
    }

    @Test("Missing exchange rate names currencies and never treats coverage as zero")
    func missingExchangeRate() throws {
        let usdAsset = try asset(
            id: "70000000-0000-0000-0000-000000000004",
            name: "美元现金",
            currency: .usd
        )
        let portfolio = try Portfolio(
            assets: [usdAsset],
            valuations: [
                try valuation(
                    for: usdAsset,
                    asOf: referenceDate
                ),
            ]
        )
        let incomplete = try ledger(
            portfolio: portfolio,
            cashFlow: completeCashFlow()
        )
        let item = try #require(
            DataCompletionPresenter().items(
                for: incomplete,
                referenceDate: referenceDate
            ).first { $0.id == "exchangeRate:USD:CNY" }
        )

        #expect(item.title == "补充 USD/CNY 参考汇率")
        #expect(item.detail.contains("不会按 0 计入"))
        #expect(item.missingFields == ["USD/CNY 可验证参考汇率"])
        #expect(item.destination == .marketDataSettings)
        #expect(item.requirement == .blocking)

        let incompleteAnalysis = AnalysisPresenter().present(
            try AnalysisPipeline().run(
                ledger: incomplete,
                referenceDate: referenceDate,
                staleAfterDays: 30,
                evidence: .empty
            )
        )
        #expect(incompleteAnalysis.concentration.isEmpty)

        let rate = try ExchangeRate(
            base: .usd,
            quote: .cny,
            rate: 7,
            asOf: referenceDate,
            source: "ECB"
        )
        let restored = try ledger(
            portfolio: portfolio,
            cashFlow: completeCashFlow(),
            exchangeRateBook: try ExchangeRateBook(
                rates: [rate],
                snapshotDate: referenceDate
            )
        )
        #expect(!DataCompletionPresenter().items(
            for: restored,
            referenceDate: referenceDate
        ).contains { $0.id == item.id })
        let restoredAnalysis = AnalysisPresenter().present(
            try AnalysisPipeline().run(
                ledger: restored,
                referenceDate: referenceDate,
                staleAfterDays: 30,
                evidence: .empty
            )
        )
        #expect(!restoredAnalysis.concentration.isEmpty)
    }

    @Test("Optional analysis gaps remain low urgency, stable, and independently actionable")
    func optionalAnalysisGaps() throws {
        let stock = try asset(
            id: "70000000-0000-0000-0000-000000000005",
            name: "指数基金",
            category: .fund
        )
        let portfolio = try Portfolio(
            assets: [stock],
            valuations: [
                try valuation(
                    for: stock,
                    asOf: referenceDate
                ),
            ]
        )
        let incomplete = try ledger(
            portfolio: portfolio,
            cashFlow: completeCashFlow()
        )
        let items = DataCompletionPresenter().items(
            for: incomplete,
            referenceDate: referenceDate,
            analysisEvidence: .empty
        )
        let expectedIDs = [
            "goals",
            "longTermPlanning",
            "missingCost:asset:\(stock.id.uuidString.lowercased())",
            "stressScenario",
            "transactionHistory:asset:\(stock.id.uuidString.lowercased())",
        ]

        #expect(items.map(\.id) == expectedIDs)
        #expect(items.allSatisfy {
            $0.requirement == .enhancement
                && $0.urgency == .info
        })
        #expect(items.allSatisfy {
            $0.detail.contains("仍可")
                || $0.detail.contains("不影响")
        })
        #expect(items.first { $0.id.hasPrefix("missingCost") }?
            .affectedResults == ["未实现盈亏"])
        #expect(items.first { $0.id.hasPrefix("transactionHistory") }?
            .affectedResults == [
                "已实现盈亏", "收益期间可信度", "风险分析深度",
            ])
        #expect(items.first { $0.id.hasPrefix("missingCost") }?
            .destination == .assetDetails(stock.id))
        #expect(items.first { $0.id.hasPrefix("transactionHistory") }?
            .destination == .transactions(stock.id))
        #expect(items.first { $0.id == "goals" }?.destination == .goals)
        #expect(items.first { $0.id == "stressScenario" }?
            .destination == .stressScenario)
        #expect(items.first { $0.id == "longTermPlanning" }?
            .destination == .longTermPlanning)
    }

    @Test("Complete local inputs remove every optional analysis gap")
    func optionalAnalysisGapsRecover() throws {
        let ledger = try PreviewData.completeAnalysisSnapshot()
        let completeReferenceDate =
            PreviewData.completeAnalysisReferenceDate
        let evidence = try PreviewData.completeAnalysisEvidence(
            snapshot: ledger,
            referenceDate: completeReferenceDate
        )

        #expect(DataCompletionPresenter().items(
            for: ledger,
            referenceDate: completeReferenceDate,
            analysisEvidence: evidence
        ).isEmpty)
    }

    private func ledger(cashFlow: CashFlowProfile?) throws
        -> LedgerSnapshot {
        let base = try PreviewData.sampleSnapshot()
        return try ledger(
            portfolio: base.portfolio,
            cashFlow: cashFlow,
            exchangeRateBook: base.exchangeRateBook
        )
    }

    private func ledger(
        portfolio: Portfolio,
        cashFlow: CashFlowProfile?,
        exchangeRateBook: ExchangeRateBook? = nil
    ) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: portfolio,
            exchangeRateBook: exchangeRateBook
                ?? ExchangeRateBook(
                    rates: [],
                    snapshotDate: referenceDate
                ),
            reportingCurrency: .cny,
            analysisInputState: try AnalysisInputState(
                cashFlowProfile: cashFlow
            ),
            revision: 1,
            updatedAt: referenceDate
        )
    }

    private func completeCashFlow() throws -> CashFlowProfile {
        try CashFlowProfile(
            currency: .cny,
            stableMonthlyIncome: money(10_000),
            variableMonthlyIncome: money(0),
            necessaryFixedMonthlyExpenses: money(3_000),
            discretionaryFixedMonthlyExpenses: money(1_000),
            necessaryVariableMonthlyExpenses: money(1_000),
            discretionaryVariableMonthlyExpenses: money(500),
            monthlyDebtPayments: money(0),
            asOf: referenceDate
        )
    }

    private func asset(
        id: String,
        name: String,
        currency: Currency = .cny,
        category: AssetCategory = .cash,
        costBasis: Money? = nil
    ) throws -> Asset {
        try Asset(
            id: #require(UUID(uuidString: id)),
            name: name,
            category: category,
            market: .notApplicable,
            currency: currency,
            liquidity: .high,
            costBasis: costBasis
        )
    }

    private func valuation(
        for asset: Asset,
        asOf: Date
    ) throws -> Valuation {
        try Valuation(
            assetID: asset.id,
            value: try Money(100_000, currency: asset.currency),
            asOf: asOf,
            source: "测试证据",
            method: .manual
        )
    }

    private func money(_ amount: Decimal) throws -> Money {
        try Money(amount, currency: .cny)
    }
}
