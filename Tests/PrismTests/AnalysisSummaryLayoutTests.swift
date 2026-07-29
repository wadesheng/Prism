import AppKit
import SwiftUI
import Testing
@testable import Prism

@Suite("Analysis summary first-screen layout")
struct AnalysisSummaryLayoutTests {
    @Test(
        "Complete fixture keeps conclusion, top three, and next-step guidance inside the first screen"
    )
    @MainActor
    func completeFixtureFitsFirstScreen()
        throws
    {
        let snapshot =
            try PreviewData
                .completeAnalysisSnapshot()
        let referenceDate =
            PreviewData
                .completeAnalysisReferenceDate
        let evidence =
            try PreviewData
                .completeAnalysisEvidence(
                    snapshot: snapshot,
                    referenceDate:
                        referenceDate
                )
        let report =
            try AnalysisPipeline().run(
                ledger: snapshot,
                referenceDate:
                    referenceDate,
                staleAfterDays: 30,
                evidence: evidence
            )
        let summary =
            AnalysisSummaryPresenter()
                .present(
                    report: report,
                    ledger: snapshot,
                    dataCompletionItems:
                        DataCompletionPresenter()
                        .items(
                            for: snapshot,
                            referenceDate:
                                referenceDate,
                            analysisEvidence:
                                evidence
                        ),
                    reminders:
                        FinancialReminderEngine()
                        .evaluate(
                            ledger:
                                snapshot,
                            referenceDate:
                                referenceDate,
                            timeZone:
                                TimeZone(
                                    secondsFromGMT:
                                        0
                                )!
                        )
                )

        #expect(summary.issues.count == 3)

        let availableWidth: CGFloat = 736
        let availableHeight: CGFloat = 520
        let root =
            ZStack {
                Color(
                    nsColor:
                        .windowBackgroundColor
                )
                AnalysisSummaryView(
                    presentation:
                        summary,
                    session:
                        WorkspaceSession()
                )
            }
            .frame(width: availableWidth)
            .fixedSize(
                horizontal: false,
                vertical: true
            )
        let hostingView =
            NSHostingView(rootView: root)
        hostingView.frame =
            NSRect(
                x: 0,
                y: 0,
                width: availableWidth,
                height: availableHeight
            )
        hostingView.layoutSubtreeIfNeeded()
        let renderedHeight =
            hostingView.fittingSize.height

        #expect(
            renderedHeight
                <= availableHeight,
            "Rendered summary height \(renderedHeight) exceeds first-screen budget \(availableHeight)"
        )

        if let outputPath =
            ProcessInfo.processInfo
                .environment[
                    "PRISM_CAPTURE_ANALYSIS_SUMMARY"
                ] {
            try render(
                hostingView,
                width: availableWidth,
                height: renderedHeight,
                to: outputPath
            )
        }
    }

    @MainActor
    private func render(
        _ view: NSView,
        width: CGFloat,
        height: CGFloat,
        to outputPath: String
    ) throws {
        view.frame =
            NSRect(
                x: 0,
                y: 0,
                width: width,
                height: height
            )
        view.layoutSubtreeIfNeeded()
        guard let bitmap =
            view.bitmapImageRepForCachingDisplay(
                in: view.bounds
            )
        else {
            throw SnapshotError
                .unableToCreateBitmap
        }
        view.cacheDisplay(
            in: view.bounds,
            to: bitmap
        )
        guard let data =
            bitmap.representation(
                using: .png,
                properties: [:]
            )
        else {
            throw SnapshotError
                .unableToEncodePNG
        }
        try data.write(
            to: URL(
                fileURLWithPath:
                    outputPath
            ),
            options: .atomic
        )
    }
}

private enum SnapshotError: Error {
    case unableToCreateBitmap
    case unableToEncodePNG
}
