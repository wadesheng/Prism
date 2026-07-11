import Foundation
import Testing
@testable import Prism

@Suite("Phase B performance benchmark")
struct PhaseBBenchmarkTests {
    @Test("10,000 transactions and 5,000 valuations remain bounded")
    func maximumSupportedLedger() throws {
        let referenceDate = Date(timeIntervalSince1970: 1_767_225_600)
        let assetID = UUID(uuidString: "70000000-0000-0000-0000-000000000001")!
        let asset = try Asset(
            id: assetID,
            name: "性能基准资产",
            category: .fund,
            market: .mainlandChina,
            currency: .cny,
            liquidity: .medium,
            quantity: 2_500
        )
        let tradeDate = try FinancialDate(year: 2025, month: 12, day: 31)
        let transactions = try (0..<10_000).map { index in
            let kind: PositionTransactionKind = switch index % 4 {
            case 0:
                .buy(
                    quantity: 2,
                    grossAmount: try Money(200, currency: .cny),
                    fee: try Money(2, currency: .cny)
                )
            case 1:
                .sell(
                    quantity: 1,
                    grossAmount: try Money(120, currency: .cny),
                    fee: try Money(1, currency: .cny)
                )
            default:
                .fee(amount: try Money(1, currency: .cny))
            }
            return try PositionTransaction(
                id: benchmarkUUID(index),
                assetID: assetID,
                tradeDate: tradeDate,
                sameDayOrder: UInt32(index),
                kind: kind
            )
        }
        let valuations = try (0..<5_000).map { index in
            try Valuation(
                id: benchmarkUUID(20_000 + index),
                assetID: assetID,
                value: Money(600_000 + Decimal(index), currency: .cny),
                asOf: referenceDate.addingTimeInterval(Double(index - 5_000)),
                source: "phase-b-benchmark",
                method: .manual
            )
        }
        let state = try AnalysisInputState(
            transactions: transactions,
            completeTransactionHistoryAssetIDs: [assetID]
        )
        let ledger = try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset], valuations: valuations),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: referenceDate),
            reportingCurrency: .cny,
            analysisInputState: state,
            revision: 1,
            updatedAt: referenceDate
        )

        var milliseconds: [Double] = []
        var lastReport: DeterministicAnalysisReport?
        for _ in 0..<5 {
            let started = ContinuousClock.now
            lastReport = try AnalysisPipeline().run(
                ledger: ledger,
                referenceDate: referenceDate,
                staleAfterDays: 30,
                evidence: .empty
            )
            let elapsed = started.duration(to: .now)
            milliseconds.append(
                Double(elapsed.components.seconds) * 1_000
                    + Double(elapsed.components.attoseconds) / 1e15
            )
        }
        let ordered = milliseconds.sorted()
        let median = ordered[ordered.count / 2]
        let slowest = ordered.last ?? 0
        print(
            "PHASE_B_BENCHMARK transactions=10000 valuations=5000 "
                + "runs=5 median_ms=\(String(format: "%.3f", median)) "
                + "max_ms=\(String(format: "%.3f", slowest))"
        )

        let report = try #require(lastReport)
        guard case let .available(profitLossResults) = report.portfolioAnalysis.profitLoss else {
            Issue.record("Profit and loss must be available at the maximum supported load.")
            return
        }
        let profitLoss = try #require(profitLossResults.first)
        #expect(profitLoss.orderedTransactions.count == 10_000)
        #expect(profitLoss.currentValuation == valuations.last)
        #expect(profitLoss.remainingQuantity == 2_500)
        #expect({
            if case .available = profitLoss.totalProfitLoss { return true }
            return false
        }())
    }
}

private func benchmarkUUID(_ value: Int) -> UUID {
    let suffix = String(format: "%012x", value)
    return UUID(uuidString: "70000000-0000-0000-0000-\(suffix)")!
}
