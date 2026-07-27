import Charts
import SwiftUI

struct AnalysisView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let query: String
    let diagnostics: LocalDiagnosticsController?
    let advisorController: AdvisorAnalysisController?
    let advisorFailureMessage: String?
    let isPreparingAdvisor: Bool
    let retryAdvisor: () async -> Void

    @State private var evidence = AnalysisEvidenceInput.empty
    @State private var evidenceRevision = 0
    @State private var report: DeterministicAnalysisReport?
    @State private var errorText: String?
    @State private var showInputEditor = false
    @State private var showStressEditor = false
    @State private var showActionPlanConfirmation = false
    @State private var advisorProposal: ActionPlanProposal?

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
                    showInputEditor = true
                } label: {
                    Label("编辑分析输入", systemImage: "slider.horizontal.3")
                }
                .help("编辑现金流、交易记录和类别配置区间")
            }
        }
        .sheet(isPresented: $showInputEditor) {
            AnalysisInputEditor(store: store, initialSection: .cashFlow)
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
            if let proposal = advisorProposal ?? actionPlanProposal {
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
        .onChange(of: showActionPlanConfirmation) { _, isPresented in
            if !isPresented { advisorProposal = nil }
        }
        .task(
            id: AnalysisViewTaskID(
                revision: snapshot.revision,
                referenceDate: referenceDate,
                evidenceRevision: evidenceRevision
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
    }

    private func reportContent(_ report: DeterministicAnalysisReport) -> some View {
        let presentation = AnalysisPresenter().present(report)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(report: report, presentation: presentation)
                AdvisorAnalysisCard(
                    controller: advisorController,
                    initializationFailureMessage: advisorFailureMessage,
                    isPreparing: isPreparingAdvisor,
                    ledgerSnapshot: snapshot,
                    historySearchText: query,
                    retryInitialization: retryAdvisor,
                    openDeterministicProposal: { proposal in
                        advisorProposal = proposal
                        showActionPlanConfirmation = true
                    }
                )

                Text("财务健康")
                    .font(.title3.weight(.semibold))
                if presentation.healthMetrics.isEmpty {
                    unavailableBlock(
                        "财务健康暂不可用",
                        detail: "请先在分析输入中完善现金流。"
                    )
                } else {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 210), spacing: 12)],
                        spacing: 12
                    ) {
                        ForEach(presentation.healthMetrics) {
                            HealthMetricView(metric: $0)
                        }
                    }
                }

                ReturnsAndRiskView(presentation: presentation.returnsAndRisk)
                profitLossSection(presentation.profitLoss)
                allocationSection(presentation)
                StressScenarioView(presentation: presentation.stress) {
                    showStressEditor = true
                }
                completenessSection(presentation.completeness)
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
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Label(
                    presentation.status.title,
                    systemImage: presentation.status.severity.symbolName
                )
                .font(.title2.weight(.semibold))
                .foregroundStyle(presentation.status.severity.color)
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
            VStack(alignment: .trailing, spacing: 5) {
                Text(report.snapshot.reportingCurrency.isoCode)
                    .font(.headline.monospaced())
                Text(report.formulaVersion)
                    .font(.caption2.monospaced())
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

    private func completenessSection(
        _ groups: [AnalysisCompletenessPresentation]
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("数据完整性", systemImage: "checkmark.shield")
                .font(.title3.weight(.semibold))
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 310), spacing: 12)],
                alignment: .leading,
                spacing: 12
            ) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text(group.title)
                                .font(.headline)
                            Spacer()
                            Label(
                                group.isComplete ? "已完整" : "缺少 \(group.missingItems.count) 项",
                                systemImage: group.isComplete
                                    ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(group.isComplete ? .green : .orange)
                        }
                        Text(group.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(group.missingItems) { gap in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "circle.dashed")
                                    .foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(gap.title).font(.callout.weight(.medium))
                                    Text(gap.explanation)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                    .padding(13)
                    .background(
                        .quaternary.opacity(0.45),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                }
            }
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
        if evidence == .empty,
           DevelopmentAnalysisFixture.isEnabled,
           let completeEvidence = try? PreviewData.completeAnalysisEvidence(
               snapshot: snapshot,
               referenceDate: referenceDate
           ) {
            evidence = completeEvidence
            evidenceRevision += 1
            return
        }
        advisorController?.updateLocalAnalysisEvidence(
            evidence,
            ledgerRevision: snapshot.revision,
            referenceDate: referenceDate
        )
        let ledger = snapshot
        let date = referenceDate
        let currentEvidence = evidence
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
            evidence = try AnalysisEvidenceInput(
                timeWeightedPeriods: evidence.timeWeightedPeriods,
                moneyWeightedCashFlows: evidence.moneyWeightedCashFlows,
                volatility: evidence.volatility,
                drawdown: evidence.drawdown,
                riskContribution: evidence.riskContribution,
                stressTest: input
            )
            evidenceRevision += 1
        } catch {
            errorText = "压力情景无法绑定到当前分析快照。"
        }
    }

    private func clearExternalEvidence() {
        guard evidence != .empty else { return }
        evidence = .empty
        evidenceRevision += 1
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
