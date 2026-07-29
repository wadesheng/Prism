import Foundation
import Testing
@testable import Prism

@Suite("Legacy periodic report evidence")
struct PeriodicReportLegacyEvidenceTests {
    @Test(
        "Incomplete legacy facts remain archived but are hidden from presentation and Markdown"
    )
    func presentationAndMarkdownFailClosed()
        throws
    {
        let legacy = try legacyReport()
        let decoded = try JSONDecoder().decode(
            PeriodicReport.self,
            from: JSONEncoder().encode(legacy)
        )
        let presentation =
            PeriodicReportEvidencePresentation(
                report: decoded
            )

        #expect(decoded.cashSafetyFact != nil)
        #expect(decoded.longTermFact != nil)
        #expect(
            decoded.intrinsicDataGaps.contains(
                .cashSafetyForecastIncomplete
            )
        )
        #expect(
            decoded.intrinsicDataGaps.contains(
                .longTermProjectionIncomplete
            )
        )
        #expect(presentation.cashSafetyFact == nil)
        #expect(presentation.longTermFact == nil)
        #expect(
            presentation.cashSafetyNotice
                == PeriodicReportEvidencePresentation
                    .incompleteCashSafetyNotice
        )
        #expect(
            presentation.longTermNotice
                == PeriodicReportEvidencePresentation
                    .incompleteLongTermNotice
        )

        let markdown = String(
            decoding:
                try PeriodicReportMarkdownExporter()
                    .export(decoded),
            as: UTF8.self
        )
        #expect(
            markdown.contains(
                PeriodicReportEvidencePresentation
                    .incompleteCashSafetyNotice
            )
        )
        #expect(
            markdown.contains(
                PeriodicReportEvidencePresentation
                    .incompleteLongTermNotice
            )
        )
        #expect(
            !markdown.contains(
                try #require(
                    decoded.cashSafetyFact
                ).forecastID.uuidString
            )
        )
        #expect(
            !markdown.contains(
                try #require(
                    decoded.longTermFact
                ).projectionID.uuidString
            )
        )
        #expect(!markdown.contains("最低余额区间："))
        #expect(!markdown.contains("退休时名义净资产："))
    }

    @Test(
        "Readable CSV suppresses incomplete legacy facts and carries explicit notices"
    )
    func readableCSVFailsClosed() throws {
        let source =
            try PreviewData
                .completeAnalysisSnapshot()
        let legacy = try legacyReport(
            source: source
        )
        let snapshot = try storing(
            legacy,
            in: source
        )
        let csv = try
            ReadableLedgerExportService()
                .csv(snapshot: snapshot)
        let records = try CSVParser().parse(
            String(
                decoding: csv,
                as: UTF8.self
            )
        )
        let headers = try #require(
            records.first?.fields
        )
        let typeIndex = try #require(
            headers.firstIndex(
                of: "recordType"
            )
        )
        let detailsIndex = try #require(
            headers.firstIndex(
                of: "detailsJSON"
            )
        )
        let reportRow = try #require(
            records.dropFirst().first {
                $0.fields[typeIndex]
                    == "periodicReport"
            }
        )
        let details =
            reportRow.fields[detailsIndex]

        #expect(
            details.contains(
                PeriodicReportEvidencePresentation
                    .incompleteCashSafetyNotice
            )
        )
        #expect(
            details.contains(
                PeriodicReportEvidencePresentation
                    .incompleteLongTermNotice
            )
        )
        #expect(
            !details.contains(
                try #require(
                    legacy.cashSafetyFact
                ).forecastID.uuidString
            )
        )
        #expect(
            !details.contains(
                try #require(
                    legacy.longTermFact
                ).projectionID.uuidString
            )
        )
        #expect(
            !details.contains(
                "\"cashSafety\":"
            )
        )
        #expect(
            !details.contains(
                "\"longTerm\":"
            )
        )
    }

    private func legacyReport(
        source: LedgerSnapshot? = nil
    ) throws -> PeriodicReport {
        let source =
            try source
                ?? PreviewData
                    .completeAnalysisSnapshot()
        let generatedAt =
            PreviewData
                .completeAnalysisReferenceDate
        let current = try
            PeriodicReportGenerator(
                timeZone: .gmt
            ).generate(
                kind: .annual,
                ledger: source,
                generatedAt: generatedAt,
                baseline: nil
            )
        _ = try #require(
            current.cashSafetyFact
        )
        _ = try #require(
            current.longTermFact
        )
        let gaps = Array(
            Set(
                current.dataGaps + [
                    .cashSafetyForecastIncomplete,
                    .longTermProjectionIncomplete,
                ]
            )
        ).sorted {
            $0.rawValue < $1.rawValue
        }
        return try PeriodicReport(
            id: current.id,
            kind: current.kind,
            period: current.period,
            generatedAt:
                current.generatedAt,
            sourceLedgerRevision:
                current.sourceLedgerRevision,
            reportingCurrency:
                current.reportingCurrency,
            monthEndBaselineID:
                current.monthEndBaselineID,
            cashSafetyFact:
                current.cashSafetyFact,
            longTermFact:
                current.longTermFact,
            snapshot: current.snapshot,
            comparison: current.comparison,
            dataGaps: gaps,
            status: .partial
        )
    }

    private func storing(
        _ report: PeriodicReport,
        in source: LedgerSnapshot
    ) throws -> LedgerSnapshot {
        let encoder = JSONEncoder()
        var snapshotObject = try #require(
            JSONSerialization.jsonObject(
                with: encoder.encode(source)
            ) as? [String: Any]
        )
        snapshotObject["reportHistory"] =
            try JSONSerialization.jsonObject(
                with: encoder.encode(
                    PeriodicReportHistory(
                        reports: [report]
                    )
                )
            )
        return try JSONDecoder().decode(
            LedgerSnapshot.self,
            from: JSONSerialization.data(
                withJSONObject: snapshotObject
            )
        )
    }
}
