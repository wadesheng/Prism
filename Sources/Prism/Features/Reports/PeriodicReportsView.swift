import SwiftUI

enum PeriodicReportDatePresentation {
    static func day(_ value: FinancialDate) -> String {
        String(
            format: "%04d-%02d-%02d",
            value.year,
            value.month,
            value.day
        )
    }

    static func month(_ value: FinancialDate) -> String {
        String(format: "%04d-%02d", value.year, value.month)
    }

    static func range(
        start: FinancialDate,
        end: FinancialDate
    ) -> String {
        "\(day(start)) – \(day(end))"
    }

    static func range(_ value: PeriodicReportPeriod) -> String {
        range(start: value.start, end: value.end)
    }

    static func reviewRange(
        start: FinancialDate,
        end: FinancialDate
    ) -> String {
        "\(day(start)) 至 \(day(end))"
    }
}

enum PeriodicReportSearch {
    static func currencyLabel(for report: PeriodicReport) -> String {
        "报告币种 \(report.reportingCurrency.isoCode)"
    }

    static func fields(for report: PeriodicReport) -> [String] {
        [
            report.kind.title,
            report.period.displayText,
            report.status.title,
            currencyLabel(for: report),
            "修订 \(report.sourceLedgerRevision)",
            report.monthEndBaselineID?.uuidString ?? "",
            report.monthEndBaselineID == nil
                ? "月末基线不可用"
                : "月末财务基线"
        ]
    }

    static func reconciledSelection(
        current: String?,
        preferred: String?,
        visibleIDs: [String]
    ) -> String? {
        if let preferred, visibleIDs.contains(preferred) { return preferred }
        if let current, visibleIDs.contains(current) { return current }
        return visibleIDs.first
    }
}

enum FinancialReviewMonthRoute {
    static func defaultSelectedMonth(
        asOf referenceDate: Date,
        timeZone: TimeZone = .current
    ) -> Date {
        var calendar = Calendar(
            identifier: .gregorian
        )
        calendar.timeZone = timeZone
        let currentMonth = calendar.date(
            from: calendar.dateComponents(
                [.year, .month],
                from: referenceDate
            )
        )
        return currentMonth.flatMap {
            calendar.date(
                byAdding: .month,
                value: -1,
                to: $0
            )
        } ?? referenceDate
    }

    static func period(
        for selectedMonth: Date,
        asOf referenceDate: Date,
        timeZone: TimeZone = .current
    ) throws -> FinancialReviewPeriod {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let monthComponents = calendar.dateComponents(
            [.year, .month],
            from: selectedMonth
        )
        guard let startDate = calendar.date(from: monthComponents),
              startDate <= referenceDate,
              let nextMonth = calendar.date(
                  byAdding: .month,
                  value: 1,
                  to: startDate
              ),
              nextMonth <= referenceDate,
              let monthEndDate = calendar.date(
                  byAdding: .day,
                  value: -1,
                  to: nextMonth
              ),
              let start = BusinessDateValidator.supportedComponents(
                  for: startDate,
                  calendar: calendar
              ),
              let end = BusinessDateValidator.supportedComponents(
                  for: monthEndDate,
                  calendar: calendar
              ) else {
            throw FinancialReviewSessionError.invalidPeriod
        }
        return try FinancialReviewPeriod(
            start: FinancialDate(
                year: start.year,
                month: start.month,
                day: start.day
            ),
            end: FinancialDate(
                year: end.year,
                month: end.month,
                day: end.day
            )
        )
    }
}

