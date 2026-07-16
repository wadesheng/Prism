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
            "修订 \(report.sourceLedgerRevision)"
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
                        PeriodicReportDetailView(report: selectedReport)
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                reportHeader
                metricGrid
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
        }
    }

    var systemImage: String {
        switch self {
        case .criticalDataQuality, .netWorthUnavailable: "xmark.octagon.fill"
        case .baselineMissing: "clock.arrow.circlepath"
        default: "exclamationmark.triangle"
        }
    }
}
