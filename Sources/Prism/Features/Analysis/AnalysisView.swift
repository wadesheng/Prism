import Charts
import SwiftUI

struct AnalysisView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let diagnostics: LocalDiagnosticsController?
    let advisorController: AdvisorAnalysisController?
    let advisorFailureMessage: String?
    let isPreparingAdvisor: Bool
    let retryAdvisor: () async -> Void
    let analysisSession: AnalysisEvidenceSession
    let session: WorkspaceSession

    @State private var report: DeterministicAnalysisReport?
    @State private var errorText: String?
    @State private var showInputEditor = false
    @State private var inputEditorSection:
        AnalysisInputEditorSection = .cashFlow
    @State private var showStressEditor = false
    @State private var showActionPlanConfirmation = false

    private let moneyFormatter = MoneyFormatter()

    var body: some View {
        Group {
            if let report {
                reportContent(report)
            } else if let errorText {
                ContentUnavailableView(
                    "无法生成分析",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorText)
                )
            } else {
                ProgressView("正在生成本地分析…")
            }
        }
        .navigationTitle("分析")
        .toolbar {
            ToolbarItem {
                Button {
                    inputEditorSection =
                        .cashFlow
                    showInputEditor = true
                } label: {
                    Label("编辑分析输入", systemImage: "slider.horizontal.3")
                }
                .help("编辑现金流、交易记录和类别配置区间")
            }
        }
        .sheet(isPresented: $showInputEditor) {
            AnalysisInputEditor(
                store: store,
                initialSection:
                    inputEditorSection
            )
        }
        .sheet(isPresented: $showStressEditor) {
            StressScenarioEditor(
                snapshot: snapshot,
                referenceDate: referenceDate
            ) { input in
                applyStressInput(input)
                showStressEditor = false
            }
        }
        .sheet(isPresented: $showActionPlanConfirmation) {
            if let proposal = actionPlanProposal {
                ActionPlanConfirmationView(
                    store: store,
                    proposal: proposal,
                    referenceDate: proposal.generatedAt,
                    diagnostics: diagnostics
                )
            } else {
                ContentUnavailableView(
                    "提案已失效",
                    systemImage: "arrow.clockwise",
                    description: Text("账本已变化，请关闭后重新生成分析。")
                )
                .frame(minWidth: 520, minHeight: 360)
            }
        }
        .task(
            id: AnalysisViewTaskID(
                revision: snapshot.revision,
                referenceDate: referenceDate,
                evidenceRevision: analysisSession.revision
            )
        ) {
            await recompute()
        }
        .onChange(of: snapshot.revision) { _, _ in
            clearExternalEvidence()
        }
        .onChange(of: referenceDate) { _, _ in
            clearExternalEvidence()
        }
        .onAppear { applyPendingTarget() }
        .onChange(of: session.pendingTarget) { _, _ in
            applyPendingTarget()
        }
    }

    @ViewBuilder
    private func reportContent(
        _ report: DeterministicAnalysisReport
    ) -> some View {
        switch session.analysisMode {
        case .summary:
            summaryContent(report)
        case .localMetrics:
            localMetricsContent(report)
        }
    }

    private func summaryContent(
        _ report: DeterministicAnalysisReport
    ) -> some View {
        let dataCompletionItems =
            DataCompletionPresenter().items(
                for: snapshot,
                referenceDate: referenceDate,
                analysisEvidence:
                    analysisSession.evidence
            )
        let reminders = FinancialReminderEngine()
            .evaluate(
                ledger: snapshot,
                referenceDate: referenceDate,
                timeZone: .current
            )
        let summary = AnalysisSummaryPresenter()
            .present(
                report: report,
                ledger: snapshot,
                dataCompletionItems:
                    dataCompletionItems,
                reminders: reminders
        )
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                AnalysisSummaryView(
                    presentation: summary,
                    session: session
                )
                Button {
                    session.selectAnalysisMode(
                        .localMetrics
                    )
                } label: {
                    HStack(spacing: 12) {
                        Image(
                            systemName:
                                "chart.bar.doc.horizontal"
                        )
                        .font(.title2)
                        VStack(
                            alignment: .leading,
                            spacing: 4
                        ) {
                            Text("查看完整本地分析")
                                .font(.headline)
                            Text(
                                "财务健康、目标、收益风险、盈亏、配置与压力测试"
                            )
                            .font(.callout)
                            .foregroundStyle(
                                .secondary
                            )
                        }
                        Spacer()
                        Image(
                            systemName:
                                "chevron.right"
                        )
                        .foregroundStyle(.secondary)
                    }
                    .padding(16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .analysisSurface()
                AdvisorAnalysisCard(
                    controller: advisorController,
                    initializationFailureMessage: advisorFailureMessage,
                    isPreparing: isPreparingAdvisor,
                    ledgerSnapshot: snapshot,
                    retryInitialization: retryAdvisor,
                    openAdvisorRecords: {
                        session.drillDownToRecordsMode(
                            .advisorReports
                        )
                    }
                )
            }
            .padding(24)
            .frame(
                maxWidth: 1180,
                alignment: .leading
            )
            .frame(maxWidth: .infinity)
        }
    }

    private func localMetricsContent(
        _ report: DeterministicAnalysisReport
    ) -> some View {
        let presentation =
            AnalysisPresenter().present(report)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(
                    report: report,
                    presentation: presentation
                )
                HStack(spacing: 10) {
                    Label(
                        "完整本地指标",
                        systemImage:
                            "chart.bar.doc.horizontal"
                    )
                    .font(.headline)
                    Spacer()
                    Button {
                        session.selectAnalysisMode(
                            .summary
                        )
                    } label: {
                        Label(
                            "返回分析摘要",
                            systemImage:
                                "arrow.uturn.backward"
                        )
                    }
                    .buttonStyle(.bordered)
                }
                .padding(14)
                .background(.bar)

                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("财务健康")
                            .font(.title3.weight(.semibold))
                        Text(presentation.financialHealthGuidance)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Button {
                        inputEditorSection =
                            .cashFlow
                        showInputEditor = true
                    } label: {
                        Label(
                            presentation.financialHealthActionTitle,
                            systemImage: "slider.horizontal.3"
                        )
                    }
                }
                if presentation.healthMetrics.isEmpty {
                    unavailableBlock(
                        "财务健康暂不可用",
                        detail: "财务健康需要现金流、资产估值和汇率；请按上方提示补齐。"
                    )
                } else {
                    VStack(spacing: 0) {
                        ForEach(
                            Array(presentation.healthMetrics.enumerated()),
                            id: \.element.id
                        ) { index, metric in
                            HealthMetricView(metric: metric)
                            if index
                                < presentation.healthMetrics.count - 1 {
                                Divider()
                            }
                        }
                    }
                    .background(
                        Color(nsColor: .controlBackgroundColor).opacity(0.35),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(.quaternary, lineWidth: 1)
                    }
                }

                goalsSection(presentation.goals)
                ReturnsAndRiskView(presentation: presentation.returnsAndRisk)
                profitLossSection(presentation.profitLoss)
                allocationSection(presentation)
                StressScenarioView(presentation: presentation.stress) {
                    showStressEditor = true
                }
                planningOwnershipSummaries
                dataCompletionSummary
            }
            .padding(24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func header(
        report: DeterministicAnalysisReport,
        presentation: AnalysisPresentation
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            PrismPageHeader(
                "分析",
                subtitle:
                    "分析期间与结论共同显示，所有判断都可追溯到本地证据。"
            ) {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(report.snapshot.reportingCurrency.isoCode)
                        .font(.headline.monospaced())
                    Text(report.formulaVersion)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                Image(
                    systemName: presentation.status.severity.symbolName
                )
                .font(.title2)
                .foregroundStyle(presentation.status.severity.color)
                VStack(alignment: .leading, spacing: 5) {
                    Text(presentation.status.title)
                        .font(.title2.weight(.semibold))
                    Text(presentation.status.detail)
                        .foregroundStyle(.secondary)
                    Text(
                        "账本修订 \(report.snapshot.ledgerRevision) · "
                            + "分析日 \(report.snapshot.referenceDate.formatted(date: .abbreviated, time: .shortened))"
                    )
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                }
                Spacer()
            }
        }
    }

    private func goalsSection(
        _ goals: [GoalAnalysisPresentation]
    ) -> some View {
        return VStack(alignment: .leading, spacing: 14) {
            Label("财务目标", systemImage: "target")
                .font(.title3.weight(.semibold))
            if goals.isEmpty {
                unavailableBlock(
                    "目标分析暂不可用",
                    detail: "在分析输入中添加财务目标后，可查看资金缺口与投入计划判断。"
                )
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(
                            .adaptive(minimum: 260),
                            spacing: 12
                        ),
                    ],
                    alignment: .leading,
                    spacing: 12
                ) {
                    ForEach(goals) { goal in
                        VStack(
                            alignment: .leading,
                            spacing: 10
                        ) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(goal.name)
                                    .font(.headline)
                                    .lineLimit(1)
                                Spacer()
                                Label(
                                    goal.statusTitle,
                                    systemImage:
                                        goal.severity.symbolName
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(
                                    goal.severity.color
                                )
                            }
                            Text(goal.explanation)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(
                                    horizontal: false,
                                    vertical: true
                                )
                            Divider()
                            LabeledContent(
                                "目标日期",
                                value:
                                    financialDateText(
                                        goal.targetDate
                                    )
                            )
                            LabeledContent(
                                "资金缺口",
                                value: goal.fundingGap.map {
                                    moneyFormatter.string(
                                        from: $0
                                    )
                                } ?? "不可用"
                            )
                            LabeledContent(
                                "建议月投入",
                                value: goal
                                    .suggestedMonthlyContribution
                                    .map {
                                        moneyFormatter.string(
                                            from: $0
                                        )
                                    } ?? "无需追加或暂不可用"
                            )
                        }
                        .font(.caption)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: 170,
                            alignment: .topLeading
                        )
                        .padding(14)
                        .background(
                            goal.severity.color.opacity(0.07),
                            in: RoundedRectangle(
                                cornerRadius: 12
                            )
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(
                                    goal.severity.color
                                        .opacity(0.18),
                                    lineWidth: 1
                                )
                        }
                    }
                }
                Text(
                    "目标判断来自本地确定性投影，不假设投资收益；长期财富情景只使用用户明确纳入的目标。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .analysisSurface()
    }

    private func profitLossSection(
        _ values: [ProfitLossAnalysisPresentation]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("逐资产盈亏", systemImage: "plusminus.circle")
                .font(.title3.weight(.semibold))
            if values.isEmpty {
                unavailableBlock(
                    "盈亏暂不可用",
                    detail: "补充成本基础或完整交易历史后可计算。"
                )
            } else {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                    GridRow {
                        Text("资产").foregroundStyle(.secondary)
                        Text("已实现").foregroundStyle(.secondary)
                        Text("未实现").foregroundStyle(.secondary)
                        Text("合计").foregroundStyle(.secondary)
                    }
                    Divider().gridCellColumns(4)
                    ForEach(values) { item in
                        GridRow {
                            Text(item.assetName).lineLimit(1)
                            metricText(item.realized)
                            metricText(item.unrealized)
                            metricText(item.total)
                        }
                    }
                }
                .font(.callout)
            }
        }
        .padding(18)
        .analysisSurface()
    }

    private func allocationSection(_ presentation: AnalysisPresentation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("集中度与配置偏差", systemImage: "chart.pie")
                    .font(.title3.weight(.semibold))
                Spacer()
                if actionPlanProposal != nil {
                    Button {
                        showActionPlanConfirmation = true
                    } label: {
                        Label("创建行动计划", systemImage: "checklist")
                    }
                    .buttonStyle(.borderedProminent)
                    .help("根据当前类别配置偏差创建手动复核计划")
                }
            }
            if presentation.concentration.isEmpty {
                unavailableBlock("集中度暂不可用", detail: "请先补齐当前估值与换算汇率。")
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 28) {
                        allocationChart(presentation.concentration)
                            .frame(width: 260)
                        allocationInsights(presentation)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        allocationChart(presentation.concentration)
                        allocationInsights(presentation)
                    }
                }
            }
        }
        .padding(18)
        .analysisSurface()
    }

    private var actionPlanProposal: ActionPlanProposal? {
        guard let proposal = try? ActionPlanProposalBuilder(timeZone: .current).build(
            ledger: snapshot,
            referenceDate: referenceDate
        ), !snapshot.actionPlanHistory.plans.contains(where: {
            $0.proposalFingerprint == proposal.fingerprint
        }) else { return nil }
        return proposal
    }

    private var planningOwnershipSummaries:
        some View
    {
        ViewThatFits(in: .horizontal) {
            HStack(
                alignment: .top,
                spacing: 14
            ) {
                cashSafetySummary
                longTermCoverageSummary
            }
            VStack(
                alignment: .leading,
                spacing: 14
            ) {
                cashSafetySummary
                longTermCoverageSummary
            }
        }
    }

    private var cashSafetySummary: some View {
        let availability =
            CashSafetyForecastSelector()
                .availability(
                    in: snapshot,
                    referenceDate: referenceDate
                )
        let value: String
        let detail: String
        switch availability {
        case .current(let forecast):
            value = forecast.earliestShortfallDate
                .map {
                    "最早不足 \(financialDateText($0))"
                } ?? "90 天内未见总体不足"
            detail =
                "最低余额区间 \(cashRange(lower: forecast.minimumLowerBalance, upper: forecast.minimumUpperBalance))。完整现金事项、逐账户预测和生成操作在计划工作区。"
        case .incomplete(let forecast):
            value = "证据不完整，暂不判断"
            detail =
                "有 \(forecast.gaps.count) 项现金估值、汇率或月末基线缺口；缺失金额不会按 0 处理，因此不显示最低余额或“未见不足”。请在计划工作区补齐后重新计算。"
        case .stale:
            value = "预测已过期"
            detail =
                "现金事项、报告币种、账本版本或预测日期已经变化；请在计划工作区重新计算后再查看现金安全结论。"
        case .missing:
            value = "尚未生成预测"
            detail =
                "先在计划工作区维护现金事项，再生成 90 天确定性预测。"
        }
        return planningSummaryCard(
            title: "现金安全结论",
            value: value,
            detail: detail,
            systemImage:
                "chart.line.uptrend.xyaxis",
            actionTitle: "打开现金安全"
        ) {
            session.drillDownToPlansMode(
                .cash
            )
        }
    }

    private var longTermCoverageSummary:
        some View
    {
        let summary = DashboardPresenter()
            .present(
                snapshot,
                referenceDate: referenceDate
            ).longTerm
        let value: String
        let detail: String
        switch summary?.status {
        case .covered:
            value = "规划期内未见资金不足"
            detail = completeLongTermDetail(
                scenarioVersionID:
                    summary?.scenarioVersionID
            )
        case .shortfall(let year):
            value = "预计 \(year) 年开始不足"
            detail = completeLongTermDetail(
                scenarioVersionID:
                    summary?.scenarioVersionID
            )
        case .contributionGap(let amount):
            value =
                "每月投入仍差 \(moneyFormatter.string(from: amount))"
            detail = completeLongTermDetail(
                scenarioVersionID:
                    summary?.scenarioVersionID
            )
        case .incomplete:
            value = "关键证据不完整，暂不判断"
            detail =
                "主要情景缺少完整月末基线或换算汇率；缺失金额不会按 0 处理，因此不显示“未见资金不足”或退休资产金额。请在计划工作区补齐后重新生成。"
        case .notGenerated:
            value = "主要情景尚未生成投影"
            detail =
                "已选择主要情景，但还没有与该情景匹配的投影。请在计划工作区生成后再查看资金覆盖结论。"
        case nil:
            value = "尚未选择主要情景"
            detail =
                "先在计划工作区创建并明确选择主要情景；其他情景的旧投影不会代替当前结论。"
        }
        return planningSummaryCard(
            title: "长期财富资金覆盖",
            value: value,
            detail: detail,
            systemImage: "chart.xyaxis.line",
            actionTitle: "打开长期财富"
        ) {
            session.drillDown(
                to: .longTermPlanning
            )
        }
    }

    private func completeLongTermDetail(
        scenarioVersionID: UUID?
    ) -> String {
        guard let scenarioVersionID,
              let projection = snapshot
                .longTermWealthHistory
                .projections.reversed()
                .first(where: {
                    $0.scenarioVersionID
                        == scenarioVersionID
                }) else {
            return "完整情景、曲线、假设和逐年明细在计划工作区。"
        }
        return
            "退休时实际净资产 \(moneyFormatter.string(from: projection.retirementRealNetWorth))。完整情景、曲线、假设和逐年明细在计划工作区。"
    }

    private func planningSummaryCard(
        title: String,
        value: String,
        detail: String,
        systemImage: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.title3.weight(.semibold))
            Text(value)
                .font(.headline)
                .monospacedDigit()
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(
                    horizontal: false,
                    vertical: true
                )
            Button(actionTitle, action: action)
                .buttonStyle(.bordered)
        }
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .padding(18)
        .analysisSurface()
    }

    private var dataCompletionSummary: some View {
        let items = DataCompletionPresenter().items(
            for: snapshot,
            referenceDate: referenceDate,
            analysisEvidence: analysisSession.evidence
        )
        let blockingCount = items.count {
            $0.requirement == .blocking
        }
        let enhancementCount = items.count {
            $0.requirement == .enhancement
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(
                    "数据补全",
                    systemImage: items.isEmpty
                        ? "checkmark.shield.fill"
                        : "checkmark.shield"
                )
                .font(.title3.weight(.semibold))
                Spacer()
                Button("打开数据补全中心") {
                    session
                        .drillDownToDataCompletionCenter()
                }
            }
            Text(
                items.isEmpty
                    ? "当前没有数据缺口；本页只保留摘要，详细字段、影响和完成条件统一由数据补全中心管理。"
                    : "\(blockingCount) 项必填阻塞 · \(enhancementCount) 项选填增强。详细字段、影响和完成条件请在数据补全中心处理。"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .padding(18)
        .analysisSurface()
    }

    private func unavailableBlock(_ title: String, detail: String) -> some View {
        ContentUnavailableView(
            title,
            systemImage: "chart.bar.xaxis.ascending.badge.clock",
            description: Text(detail)
        )
        .frame(maxWidth: .infinity, minHeight: 120)
    }

    private func cashRange(
        lower: Money,
        upper: Money
    ) -> String {
        if lower == upper {
            return moneyFormatter.string(
                from: lower
            )
        }
        return "\(moneyFormatter.string(from: lower)) – \(moneyFormatter.string(from: upper))"
    }

    private func financialDateText(
        _ date: FinancialDate
    ) -> String {
        String(
            format: "%04d-%02d-%02d",
            date.year,
            date.month,
            date.day
        )
    }

    private func metricText(_ display: AnalysisMetricDisplay) -> some View {
        Text(display.text)
            .monospacedDigit()
            .foregroundStyle(display.isAvailable ? .primary : .secondary)
            .lineLimit(2)
    }

    private func concentrationColor(for category: AssetCategory) -> Color {
        let palette: [Color] = [.blue, .mint, .orange, .purple, .pink, .cyan, .green, .indigo]
        let index = category.rawValue.utf8.reduce(0) { ($0 + Int($1)) % palette.count }
        return palette[index]
    }

    private func concentrationAccessibility(
        _ points: [AssetAllocationPointPresentation]
    ) -> String {
        points.map {
            "\($0.label) \($0.value.formatted(.percent.precision(.fractionLength(1))))"
        }.joined(separator: "，")
    }

    private func allocationChart(
        _ points: [AssetAllocationPointPresentation]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Chart(points) { point in
                SectorMark(
                    angle: .value("占比", point.value),
                    innerRadius: .ratio(0.62),
                    angularInset: 1.5
                )
                .foregroundStyle(concentrationColor(for: point.category))
            }
            .chartLegend(.hidden)
            .frame(height: 190)
            .accessibilityLabel("资产类别集中度环形图")
            .accessibilityValue(concentrationAccessibility(points))

            ForEach(points) { point in
                HStack(spacing: 7) {
                    Circle()
                        .fill(concentrationColor(for: point.category))
                        .frame(width: 7, height: 7)
                    Text(point.label)
                    Spacer(minLength: 6)
                    Text(point.value, format: .percent.precision(.fractionLength(1)))
                        .monospacedDigit()
                }
                .font(.caption)
            }
        }
    }

    private func allocationInsights(_ presentation: AnalysisPresentation) -> some View {
        let largest = presentation.concentration.first
        let topThree = presentation.concentration.prefix(3).reduce(Decimal.zero) {
            $0 + $1.value
        }
        let deviations = presentation.rebalancing.filter { $0.severity != .neutral }
        return VStack(alignment: .leading, spacing: 14) {
            Text("配置结论")
                .font(.headline)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 170), spacing: 10)],
                spacing: 10
            ) {
                insightMetric(
                    title: "最大类别",
                    value: largest.map {
                        "\($0.label) · \($0.value.formatted(.percent.precision(.fractionLength(1))))"
                    } ?? "不可用"
                )
                insightMetric(
                    title: "前三类合计",
                    value: topThree.formatted(.percent.precision(.fractionLength(1)))
                )
                insightMetric(
                    title: "目标区间",
                    value: presentation.rebalancing.isEmpty
                        ? "尚未设置" : "已覆盖 \(presentation.rebalancing.count) 类"
                )
            }

            if presentation.rebalancing.isEmpty {
                Label(
                    "尚未设置类别目标区间；当前只陈述资产类别分布，不判断配置偏差。",
                    systemImage: "info.circle"
                )
                .foregroundStyle(.secondary)
            } else if deviations.isEmpty {
                Label("当前配置均在目标区间内。", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Label(
                    "有 \(deviations.count) 个类别偏离目标区间，请逐项复核。",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
            }

            if !presentation.rebalancing.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(presentation.rebalancing) { item in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(item.severity.color)
                                .frame(width: 7, height: 7)
                            Text(item.title)
                                .frame(width: 72, alignment: .leading)
                            Text(item.currentWeight, format: .percent.precision(.fractionLength(1)))
                                .monospacedDigit()
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.tertiary)
                            Text(item.targetWeight, format: .percent.precision(.fractionLength(1)))
                                .monospacedDigit()
                            Spacer()
                            Text(moneyFormatter.string(from: item.adjustmentToTarget))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func insightMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
    }

    @MainActor
    private func recompute() async {
        if analysisSession.evidence == .empty,
           DevelopmentAnalysisFixture.isEnabled,
           let completeEvidence = try? PreviewData.completeAnalysisEvidence(
               snapshot: snapshot,
               referenceDate: referenceDate
           ) {
            analysisSession.replaceEvidence(
                completeEvidence
            )
            return
        }
        advisorController?.updateLocalAnalysisEvidence(
            analysisSession.evidence,
            ledgerRevision: snapshot.revision,
            referenceDate: referenceDate
        )
        let ledger = snapshot
        let date = referenceDate
        let currentEvidence = analysisSession.evidence
        let result = await Task.detached(priority: .userInitiated) {
            do {
                return AnalysisComputationResult.success(
                    try AnalysisPipeline().run(
                        ledger: ledger,
                        referenceDate: date,
                        staleAfterDays: 30,
                        evidence: currentEvidence
                    )
                )
            } catch {
                return AnalysisComputationResult.failure
            }
        }.value
        guard !Task.isCancelled else { return }
        switch result {
        case let .success(value):
            report = value
            errorText = nil
        case .failure:
            report = nil
            errorText = "当前账本或分析证据不满足安全计算条件。"
        }
    }

    private func applyStressInput(_ input: StressTestInput) {
        do {
            try analysisSession.applyStressInput(input)
        } catch {
            errorText = "压力情景无法绑定到当前分析快照。"
        }
    }

    private func clearExternalEvidence() {
        analysisSession.clear()
    }

    private func applyPendingTarget() {
        switch session.pendingTarget {
        case .stressScenarioInput:
            showStressEditor = true
        case let .analysisInput(section):
            inputEditorSection = section
            showInputEditor = true
        default:
            return
        }
        _ = session.consumePendingTarget(
            for: .analysis
        )
    }
}

private struct AnalysisViewTaskID: Hashable {
    let revision: Int
    let referenceDate: Date
    let evidenceRevision: Int
}

private enum AnalysisComputationResult: Sendable {
    case success(DeterministicAnalysisReport)
    case failure
}
