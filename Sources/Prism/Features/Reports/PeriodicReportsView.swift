import SwiftUI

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

struct PeriodicReportsView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let diagnostics: LocalDiagnosticsController?
    let query: String

    @State private var selectedReportID: String?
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
        reports.first { $0.id == selectedReportID } ?? reports.first
    }

    var body: some View {
        VStack(spacing: 0) {
            reportToolbar
            Divider()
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
                query: query
            )
            .frame(minWidth: 920, minHeight: 620)
        }
    }

    private var reportToolbar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("周期报告")
                    .font(.title2.weight(.semibold))
                Text("归档当前证据后，后续报告才能形成真实比较。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Picker("报告类型", selection: $selectedKind) {
                ForEach(PeriodicReportKind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .frame(width: 150)
            Button {
                showsBaselines = true
            } label: {
                Label(
                    "月末基线…",
                    systemImage:
                        "calendar.badge.checkmark"
                )
            }
            Button {
                generateReport()
            } label: {
                Label("生成报告", systemImage: "doc.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .disabled(isGenerating)
            Button {
                exportSelectedReport()
            } label: {
                Label("导出…", systemImage: "square.and.arrow.up")
            }
            .disabled(selectedReport == nil || isGenerating)
            if isGenerating {
                ProgressView().controlSize(.small)
                    .accessibilityLabel("正在生成报告")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.bar)
        .overlay(alignment: .bottomLeading) {
            if let message = errorMessage ?? statusMessage {
                Label(
                    message,
                    systemImage: errorMessage == nil
                        ? "checkmark.circle" : "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(errorMessage == nil ? .green : .red)
                .padding(.horizontal, 20)
                .offset(y: 18)
            }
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
        List(selection: $selectedReportID) {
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
                selectedReportID = PeriodicReportSearch.reconciledSelection(
                    current: selectedReportID,
                    preferred: matching?.id,
                    visibleIDs: visibleIDs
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
        selectedReportID = PeriodicReportSearch.reconciledSelection(
            current: selectedReportID,
            preferred: nil,
            visibleIDs: reports.map(\.id)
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
                        "基线 \(baseline.id.uuidString) · 截止 \(baseline.cutoff.year)-\(String(format: "%02d", baseline.cutoff.month))-\(String(format: "%02d", baseline.cutoff.day)) · 来源 revision \(baseline.sourceLedgerRevision)"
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
        if let cash = report.cashSafetyFact {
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
                        "预测 \(cash.forecastID.uuidString) · 来源 revision \(cash.sourceLedgerRevision) · \(cash.formulaVersion)"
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
        if let wealth = report.longTermFact {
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

    @Environment(\.dismiss) private var dismiss
    @State private var selectedMonth = Date()
    @State private var reportingCurrency: Currency = .cny
    @State private var selection: UUID?
    @State private var isSaving = false
    @State private var message: String?

    private var baselines: [MonthEndFinancialBaseline] {
        let values = store.snapshot?
            .monthEndBaselineHistory.baselines.reversed()
            ?? []
        return values.filter {
            WorkspaceSearch.matches(
                query: query,
                fields: [
                    $0.id.uuidString,
                    "\($0.cutoff.year)-\(String(format: "%02d", $0.cutoff.month))",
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

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("月末财务基线")
                        .font(.title2.weight(.semibold))
                    Text("选择月份与报告币种；系统自动使用该月最后一天。")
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
                Picker(
                    "报告币种",
                    selection: $reportingCurrency
                ) {
                    ForEach(Currency.allCases, id: \.self) {
                        Text($0.isoCode).tag($0)
                    }
                }
                .frame(width: 120)
                Button("冻结新基线") {
                    freeze(correcting: nil)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving)
                Button("关闭") { dismiss() }
            }
            .padding()
            Divider()
            HSplitView {
                List(selection: $selection) {
                    ForEach(baselines) { baseline in
                        VStack(
                            alignment: .leading,
                            spacing: 4
                        ) {
                            Text(
                                "\(baseline.cutoff.year)-\(String(format: "%02d", baseline.cutoff.month)) · \(baseline.reportingCurrency.isoCode) · v\(baseline.version)"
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
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        }
        .onAppear {
            reportingCurrency =
                store.snapshot?.reportingCurrency ?? .cny
            selection = baselines.first?.id
        }
    }

    private func baselineDetail(
        _ baseline: MonthEndFinancialBaseline
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(
                    "\(baseline.cutoff.year)-\(String(format: "%02d", baseline.cutoff.month)) 月末基线"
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
                    Button("基于当前账本创建更正版") {
                        selectedMonth =
                            baseline.cutoff.utcStartDate
                        reportingCurrency =
                            baseline.reportingCurrency
                        freeze(correcting: baseline.id)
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
                            || status == .notDue
                            ? .green : .orange
                    )
            }
            Text(
                "\(evidenceDate.map { "\($0.year)-\(String(format: "%02d", $0.month))-\(String(format: "%02d", $0.day))" } ?? "无证据日期") · \(value.map { MoneyFormatter().string(from: $0) } ?? "无可用金额")"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func freeze(correcting baselineID: UUID?) {
        guard !isSaving else { return }
        do {
            let cutoff = try monthEnd(for: selectedMonth)
            guard cutoff.utcStartDate <= Date() else {
                message = "不能冻结未来月份。"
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
                        at: max(
                            Date(),
                            store.snapshot?.updatedAt
                                ?? Date()
                        )
                    )
                if saved {
                    selection = store.snapshot?
                        .monthEndBaselineHistory.baselines
                        .last?.id
                    message = baselineID == nil
                        ? "月末基线已冻结。"
                        : "更正版月末基线已冻结。"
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
    var displayText: String { "\(start.displayText) – \(end.displayText)" }
}

private extension FinancialDate {
    var displayText: String {
        String(format: "%04d-%02d-%02d", year, month, day)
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