struct PeriodicReportsView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let diagnostics: LocalDiagnosticsController?
    let query: String
    let session: WorkspaceSession
    let onOpenFinancialReview:
        (FinancialReviewPeriod) -> Void

    @State private var selectedKind: PeriodicReportKind = .monthly
    @State private var isGenerating = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @State private var exportDocument: PeriodicReportMarkdownDocument?
    @State private var showExporter = false
    @State private var showsBaselines = false

    private var allReports: [PeriodicReport] {
        snapshot.reportHistory.reports.reversed()
    }

    private var reports: [PeriodicReport] {
        allReports.filter {
            WorkspaceSearch.matches(
                query: query,
                fields: PeriodicReportSearch.fields(for: $0)
            )
        }
    }

    private var selectedReport: PeriodicReport? {
        reports.first {
            $0.id
                == session
                    .selectedPeriodicReportID?
                    .rawValue
        } ?? reports.first
    }

    private var reportSelection:
        Binding<String?>
    {
        Binding(
            get: {
                session
                    .selectedPeriodicReportID?
                    .rawValue
            },
            set: { id in
                session.selectPeriodicReport(
                    id: id.map {
                        PeriodicReportTargetID(
                            rawValue: $0
                        )
                    }
                )
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            if let message = errorMessage ?? statusMessage {
                Label(
                    message,
                    systemImage: errorMessage == nil
                        ? "checkmark.circle"
                        : "exclamationmark.triangle"
                )
                .font(.callout)
                .foregroundStyle(
                    errorMessage == nil ? .green : .red
                )
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
                Divider()
            }
            if reports.isEmpty {
                if allReports.isEmpty {
                    emptyState
                } else {
                    searchEmptyState
                }
            } else {
                HSplitView {
                    reportList
                        .frame(minWidth: 240, idealWidth: 280, maxWidth: 330)
                    if let selectedReport {
                        PeriodicReportDetailView(
                            report: selectedReport,
                            monthEndBaseline:
                                selectedReport
                                    .monthEndBaselineID.flatMap {
                                        id in
                                        snapshot
                                            .monthEndBaselineHistory
                                            .baselines.first {
                                                $0.id == id
                                            }
                                    }
                        )
                            .frame(minWidth: 560)
                    }
                }
            }
        }
        .navigationTitle(AppSection.reports.title)
        .toolbar {
            ToolbarItemGroup {
                Picker("报告类型", selection: $selectedKind) {
                    ForEach(PeriodicReportKind.allCases, id: \.self) {
                        Text($0.title).tag($0)
                    }
                }
                .frame(width: 140)
                Button {
                    showsBaselines = true
                } label: {
                    Label(
                        "月末基线…",
                        systemImage: "calendar.badge.checkmark"
                    )
                }
                Button {
                    generateReport()
                } label: {
                    Label("生成报告…", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(isGenerating)
                Button {
                    exportSelectedReport()
                } label: {
                    Label("导出…", systemImage: "square.and.arrow.up")
                }
                .disabled(selectedReport == nil || isGenerating)
            }
        }
        .onAppear { reconcileSelection() }
        .onChange(of: query) { _, _ in reconcileSelection() }
        .onChange(of: snapshot.reportHistory.reports.map(\.id)) { _, _ in
            reconcileSelection()
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .plainText,
            defaultFilename: selectedReport.map(defaultFilename) ?? "Prism-Report.md"
        ) { result in
            exportDocument = nil
            switch result {
            case .success:
                statusMessage = "报告 Markdown 已导出。"
            case .failure(let error):
                let cocoa = error as NSError
                if !(cocoa.domain == NSCocoaErrorDomain
                     && cocoa.code == NSUserCancelledError) {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .sheet(isPresented: $showsBaselines) {
            MonthEndBaselineManagerView(
                store: store,
                query: query,
                onOpenFinancialReview:
                    onOpenFinancialReview
            )
            .frame(minWidth: 920, minHeight: 620)
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("尚无周期报告", systemImage: "doc.text.magnifyingglass")
        } description: {
            Text("第一份报告会归档当前事实并明确标记“缺少基线”。以后再次生成同类报告时，Prism 才会比较净资产、现金流、目标和配置变化。")
        } actions: {
            Button("生成第一份月报") {
                selectedKind = .monthly
                generateReport()
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var searchEmptyState: some View {
        ContentUnavailableView(
            "没有匹配的周期报告",
            systemImage: "doc.text.magnifyingglass",
            description: Text("尝试更短的报告类型、日期、状态、币种或修订号。")
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var reportList: some View {
        List(selection: reportSelection) {
            ForEach(reports) { report in
                let currencyLabel = PeriodicReportSearch.currencyLabel(for: report)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(report.kind.title, systemImage: report.kind.systemImage)
                            .font(.headline)
                        Spacer()
                        Circle()
                            .fill(report.status.tint)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                    }
                    Text(report.period.displayText)
                        .font(.subheadline)
                    Text(report.status.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(report.status.tint)
                    Text(
                        "\(currencyLabel) · 修订 \(report.sourceLedgerRevision) · "
                            + report.generatedAt.formatted(
                                date: .abbreviated,
                                time: .shortened
                            )
                    )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 5)
                .tag(report.id)
                .accessibilityElement(children: .combine)
            }
        }
        .listStyle(.sidebar)
    }

    private func generateReport() {
        guard !isGenerating else { return }
        isGenerating = true
        errorMessage = nil
        statusMessage = nil
        let generatedAt = max(Date(), snapshot.updatedAt, referenceDate)
        let existingReportIDs = Set(snapshot.reportHistory.reports.map(\.id))
        Task { @MainActor in
            defer { isGenerating = false }
            let saved = await store.generatePeriodicReport(
                kind: selectedKind,
                at: generatedAt,
                timeZone: .current
            )
            diagnostics?.enqueueRecord(
                event: .periodicReportGenerated,
                result: saved ? .succeeded : .failed,
                failure: saved ? nil : .validationFailed
            )
            if saved {
                let matching = store.snapshot?.reportHistory.reports.reversed().first {
                    $0.kind == selectedKind
                        && $0.reportingCurrency == snapshot.reportingCurrency
                }
                let visibleIDs = store.snapshot?.reportHistory.reports.reversed()
                    .filter {
                        WorkspaceSearch.matches(
                            query: query,
                            fields: PeriodicReportSearch.fields(for: $0)
                        )
                    }
                    .map(\.id) ?? reports.map(\.id)
                let selectedReportID =
                    PeriodicReportSearch.reconciledSelection(
                        current:
                            session
                                .selectedPeriodicReportID?
                                .rawValue,
                        preferred: matching?.id,
                        visibleIDs: visibleIDs
                    )
                session.selectPeriodicReport(
                    id: selectedReportID.map {
                        PeriodicReportTargetID(
                            rawValue: $0
                        )
                    }
                )
                if let matching, existingReportIDs.contains(matching.id) {
                    statusMessage = "\(selectedKind.title)事实未变化，无需重复归档。"
                } else {
                    statusMessage = "\(selectedKind.title)已归档到加密账本。"
                }
            } else {
                errorMessage = store.lastError?.userFacingDescription
                    ?? "报告生成失败，账本未被更改。"
            }
        }
    }

    private func exportSelectedReport() {
        guard let selectedReport else { return }
        do {
            exportDocument = PeriodicReportMarkdownDocument(
                data: try PeriodicReportMarkdownExporter().export(selectedReport)
            )
            errorMessage = nil
            statusMessage = nil
            showExporter = true
        } catch {
            errorMessage = "报告过大或无法编码，未创建导出文件。"
        }
    }

    private func reconcileSelection() {
        let selectedReportID =
            PeriodicReportSearch.reconciledSelection(
            current:
                session
                    .selectedPeriodicReportID?
                    .rawValue,
            preferred: nil,
            visibleIDs: reports.map(\.id)
        )
        session.selectPeriodicReport(
            id: selectedReportID.map {
                PeriodicReportTargetID(
                    rawValue: $0
                )
            }
        )
    }

    private func defaultFilename(_ report: PeriodicReport) -> String {
        "Prism-\(report.kind.rawValue)-\(report.period.end.year)-\(String(format: "%02d", report.period.end.month)).md"
    }
}

private struct PeriodicReportDetailView: View {
    let report: PeriodicReport
    let monthEndBaseline:
        MonthEndFinancialBaseline?

    private var evidence:
        PeriodicReportEvidencePresentation {
        PeriodicReportEvidencePresentation(
            report: report
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                reportHeader
                metricGrid
                monthEndBaselineSection
                cashSafetySection
                longTermSection
                if let comparison = report.comparison {
                    comparisonSection(comparison)
                }
                goalsSection
                allocationSection
                if report.kind == .annual { riskSection }
                qualitySection
                gapsSection
                Text("本报告只引用生成时的本地账本证据，不代表交易建议；来源修订 \(report.sourceLedgerRevision)，公式 \(report.formulaVersion)。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Label(
                    "导出的 Markdown 是未加密明文，请只保存到可信位置。",
                    systemImage: "lock.open.trianglebadge.exclamationmark"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder private var monthEndBaselineSection:
        some View {
        if let baseline = monthEndBaseline {
            ReportSection(
                title: "月末财务基线",
                symbol: "calendar.badge.checkmark"
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent(
                        "版本",
                        value: "v\(baseline.version)"
                    )
                    LabeledContent(
                        "状态",
                        value:
                            baseline.status == .complete
                            ? "完整"
                            : "覆盖不足"
                    )
                    LabeledContent(
                        "覆盖率",
                        value:
                            "\(NSDecimalNumber(decimal: baseline.coverage.coverageRatio * 100).stringValue)%"
                    )
                    LabeledContent(
                        "对象",
                        value:
                            "\(baseline.coverage.convertedObjectCount) / \(baseline.coverage.objectCount)"
                    )
                    Text(
                        "基线 \(baseline.id.uuidString) · 截止 \(PeriodicReportDatePresentation.day(baseline.cutoff)) · 来源账本版本 \(baseline.sourceLedgerRevision)"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        } else if report.kind == .monthly {
            ReportSection(
                title: "月末财务基线",
                symbol: "calendar.badge.exclamationmark"
            ) {
                Text("没有兼容基线；本报告不能作为可追溯的月末比较依据。")
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private var cashSafetySection:
        some View {
        if let notice = evidence.cashSafetyNotice {
            ReportSection(
                title: "90 天现金安全",
                symbol:
                    "exclamationmark.triangle"
            ) {
                Label(
                    notice,
                    systemImage:
                        "eye.slash"
                )
                .foregroundStyle(.orange)
            }
        } else if let cash = evidence.cashSafetyFact {
            ReportSection(
                title: "90 天现金安全",
                symbol: "chart.line.uptrend.xyaxis"
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent(
                        "最低余额区间",
                        value:
                            "\(money(cash.minimumLowerBalance)) – \(money(cash.minimumUpperBalance))"
                    )
                    LabeledContent(
                        "最低余额日",
                        value:
                            cash.minimumBalanceDate
                                .displayText
                    )
                    LabeledContent(
                        "最早总体不足",
                        value:
                            cash.earliestShortfallDate?
                                .displayText ?? "未识别"
                    )
                    LabeledContent(
                        "受影响账户",
                        value:
                            "\(cash.affectedAccountCount)"
                    )
                    Text(
                        "预测 \(cash.forecastID.uuidString) · 来源账本版本 \(cash.sourceLedgerRevision) · \(cash.formulaVersion)"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Text(
                        "账户不足仅表示资金位置需要复核，不等同于总体资金不足；报告不假设会执行转账。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder private var longTermSection:
        some View {
        if let notice = evidence.longTermNotice {
            ReportSection(
                title: "长期财富覆盖",
                symbol:
                    "exclamationmark.triangle"
            ) {
                Label(
                    notice,
                    systemImage:
                        "eye.slash"
                )
                .foregroundStyle(.orange)
            }
        } else if let wealth = evidence.longTermFact {
            ReportSection(
                title: "长期财富覆盖",
                symbol: "chart.xyaxis.line"
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent(
                        "退休时名义净资产",
                        value:
                            money(
                                wealth
                                    .retirementNominalNetWorth
                            )
                    )
                    LabeledContent(
                        "退休时实际购买力",
                        value:
                            money(
                                wealth
                                    .retirementRealNetWorth
                            )
                    )
                    LabeledContent(
                        "最早资金不足",
                        value: wealth
                            .earliestShortfallYear
                            .map(String.init) ?? "未识别"
                    )
                    LabeledContent(
                        "终点名义 / 实际余额",
                        value:
                            "\(money(wealth.endingNominalNetWorth)) / \(money(wealth.endingRealNetWorth))"
                    )
                    LabeledContent(
                        "变化来源",
                        value: wealth.comparisonMode.map {
                            $0 == .assumptionChange
                                ? "假设变化"
                                : "财务事实变化"
                        } ?? "无兼容对照"
                    )
                    Text(
                        "投影 \(wealth.projectionID.uuidString) · 情景 \(wealth.scenarioVersionID.uuidString) · 基线 \(wealth.baselineID.uuidString)"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Text(
                        "报告冻结引用已有投影，不重新计算，也不对差异作市场、执行或行为归因。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var reportHeader: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: report.kind.systemImage)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.blue)
                .frame(width: 58, height: 58)
                .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 5) {
                Text("Prism \(report.kind.title)")
                    .font(.largeTitle.weight(.bold))
                Text(report.period.displayText)
                    .font(.title3)
                Text("生成于 \(report.generatedAt.formatted(date: .long, time: .shortened))")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(report.status.title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(report.status.tint)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(report.status.tint.opacity(0.1), in: Capsule())
        }
    }

    private var metricGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
            ReportMetricCard(title: "净资产", value: money(report.snapshot.netWorth), symbol: "sum")
            ReportMetricCard(title: "总资产", value: money(report.snapshot.totalAssets), symbol: "building.columns")
            ReportMetricCard(title: "总负债", value: money(report.snapshot.totalLiabilities), symbol: "creditcard")
            ReportMetricCard(title: "月度净现金流", value: money(report.snapshot.netCashFlow), symbol: "arrow.left.arrow.right")
            ReportMetricCard(
                title: "应急资金覆盖",
                value: report.snapshot.emergencyFundMonths.map {
                    "\(decimal($0)) 个月"
                } ?? "不可用",
                symbol: "lifepreserver"
            )
        }
    }

    private func comparisonSection(_ comparison: PeriodicReportComparison) -> some View {
        ReportSection(title: "与归档基线比较", symbol: "arrow.triangle.2.circlepath") {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("净资产变化", value: money(comparison.netWorthChange))
                LabeledContent("月度净现金流变化", value: money(comparison.netCashFlowChange))
                ForEach(comparison.goalPreparedChanges, id: \.goalID) { change in
                    LabeledContent("目标 · \(change.name)", value: money(change.change))
                }
                ForEach(comparison.allocationWeightChanges, id: \.category) { change in
                    LabeledContent(
                        "\(change.category.displayName)占比变化",
                        value: percent(change.change)
                    )
                }
                Label(
                    "只有两份归档事实的差值；没有执行记录时不归因于市场、现金流或用户操作。",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var goalsSection: some View {
        ReportSection(title: "目标进度", symbol: "target") {
            if report.snapshot.goals.isEmpty {
                Text("尚未记录目标。")
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(report.snapshot.goals, id: \.goalID) { goal in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(goal.name).fontWeight(.semibold)
                                Spacer()
                                Text(goal.targetDate.displayText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            ProgressView(
                                value: progress(goal.preparedAmount, goal.targetAmount)
                            )
                            Text("已准备 \(money(goal.preparedAmount)) / \(money(goal.targetAmount))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var allocationSection: some View {
        ReportSection(title: report.kind == .quarterly ? "类别再平衡复核" : "资产配置", symbol: "chart.pie") {
            if report.snapshot.allocations.isEmpty {
                Text("缺少策略、估值或汇率，无法生成类别配置。")
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(report.snapshot.allocations, id: \.category) { item in
                        HStack {
                            Text(item.category.displayName)
                            Spacer()
                            Text(percent(item.currentWeight)).monospacedDigit()
                            Text(item.status.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(item.status.tint)
                                .frame(width: 70, alignment: .trailing)
                        }
                    }
                    if report.kind == .quarterly {
                        Text("调整金额仅到资产类别边界与目标，不包含具体证券或交易动作。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var riskSection: some View {
        ReportSection(title: "风险画像", symbol: "gauge.with.dots.needle.67percent") {
            if let risk = report.snapshot.riskProfile {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow { Text("承受能力").foregroundStyle(.secondary); Text("\(risk.riskCapacityScore)") }
                    GridRow { Text("风险意愿").foregroundStyle(.secondary); Text("\(risk.riskWillingnessScore)") }
                    GridRow { Text("投资期限").foregroundStyle(.secondary); Text("\(risk.investmentHorizonYears) 年") }
                    GridRow { Text("流动性需求").foregroundStyle(.secondary); Text("\(risk.liquidityNeedScore)") }
                    GridRow { Text("最大可接受回撤").foregroundStyle(.secondary); Text(percent(risk.maximumAcceptableDrawdown)) }
                }
            } else {
                Text("尚未保存风险画像。")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var qualitySection: some View {
        ReportSection(title: "数据质量", symbol: "checkmark.shield") {
            HStack(spacing: 24) {
                qualityCount("严重", report.snapshot.dataQuality.criticalCount, .red)
                qualityCount("警告", report.snapshot.dataQuality.warningCount, .orange)
                qualityCount("提示", report.snapshot.dataQuality.infoCount, .blue)
            }
        }
    }

    private var gapsSection: some View {
        ReportSection(title: "数据缺口与限制", symbol: "exclamationmark.triangle") {
            if report.dataGaps.isEmpty {
                Label("没有已识别缺口。", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(report.dataGaps, id: \.self) { gap in
                        Label(gap.title, systemImage: gap.systemImage)
                            .foregroundStyle(
                                gap == .criticalDataQuality
                                    || gap == .netWorthUnavailable ? .red : .orange
                            )
                    }
                }
            }
        }
    }

    private func qualityCount(_ label: String, _ count: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(count.formatted()).font(.title2.bold()).foregroundStyle(color)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func money(_ value: Money?) -> String {
        guard let value else { return "不可用" }
        return "\(decimal(value.amount)) \(value.currency.isoCode)"
    }

    private func money(_ value: Money) -> String { money(Optional(value)) }

    private func decimal(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    private func percent(_ value: Decimal) -> String {
        var value = value
        var hundred = Decimal(100)
        var result = Decimal()
        _ = NSDecimalMultiply(&result, &value, &hundred, .bankers)
        return "\(decimal(result))%"
    }

    private func progress(_ prepared: Money, _ target: Money) -> Double {
        guard target.amount > .zero else { return 0 }
        return min(max(
            NSDecimalNumber(decimal: prepared.amount).doubleValue
                / NSDecimalNumber(decimal: target.amount).doubleValue,
            0
        ), 1)
    }
}

private struct MonthEndBaselineManagerView: View {
    let store: AppStore
    let query: String
    let onOpenFinancialReview:
        (FinancialReviewPeriod) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedMonth =
        FinancialReviewMonthRoute
            .defaultSelectedMonth(
                asOf: Date()
            )
    @State private var reportingCurrency: Currency = .cny
    @State private var selection: UUID?
    @State private var isSaving = false
    @State private var message: String?
    @State private var canGenerateReport = false
    @State private var pendingReportBaselineID:
        UUID?

    private var baselines: [MonthEndFinancialBaseline] {
        let values = store.snapshot?
            .monthEndBaselineHistory.baselines.reversed()
            ?? []
        return values.filter {
            WorkspaceSearch.matches(
                query: query,
                fields: [
                    $0.id.uuidString,
                    PeriodicReportDatePresentation.month($0.cutoff),
                    $0.reportingCurrency.isoCode,
                    $0.status == .complete
                        ? "完整"
                        : "覆盖不足",
                    "v\($0.version)",
                ] + $0.assets.map(\.asset.name)
                    + $0.liabilities.map(\.liability.name)
            )
        }
    }

    private var selected:
        MonthEndFinancialBaseline? {
        baselines.first { $0.id == selection }
            ?? baselines.first
    }

    private var selectedReviewSession:
        FinancialReviewSession? {
        guard let period = selectedReviewPeriod else {
            return nil
        }
        return store.snapshot?
            .financialReviewSessionHistory
            .sessions.reversed().first {
                $0.period == period
            }
    }

    private var selectedReviewPeriod:
        FinancialReviewPeriod?
    {
        try? FinancialReviewMonthRoute.period(
            for: selectedMonth,
            asOf: Date()
        )
    }

    private var selectedReviewProgress:
        FinancialReviewProgress? {
        guard let snapshot = store.snapshot,
              let session =
                selectedReviewSession else {
            return nil
        }
        return snapshot
            .financialReviewProgress(for: session)
    }

    private var selectedReviewIsCurrent:
        Bool {
        guard let snapshot = store.snapshot,
              let session =
                selectedReviewSession else {
            return false
        }
        return session.status == .completed
            && session.completionLedgerRevision
                == snapshot.revision
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("月末财务基线")
                        .font(.title2.weight(.semibold))
                    Text("选择已结束月份与报告币种；系统自动使用该月最后一天。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                DatePicker(
                    "截止月份",
                    selection: $selectedMonth,
                    displayedComponents: [.date]
                )
                .frame(width: 210)
                LabeledContent(
                    "报告币种",
                    value:
                        reportingCurrency
                            .isoCode
                )
                .fixedSize()
                .help(
                    "月末基线与周期报告统一使用当前账本报告币种；如需变更，请先到设置中修改。"
                )
                Button(
                    selectedReviewSession == nil
                        || (
                            selectedReviewSession?
                                .status
                                == .completed
                            && !selectedReviewIsCurrent
                        )
                        ? "开始所选月复核"
                        : "查看复核进度"
                ) {
                    startOrExplainReview()
                }
                .disabled(
                    isSaving
                        || selectedReviewPeriod
                            == nil
                )
                .help(
                    selectedReviewPeriod == nil
                        ? "所选月份尚未结束；请等待月末结束，或选择上一个已结束月份。"
                        : "打开所选月份的财务复核。"
                )
                Button("冻结新基线") {
                    freeze(correcting: nil)
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    isSaving
                        || selectedReviewPeriod
                            == nil
                        || !selectedReviewIsCurrent
                )
                .help(freezeReadinessMessage)
                Button("关闭") { dismiss() }
            }
            .padding()
            reviewReadinessBar
            Divider()
            HSplitView {
                List(selection: $selection) {
                    ForEach(baselines) { baseline in
                        VStack(
                            alignment: .leading,
                            spacing: 4
                        ) {
                            Text(
                                "\(PeriodicReportDatePresentation.month(baseline.cutoff)) · \(baseline.reportingCurrency.isoCode) · v\(baseline.version)"
                            )
                            .font(.headline)
                            Text(
                                "\(baseline.status == .complete ? "完整" : "覆盖不足") · 覆盖 \(NSDecimalNumber(decimal: baseline.coverage.coverageRatio * 100).stringValue)%"
                            )
                            .font(.caption)
                            .foregroundStyle(
                                baseline.status == .complete
                                    ? .green : .orange
                            )
                            if store.snapshot?
                                .monthEndBaselineHistory
                                .isSuperseded(
                                    baseline.id
                                ) == true {
                                Text("已被更正版取代")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                        .tag(baseline.id)
                    }
                }
                .frame(minWidth: 300)
                if let selected {
                    baselineDetail(selected)
                        .frame(minWidth: 500)
                } else {
                    ContentUnavailableView(
                        "尚无月末基线",
                        systemImage:
                            "calendar.badge.plus"
                    )
                }
            }
            if let message {
                HStack {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if canGenerateReport {
                        Button("生成月度周期报告") {
                            generateMonthlyReport()
                        }
                        .buttonStyle(
                            .borderedProminent
                        )
                        .disabled(isSaving)
                    }
                }
                .padding(8)
            }
        }
        .onAppear {
            reportingCurrency =
                store.snapshot?.reportingCurrency ?? .cny
            selection = baselines.first?.id
        }
    }

    @ViewBuilder
    private var reviewReadinessBar:
        some View {
        if selectedReviewPeriod == nil {
            Text(
                "所选月份尚未结束，复核范围仍会变化，暂不能开始复核或冻结月末基线。请选择上一个已结束月份。"
            )
            .font(.caption)
            .foregroundStyle(.orange)
            .frame(
                maxWidth: .infinity,
                alignment: .leading
            )
            .padding(.horizontal)
            .padding(.bottom, 10)
        } else if let session = selectedReviewSession,
           let progress = selectedReviewProgress {
            VStack(
                alignment: .leading,
                spacing: 5
            ) {
                HStack {
                    Label(
                        session.status == .completed
                            && !selectedReviewIsCurrent
                            ? "账本已变化，需要重新复核"
                            : session.status == .completed
                            ? "本月财务复核已完成"
                            : session.status == .paused
                                ? "本月财务复核已暂停"
                                : "本月财务复核进行中",
                        systemImage:
                            session.status == .completed
                                && !selectedReviewIsCurrent
                                ? "arrow.clockwise.circle"
                                :
                            session.status == .completed
                                ? "checkmark.seal.fill"
                                : "checklist"
                    )
                    .foregroundStyle(
                        session.status == .completed
                            && !selectedReviewIsCurrent
                            ? Color.orange
                            :
                        session.status == .completed
                            ? Color.green
                            : Color.blue
                    )
                    Spacer()
                    Text(
                        "\(progress.completedCount)/\(progress.totalCount) 项证据齐备"
                    )
                    .monospacedDigit()
                }
                ProgressView(
                    value: Double(
                        progress.completedCount
                    ),
                    total: Double(
                        max(progress.totalCount, 1)
                    )
                )
                Text(
                    session.status == .completed
                        && !selectedReviewIsCurrent
                        ? "这次完成记录对应旧账本版本，不能用于新建或更正基线。请重新复核所选月份。"
                        : reviewRemainingDescription(
                            progress
                        )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.bottom, 10)
        } else {
            Text(
                "冻结前请先开始所选月份的财务复核；系统会固定当期到期的账户、未归属资产和负债范围。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(
                maxWidth: .infinity,
                alignment: .leading
            )
            .padding(.horizontal)
            .padding(.bottom, 10)
        }
    }

    private func baselineDetail(
        _ baseline: MonthEndFinancialBaseline
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(
                    "\(PeriodicReportDatePresentation.month(baseline.cutoff)) 月末基线"
                )
                .font(.title2.weight(.bold))
                LabeledContent(
                    "净资产",
                    value: MoneyFormatter().string(
                        from: baseline.coverage.netWorth
                    )
                )
                LabeledContent(
                    "对象覆盖",
                    value:
                        "\(baseline.coverage.convertedObjectCount) / \(baseline.coverage.objectCount)"
                )
                LabeledContent(
                    "来源修订",
                    value:
                        "\(baseline.sourceLedgerRevision)"
                )
                LabeledContent(
                    "公式",
                    value: baseline.formulaVersion
                )
                if store.snapshot?
                    .monthEndBaselineHistory
                    .isSuperseded(baseline.id) != true {
                    if currentCompletedReviewSession(
                        cutoff: baseline.cutoff
                    ) != nil {
                        Button("基于当前账本创建更正版") {
                            freeze(
                                correcting:
                                    baseline.id,
                                cutoffOverride:
                                    baseline.cutoff
                            )
                        }
                        .disabled(isSaving)
                    } else {
                        Button("重新复核后再更正") {
                            openReview(
                                cutoff:
                                    baseline.cutoff
                            )
                        }
                        .help(
                            "账本在上次复核后已经变化；先重新完成该月份复核，才能创建更正版。"
                        )
                        .disabled(isSaving)
                    }
                    Button("生成或更新该月报告") {
                        generateMonthlyReport(
                            baselineID:
                                baseline.id
                        )
                    }
                    .disabled(isSaving)
                }
                Divider()
                Text("对象证据").font(.headline)
                ForEach(baseline.assets) { fact in
                    baselineFact(
                        name: fact.asset.name,
                        status: fact.status,
                        evidenceDate: fact.evidenceDate,
                        value: fact.valuation?.value
                    )
                }
                ForEach(baseline.liabilities) { fact in
                    baselineFact(
                        name: fact.liability.name,
                        status: fact.status,
                        evidenceDate: fact.evidenceDate,
                        value: fact.observation?.balance
                    )
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func baselineFact(
        name: String,
        status: MonthEndObjectStatus,
        evidenceDate: FinancialDate?,
        value: Money?
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name)
                Spacer()
                Text(objectStatus(status))
                    .foregroundStyle(
                        status == .reconciled
                            || status == .confirmed
                            || status == .notDue
                            ? .green : .orange
                    )
            }
            Text(
                "\(evidenceDate.map(PeriodicReportDatePresentation.day) ?? "无证据日期") · \(value.map { MoneyFormatter().string(from: $0) } ?? "无可用金额")"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var freezeReadinessMessage:
        String {
        guard selectedReviewPeriod != nil else {
            return "所选月份尚未结束；请等待月末结束，或选择上一个已结束月份。"
        }
        guard let session =
                selectedReviewSession else {
            return "请先开始所选月份的财务复核。"
        }
        guard session.status == .completed else {
            return "还有对象缺少本期证据；全部完成后才能冻结。"
        }
        guard selectedReviewIsCurrent else {
            return "账本在上次完成复核后已经变化；请重新复核所选月份，再冻结或更正基线。"
        }
        return "本期复核已完成，可以冻结完整月末基线。"
    }

    private func startOrExplainReview() {
        guard let period =
                selectedReviewPeriod else {
            message = "无法确定所选月份。"
            return
        }
        dismiss()
        onOpenFinancialReview(period)
    }

    private func reviewRemainingDescription(
        _ progress: FinancialReviewProgress
    ) -> String {
        guard !progress.remainingSubjects
                .isEmpty else {
            return "全部必要范围均已取得证据。"
        }
        let names = progress.remainingSubjects
            .map(reviewSubjectLabel)
        return "仍需 \(names.count) 项："
            + names.joined(separator: "、")
            + "。可靠的已完成事实仍会参与分析，但不会把部分复核显示为全部完成。"
    }

    private func reviewSubjectLabel(
        _ subject: FinancialReviewSubject
    ) -> String {
        guard let snapshot = store.snapshot else {
            return "未知对象"
        }
        switch subject.kind {
        case .account:
            return "账户“"
                + (snapshot.accounts.first {
                    $0.id == subject.id
                }?.name ?? "已归档或缺失")
                + "”"
        case .asset:
            return "资产“"
                + (snapshot.portfolio.assets.first {
                    $0.id == subject.id
                }?.name ?? "已归档或缺失")
                + "”"
        case .liability:
            return "负债“"
                + (snapshot.portfolio.liabilities.first {
                    $0.id == subject.id
                }?.name ?? "已归档或缺失")
                + "”"
        }
    }

    private func generateMonthlyReport(
        baselineID: UUID? = nil
    ) {
        guard let baselineID =
                baselineID
                ?? pendingReportBaselineID
                ?? selected?.id else {
            message =
                "请先选择一份仍然有效的月末基线。"
            return
        }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            let generated =
                await store
                    .generatePeriodicReport(
                        kind: .monthly,
                        at: max(
                            Date(),
                            store.snapshot?
                                .updatedAt
                                ?? Date()
                        ),
                        monthEndBaselineID:
                            baselineID
                    )
            if generated {
                message =
                    "月度周期报告已单独生成，并引用刚冻结的月末基线；报告仍会披露覆盖边界和不可归因限制。"
                canGenerateReport = false
            } else {
                message = store.lastError?
                    .userFacingDescription
                    ?? "周期报告未生成。"
            }
        }
    }

    private func freeze(
        correcting baselineID: UUID?,
        cutoffOverride:
            FinancialDate? = nil
    ) {
        guard !isSaving else { return }
        do {
            guard selectedReviewPeriod
                    != nil else {
                message =
                    "所选月份尚未结束，暂不能复核或冻结月末基线。"
                return
            }
            let cutoff = try cutoffOverride
                ?? monthEnd(for: selectedMonth)
            guard cutoff.utcStartDate <= Date() else {
                message = "不能冻结未来月份。"
                return
            }
            guard let reviewSessionID =
                    currentCompletedReviewSession(
                        cutoff: cutoff
                    )?.id else {
                message =
                    "账本当前版本还没有该月的完整复核。请先重新复核，再冻结或更正基线。"
                return
            }
            isSaving = true
            message = nil
            Task { @MainActor in
                defer { isSaving = false }
                let saved = await store
                    .freezeMonthEndBaseline(
                        cutoff: cutoff,
                        reportingCurrency:
                            reportingCurrency,
                        correcting: baselineID,
                        reviewSessionID:
                            reviewSessionID,
                        timeZone: .current,
                        at: max(
                            Date(),
                            store.snapshot?.updatedAt
                                ?? Date()
                        )
                    )
                if saved {
                    let savedID = store.snapshot?
                        .monthEndBaselineHistory
                        .effective(
                            cutoff: cutoff,
                            reportingCurrency:
                                reportingCurrency
                        )?.id
                    selection = savedID
                    pendingReportBaselineID =
                        savedID
                    message = baselineID == nil
                        ? "月末基线已冻结。"
                        : "更正版月末基线已冻结。"
                    canGenerateReport = true
                } else {
                    message = store.lastError?
                        .userFacingDescription
                        ?? "月末基线未保存。"
                }
            }
        } catch {
            message = "无法确定所选月份的月末日期。"
        }
    }

    private func currentCompletedReviewSession(
        cutoff: FinancialDate
    ) -> FinancialReviewSession? {
        guard let snapshot = store.snapshot
        else {
            return nil
        }
        return snapshot
            .financialReviewSessionHistory
            .sessions.reversed().first {
                $0.period.end == cutoff
                    && $0.status
                        == .completed
                    && $0
                        .completionLedgerRevision
                        == snapshot.revision
            }
    }

    private func openReview(
        cutoff: FinancialDate
    ) {
        guard let period =
                try? FinancialReviewPeriod(
                    start:
                        FinancialDate(
                            year: cutoff.year,
                            month:
                                cutoff.month,
                            day: 1
                        ),
                    end: cutoff
                ) else {
            message =
                "无法确定该基线对应的复核月份。"
            return
        }
        dismiss()
        onOpenFinancialReview(period)
    }

    private func monthEnd(
        for date: Date
    ) throws -> FinancialDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let components = calendar.dateComponents(
            [.year, .month],
            from: date
        )
        guard let start = calendar.date(from: components),
              let next = calendar.date(
                  byAdding: .month,
                  value: 1,
                  to: start
              ),
              let end = calendar.date(
                  byAdding: .day,
                  value: -1,
                  to: next
              ),
              let result =
                BusinessDateValidator.supportedComponents(
                    for: end,
                    calendar: calendar
                ) else {
            throw MonthEndBaselineError.invalidCutoff
        }
        return try FinancialDate(
            year: result.year,
            month: result.month,
            day: result.day
        )
    }

    private func objectStatus(
        _ status: MonthEndObjectStatus
    ) -> String {
        switch status {
        case .due: "本期到期"
        case .reconciled: "已对账"
        case .confirmed: "本期已确认无变化"
        case .partial: "部分对账"
        case .notDue: "未到期／频率内沿用"
        case .overdue: "已过期"
        case .missing: "缺失"
        }
    }
}

private struct ReportMetricCard: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.blue)
                .frame(width: 34, height: 34)
                .background(.blue.opacity(0.1), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            }
            Spacer()
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(.quaternary) }
        .accessibilityElement(children: .combine)
    }
}

private struct ReportSection<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol)
                .font(.title3.weight(.semibold))
            content
        }
        .padding(17)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(.quaternary) }
    }
}

private extension PeriodicReportKind {
    var title: String {
        switch self {
        case .monthly: "月报"
        case .quarterly: "季报"
        case .annual: "年度回顾"
        }
    }

    var systemImage: String {
        switch self {
        case .monthly: "calendar"
        case .quarterly: "chart.bar.doc.horizontal"
        case .annual: "book.closed"
        }
    }
}

private extension PeriodicReportPeriod {
    var displayText: String {
        PeriodicReportDatePresentation.range(self)
    }
}

private extension FinancialDate {
    var displayText: String {
        PeriodicReportDatePresentation.day(self)
    }
}

private extension PeriodicReportStatus {
    var title: String {
        switch self {
        case .complete: "完整"
        case .partial: "部分可用"
        case .supplementRequired: "需要补充数据"
        }
    }

    var tint: Color {
        switch self {
        case .complete: .green
        case .partial: .orange
        case .supplementRequired: .red
        }
    }
}

private extension AllocationRangeStatus {
    var title: String {
        switch self {
        case .belowMinimum: "低于区间"
        case .withinRange: "区间内"
        case .aboveMaximum: "高于区间"
        }
    }

    var tint: Color { self == .withinRange ? .green : .orange }
}

private extension PeriodicReportDataGap {
    var title: String {
        switch self {
        case .baselineMissing: "缺少同类归档基线，暂不能计算期间变化。"
        case .netWorthUnavailable: "估值或汇率不完整，净资产不可用。"
        case .cashFlowMissing: "缺少可用现金流资料。"
        case .emergencyFundUnavailable: "应急资金覆盖不可用。"
        case .allocationUnavailable: "类别配置缺少策略、估值或汇率证据。"
        case .riskProfileMissing: "缺少风险画像。"
        case .staleData: "部分估值已过期。"
        case .criticalDataQuality: "存在严重数据质量问题，应先补数。"
        case .changeAttributionUnavailable: "证据不足，不能区分市场、现金流与用户操作影响。"
        case .planExecutionEvidenceMissing: "没有手工计划执行记录，无法评估执行效果。"
        case .monthEndBaselineMissing:
            "缺少兼容的月末财务基线，月末事实不可比较。"
        case .monthEndBaselineIncomplete:
            "月末财务基线覆盖不足，结果仅反映已覆盖事实。"
        case .cashSafetyForecastMissing:
            "已有现金事项，但缺少兼容的 90 天现金安全预测。"
        case .cashSafetyForecastIncomplete:
            "现金安全预测存在基线、估值或汇率缺口。"
        case .longTermProjectionMissing:
            "主要长期情景缺少兼容投影。"
        case .longTermProjectionIncomplete:
            "长期投影存在基线或换算证据缺口。"
        }
    }

    var systemImage: String {
        switch self {
        case .criticalDataQuality, .netWorthUnavailable: "xmark.octagon.fill"
        case .baselineMissing,
             .monthEndBaselineMissing,
             .cashSafetyForecastMissing,
             .longTermProjectionMissing:
            "clock.arrow.circlepath"
        default: "exclamationmark.triangle"
        }
    }
}
