import Foundation
import Testing

@Suite("Workspace navigation presentation")
struct WorkspaceNavigationPresentationTests {
    @Test("Needs shows a visible return bar before its page header")
    func needsReturnBar() throws {
        let source = try source(
            "Sources/Prism/Features/Reminders/FinancialReminderCenterView.swift"
        )
        let returnBar = try #require(
            source.range(
                of: """
                returnToSourceBar(
                """
            )
        )
        let header = try #require(
            source.range(
                of: "\n                    header"
            )
        )

        #expect(returnBar.lowerBound < header.lowerBound)
        #expect(
            source.contains(
                "session.returnContext"
            )
        )
        #expect(
            source.contains(
                "session.returnToSource()"
            )
        )
        #expect(
            source.contains(
                "\"返回\\(context.section.title)\""
            )
        )
    }

    @Test("Analysis and Dashboard use typed canonical workspace routes")
    func canonicalWorkspaceRoutes() throws {
        let analysis = try source(
            "Sources/Prism/Features/Analysis/AnalysisView.swift"
        )
        let content = try source(
            "Sources/Prism/Views/ContentView.swift"
        )
        let normalizedContent =
            normalized(content)

        #expect(
            analysis.contains(
                ".drillDownToDataCompletionCenter()"
            )
        )
        #expect(
            !analysis.contains(
                ".openDataCompletionCenter()"
            )
        )
        #expect(
            normalizedContent.contains(
                ".drillDownToPlansMode( .cash )"
            )
        )
        #expect(
            normalizedContent.contains(
                ".drillDownToRecordsMode( .periodicReports )"
            )
        )
        #expect(
            normalizedContent.contains(
                ".selectRecordsMode( .periodicReports )"
            )
        )
    }

    @Test("Typed record targets select their canonical mode and stable target")
    func typedRecordTargets() throws {
        let session = try source(
            "Sources/Prism/Models/WorkspaceSession.swift"
        )
        let records = try source(
            "Sources/Prism/Features/Reports/RecordsWorkspaceView.swift"
        )
        let periodic = try source(
            "Sources/Prism/Features/Reports/PeriodicReportsView.swift"
        )

        for required in [
            "recordsMode = .periodicReports",
            "selectedPeriodicReportID = reportID",
            "recordsMode = .intelligenceEvidence",
            "intelligenceSelection = .event(eventID)",
        ] {
            #expect(session.contains(required))
        }
        #expect(
            records.contains(
                "case let .periodicReport(id)"
            )
        )
        #expect(
            records.contains(
                "case let .newsEvent(id)"
            )
        )
        #expect(
            periodic.contains(
                "session.selectPeriodicReport("
            )
        )
        #expect(
            records.contains(
                "\"已打开指定周期报告\""
            )
        )
        #expect(
            records.contains(
                "\"已打开指定资讯事件\""
            )
        )
    }

    @Test("Selected-month review route opens the exact start or progress flow")
    func selectedMonthReviewRoute() throws {
        let periodic = try source(
            "Sources/Prism/Features/Reports/PeriodicReportsView.swift"
        )
        let records = try source(
            "Sources/Prism/Features/Reports/RecordsWorkspaceView.swift"
        )
        let needs = try source(
            "Sources/Prism/Features/Reminders/FinancialReminderCenterView.swift"
        )
        let start = try source(
            "Sources/Prism/Features/Reminders/FinancialReviewStartView.swift"
        )

        #expect(
            periodic.contains(
                "onOpenFinancialReview(period)"
            )
        )
        #expect(
            periodic.contains(
                "selectedReviewPeriod"
            )
        )
        #expect(
            periodic.contains(
                ".defaultSelectedMonth("
            )
        )
        #expect(
            periodic.contains(
                "所选月份尚未结束"
            )
        )
        #expect(
            records.contains(
                ".drillDownToFinancialReview("
            )
        )
        #expect(
            needs.contains(
                ".consumePendingFinancialReviewPeriod()"
            )
        )
        #expect(
            needs.contains(
                "$0.period == period"
            )
        )
        #expect(
            needs.contains(
                "initialPeriod:"
            )
        )
        #expect(
            start.contains(
                "initialPeriod:"
            )
        )
    }

    @Test("Liability review requires a new balance instead of no-change confirmation")
    func liabilityFactConfirmation() throws {
        let source = try source(
            "Sources/Prism/Features/Reminders/FinancialReminderCenterView.swift"
        )
        let normalized = source
            .components(
                separatedBy:
                    .whitespacesAndNewlines
            )
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        #expect(
            normalized.contains(
                "next.kind != .liability"
            )
        )
        #expect(
            !source.contains(
                ".confirmFinancialReviewLiabilityFact("
            )
        )
        #expect(
            source.contains(
                "\"正在确认\\(subjectName)的本期事实已核对…\""
            )
        )
        #expect(
            source.contains(
                "确认账户事实已核对"
            )
        )
        #expect(
            source.contains(
                "核对确认未保存，请刷新后重试"
            )
        )
    }

    @Test("Historical review navigation carries its cutoff into all three evidence editors")
    func historicalReviewEvidenceCutoff()
        throws
    {
        let needs = try source(
            "Sources/Prism/Features/Reminders/FinancialReminderCenterView.swift"
        )
        let session = try source(
            "Sources/Prism/Models/WorkspaceSession.swift"
        )
        let assets = try source(
            "Sources/Prism/Features/Assets/AssetsView.swift"
        )
        let accounts = try source(
            "Sources/Prism/Features/Assets/AccountsWorkspaceView.swift"
        )
        let assetEditor = try source(
            "Sources/Prism/Features/Assets/AssetEditor.swift"
        )
        let cash = try source(
            "Sources/Prism/Features/Assets/ManualCashReconciliationPresentation.swift"
        )
        let liability = try source(
            "Sources/Prism/Features/Assets/LiabilityReconciliationView.swift"
        )
        let marketData = try source(
            "Sources/Prism/Features/Settings/DataProviderSettingsView.swift"
        )

        #expect(
            needs.contains(
                ".drillDownToFinancialReviewEvidence("
            )
        )
        #expect(
            needs.contains(
                "review.period.end"
            )
        )
        #expect(
            needs.contains(
                "SettingsNavigationRouter"
            )
        )
        #expect(
            needs.contains(
                ".request("
            )
        )
        #expect(
            needs.contains(
                ".marketData"
            )
        )
        #expect(
            needs.contains(
                "historicalExchangeRate:"
            )
        )
        #expect(
            needs.contains(
                "FinancialReviewEvidenceActionResolver"
            )
        )
        #expect(
            needs.contains(
                "确认账户事实已核对"
            )
        )
        #expect(
            !needs.contains(
                "确认账户无变化"
            )
        )
        #expect(
            assetEditor.contains(
                "保存后请返回“需要处理”，点击“确认账户事实已核对”，完成整个账户的复核。"
            )
        )
        for label in [
            "手工历史参考汇率",
            "保存并重新校验财务复核",
            "汇率日期必须为",
            "返回“需要处理”",
        ] {
            #expect(
                marketData.contains(label)
            )
        }
        #expect(
            session.contains(
                "pendingFinancialReviewEvidenceRoute"
            )
        )
        #expect(
            assets.contains(
                ".consumePendingFinancialReviewEvidenceRoute("
            )
        )
        #expect(
            accounts.contains(
                ".consumePendingFinancialReviewEvidenceRoute("
            )
        )
        for editor in [
            assetEditor,
            cash,
            liability,
        ] {
            #expect(
                editor.contains(
                    "截至 \\(route.cutoffLabel)"
                )
            )
            #expect(
                editor.contains(
                    ".cutoffDate()"
                )
            )
        }
    }

    @Test("Stale cash forecasts never masquerade as current conclusions")
    func staleCashForecastPresentation() throws {
        let plans = try source(
            "Sources/Prism/Features/Plans/CashSafetyPlanningView.swift"
        )
        let plansWorkspace = try source(
            "Sources/Prism/Features/Plans/PlansWorkspaceView.swift"
        )
        let analysis = try source(
            "Sources/Prism/Features/Analysis/AnalysisView.swift"
        )
        let dashboard = try source(
            "Sources/Prism/Features/Dashboard/DashboardView.swift"
        )
        let decisionBrief = try source(
            "Sources/Prism/Features/Dashboard/DecisionBriefView.swift"
        )
        let presenter = try source(
            "Sources/Prism/Features/Dashboard/DashboardPresentation.swift"
        )
        let generator = try source(
            "Sources/Prism/Services/Reports/PeriodicReportGenerator.swift"
        )
        let reminders = try source(
            "Sources/Prism/Domain/Planning/FinancialReminderEngine.swift"
        )

        #expect(
            plans.contains(
                "\"预测已过期\""
            )
        )
        #expect(
            plans.contains(
                "\"重新计算现金预测\""
            )
        )
        #expect(
            plans.contains(
                "\"预测证据不完整\""
            )
        )
        #expect(
            plans.contains(
                "CashSafetyRecoveryPresenter()"
            )
        )
        #expect(
            plans.contains(
                "SettingsNavigationRouter"
            )
        )
        #expect(
            plans.contains(
                "openFinancialReview()"
            )
        )
        #expect(
            plans.contains(
                "\"开始或继续上月财务复核\""
            )
        )
        #expect(
            plansWorkspace.contains(
                "openPreviousMonthFinancialReview"
            )
        )
        #expect(
            plansWorkspace.contains(
                ".drillDownToFinancialReview("
            )
        )
        #expect(
            plans.contains(
                "openAssetValuation(assetID)"
            )
        )
        #expect(
            plans.contains(
                "assetName(assetID)"
            )
        )
        #expect(
            plans.contains(
                "eventName(eventVersionID)"
            )
        )
        #expect(
            !plans.contains(
                "assetID.uuidString.prefix(8)"
            )
        )
        #expect(
            analysis.contains(
                "CashSafetyForecastSelector()"
            )
        )
        #expect(
            analysis.contains(
                "value = \"预测已过期\""
            )
        )
        #expect(
            analysis.contains(
                "value = \"证据不完整，暂不判断\""
            )
        )
        #expect(
            presenter.contains(
                "cashSafetyAttention"
            )
        )
        #expect(
            dashboard.contains(
                "\"前往现金安全处理\""
            )
        )
        #expect(
            dashboard.contains(
                "\"前往现金安全\""
            )
        )
        #expect(
            !dashboard.contains(
                "\"前往分析\""
            )
        )
        #expect(
            decisionBrief.contains(
                "\"现金预测已过期\""
            )
        )
        #expect(
            decisionBrief.contains(
                "cashSafetyAttention"
            )
        )
        #expect(
            generator.contains(
                "CashSafetyForecastSelector()"
            )
        )
        #expect(
            reminders.contains(
                "请在现金安全中生成"
            )
        )
        #expect(
            !reminders.contains(
                "请在分析中生成"
            )
        )
        #expect(
            analysis.contains(
                "DashboardPresenter()"
            )
        )
        #expect(
            analysis.contains(
                "\"关键证据不完整，暂不判断\""
            )
        )
        #expect(
            !analysis.contains(
                "longTermWealthHistory.projections.last"
            )
        )
    }

    @Test("Incomplete long-term evidence never renders a retirement conclusion")
    func incompleteLongTermPresentation()
        throws
    {
        let analysis = try source(
            "Sources/Prism/Features/Analysis/AnalysisView.swift"
        )
        let planning = try source(
            "Sources/Prism/Features/Plans/LongTermWealthView.swift"
        )
        let plansWorkspace = try source(
            "Sources/Prism/Features/Plans/PlansWorkspaceView.swift"
        )
        let generator = try source(
            "Sources/Prism/Services/Reports/PeriodicReportGenerator.swift"
        )

        #expect(
            analysis.contains(
                "\"关键证据不完整，暂不判断\""
            )
        )
        #expect(
            !analysis.contains(
                "longTermWealthHistory.projections.last"
            )
        )
        #expect(
            planning.contains(
                "hasBlockingEvidenceGaps"
            )
        )
        #expect(
            planning.contains(
                "\"关键证据不完整，暂不判断\""
            )
        )
        #expect(
            planning.contains(
                "\"前往数据补全\""
            )
        )
        #expect(
            planning.contains(
                "LongTermProjectionBaselineSelector"
            )
        )
        #expect(
            planning.contains(
                "\"开始或继续上月财务复核\""
            )
        )
        #expect(
            planning.contains(
                "store.lastError?"
            )
        )
        #expect(
            planning.contains(
                ".userFacingDescription"
            )
        )
        #expect(
            plansWorkspace.contains(
                "openFinancialReview:"
            )
        )
        #expect(
            generator.contains(
                "longTermProjectionIsIncomplete"
            )
        )
        #expect(
            generator.contains(
                "? nil"
            )
        )
    }

    @Test("Analysis reminders route through typed targets to executable controls")
    func analysisReminderActionJourney() throws {
        let summary = try source(
            "Sources/Prism/Features/Analysis/AnalysisSummaryPresentation.swift"
        )
        let summaryView = try source(
            "Sources/Prism/Features/Analysis/AnalysisSummaryView.swift"
        )
        let reminderNavigation = try source(
            "Sources/Prism/Features/Reminders/FinancialReminderPresentation.swift"
        )
        let plans = try source(
            "Sources/Prism/Features/Plans/CashSafetyPlanningView.swift"
        )
        let analysis = try source(
            "Sources/Prism/Features/Analysis/AnalysisView.swift"
        )

        #expect(
            summary.contains(
                ".workspaceTarget("
            )
        )
        #expect(
            summary.contains(
                "FinancialReminderNavigation"
            )
        )
        #expect(
            summaryView.contains(
                "session.drillDown(to: target)"
            )
        )
        #expect(
            !summaryView.contains(
                "drillDownToReminder"
            )
        )
        #expect(
            reminderNavigation.contains(
                "case .cashAccountShortfall,"
            )
        )
        #expect(
            reminderNavigation.contains(
                ".cashSafety"
            )
        )
        #expect(
            reminderNavigation.contains(
                ".analysisInput(.allocation)"
            )
        )
        #expect(
            plans.contains(
                "Button(\"重新计算现金预测\")"
            )
        )
        #expect(
            analysis.contains(
                "case let .analysisInput(section):"
            )
        )
    }

    private func source(
        _ path: String
    ) throws -> String {
        try String(
            contentsOf:
                repositoryRoot
                    .appendingPathComponent(
                        path
                    ),
            encoding: .utf8
        )
    }

    private func normalized(
        _ source: String
    ) -> String {
        source
            .components(
                separatedBy:
                    .whitespacesAndNewlines
            )
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
