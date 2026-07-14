import Foundation
import Testing
@testable import Prism

@Suite("Advisor report history performance benchmark", .serialized)
struct AdvisorReportHistoryBenchmarkTests {
    @Test("5,000 encrypted report records remain pageable and searchable")
    func maximumSupportedHistory() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "advisor-history-benchmark-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try await EncryptedAdvisorReportHistoryRepository.open(
            databaseURL: root.appending(path: EncryptedAdvisorReportHistoryRepository.fileName),
            keyProvider: FixedAdvisorReportKeyProvider(key: Data(repeating: 0x74, count: 32)),
            epochAnchor: InMemoryAdvisorReportEpochAnchor()
        )
        let (input, report) = try latestAdvisorFixture()
        let records = try (0..<EncryptedAdvisorReportHistoryRepository.maximumReports).map { index in
            try AdvisorReportHistoryRecord(
                id: benchmarkUUID(index),
                origin: index.isMultiple(of: 2) ? .manual : .automatic,
                report: report,
                input: input
            )
        }

        let replaceStarted = ContinuousClock.now
        try await repository.replaceAll(with: records)
        let replaceMilliseconds = durationMilliseconds(since: replaceStarted)

        let queryStarted = ContinuousClock.now
        let firstPage = try await repository.page(offset: 0, limit: 100)
        let filtered = try await repository.page(
            query: AdvisorReportHistoryQuery(text: "gpt-5.6-terra"),
            offset: 0,
            limit: 100
        )
        let queryMilliseconds = durationMilliseconds(since: queryStarted)

        #expect(firstPage.reports.count == 100)
        #expect(firstPage.nextOffset == 100)
        #expect(firstPage.totalCount == 5_000)
        #expect(filtered.reports.count == 100)
        #expect(filtered.totalCount == 5_000)
        #expect(try await repository.count() == 5_000)
        await #expect(
            throws: AdvisorReportHistoryRepositoryError.capacityReached(maximumReports: 5_000)
        ) {
            try await repository.ensureCapacity()
        }

        print(
            "ADVISOR_HISTORY_BENCHMARK reports=5000 page_size=100 "
                + "replace_ms=\(formatted(replaceMilliseconds)) "
                + "page_and_search_ms=\(formatted(queryMilliseconds))"
        )
        if PerformanceAssertionGate.isEnabled {
            #expect(replaceMilliseconds < 5_000)
            #expect(queryMilliseconds < 1_000)
        }
    }

    private func benchmarkUUID(_ value: Int) -> UUID {
        let suffix = String(format: "%012x", value)
        return UUID(uuidString: "74000000-0000-0000-0000-\(suffix)")!
    }

    private func durationMilliseconds(since started: ContinuousClock.Instant) -> Double {
        let elapsed = started.duration(to: .now)
        return Double(elapsed.components.seconds) * 1_000
            + Double(elapsed.components.attoseconds) / 1e15
    }

    private func formatted(_ milliseconds: Double) -> String {
        String(format: "%.3f", milliseconds)
    }
}
