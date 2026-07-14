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
                gapSection(presentation.gaps)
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
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 10) {
                        Chart(presentation.concentration) { point in
                            SectorMark(
                                angle: .value("占比", point.value),
                                innerRadius: .ratio(0.62),
                                angularInset: 1.5
                            )
                            .foregroundStyle(concentrationColor(for: point.id))
                        }
                        .chartLegend(.hidden)
                        .frame(width: 190, height: 190)
                        .accessibilityLabel("资产集中度环形图")
                        .accessibilityValue(concentrationAccessibility(presentation.concentration))

                        ForEach(Array(presentation.concentration.prefix(5))) { point in
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(concentrationColor(for: point.id))
                                    .frame(width: 7, height: 7)
                                Text(point.label)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                Text(
                                    point.value,
                                    format: .percent.precision(.fractionLength(1))
                                )
                                .monospacedDigit()
                            }
                            .font(.caption)
                        }
                        if presentation.concentration.count > 5 {
                            Text("其余 \(presentation.concentration.count - 5) 项资产")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 220)

                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(presentation.rebalancing) { item in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(item.severity.color)
                                    .frame(width: 7, height: 7)
                                Text(item.title)
                                    .frame(width: 90, alignment: .leading)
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

    private func gapSection(_ gaps: [AnalysisGapPresentation]) -> some View {
        Group {
            if !gaps.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Label("数据缺口", systemImage: "square.stack.3d.up.trianglebadge.exclamationmark")
                        .font(.title3.weight(.semibold))
                    ForEach(gaps) { gap in
                        HStack(alignment: .top, spacing: 10) {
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
                .padding(18)
                .analysisSurface()
            }
        }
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

    private func concentrationColor(for id: UUID) -> Color {
        let palette: [Color] = [.blue, .mint, .orange, .purple, .pink, .cyan, .green, .indigo]
        let index = id.uuidString.utf8.reduce(0) { ($0 + Int($1)) % palette.count }
        return palette[index]
    }

    private func concentrationAccessibility(
        _ points: [AnalysisChartPointPresentation]
    ) -> String {
        points.prefix(5).map {
            "\($0.label) \($0.value.formatted(.percent.precision(.fractionLength(1))))"
        }.joined(separator: "，")
    }

    @MainActor
    private func recompute() async {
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
