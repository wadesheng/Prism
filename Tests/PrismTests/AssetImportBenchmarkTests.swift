import Foundation
import Testing
@testable import Prism

@Suite("Asset import benchmark", .serialized)
struct AssetImportBenchmarkTests {
    @Test("10,000 CSV rows preview and commit in one bounded revision")
    @MainActor
    func maximumSupportedImport() async throws {
        let referenceDate = Date(timeIntervalSince1970: 1_800_000_000)
        let header = "name,category,market,currency,liquidity,currentValue,valuationDate,costBasis,quantity,externalId"
        let rows = (0..<10_000).map { index in
            "Asset \(index),fund,mainlandChina,CNY,medium,\(index + 1),2026-07-09T00:00:00Z,\(index),1,row-\(index)"
        }
        let csv = ([header] + rows).joined(separator: "\n")
        let source = ImportSource(id: "benchmark", displayName: "Benchmark")
        let service = AssetImportService()

        let previewStarted = ContinuousClock.now
        let preview = service.preview(csv: csv, source: source)
        let previewMilliseconds = milliseconds(since: previewStarted)
        #expect(preview.globalErrors.isEmpty)
        #expect(preview.validRows.count == 10_000)
        #expect(preview.invalidRows.isEmpty)

        let proposal = try service.proposal(
            preview: preview,
            source: source,
            fileName: "benchmark.csv",
            fileFingerprint: String(repeating: "9", count: 64),
            createdAt: referenceDate
        )
        let initial = try LedgerSnapshot(
            portfolio: Portfolio(),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: referenceDate),
            reportingCurrency: .cny,
            revision: 0,
            updatedAt: referenceDate
        )
        let repository = InMemoryLedgerRepository(snapshot: initial)
        let store = AppStore(repository: repository)
        await store.load()

        let applyStarted = ContinuousClock.now
        #expect(await store.applyAssetImport(proposal))
        let applyMilliseconds = milliseconds(since: applyStarted)
        #expect(store.snapshot?.revision == 1)
        #expect(store.snapshot?.portfolio.assets.count == 10_000)
        #expect(store.snapshot?.portfolio.valuations.count == 10_000)
        #expect(store.snapshot?.importHistory.batches.count == 1)

        let reopened = AppStore(repository: repository)
        await reopened.load()
        #expect(reopened.snapshot?.importHistory.batches.first == proposal.batch)
        #expect(await reopened.applyAssetImport(proposal) == false)
        #expect(reopened.lastError == .duplicateImportFile(proposal.batch.fileFingerprint))
        #expect(reopened.snapshot?.revision == 1)

        print(
            "ASSET_IMPORT_BENCHMARK rows=10000 "
                + "preview_ms=\(String(format: "%.3f", previewMilliseconds)) "
                + "apply_ms=\(String(format: "%.3f", applyMilliseconds))"
        )
        if PerformanceAssertionGate.isEnabled {
            #expect(previewMilliseconds < 10_000)
            #expect(applyMilliseconds < 10_000)
        }
    }

    private func milliseconds(since started: ContinuousClock.Instant) -> Double {
        let elapsed = started.duration(to: .now)
        return Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
    }
}
