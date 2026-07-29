import SwiftUI

struct DashboardView: View {
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let onOpenAssets: () -> Void
    let onOpenReports: () -> Void
    let onOpenDataQuality: () -> Void
    let onOpenCashSafety: () -> Void
    let onOpenLongTerm: (UUID) -> Void
    let onOpenReviewTarget: (WorkspaceTarget) -> Void
    private let formatter = MoneyFormatter()

    init(
        snapshot: LedgerSnapshot,
        referenceDate: Date,
        onOpenAssets: @escaping () -> Void = {},
        onOpenReports: @escaping () -> Void = {},
        onOpenDataQuality: @escaping () -> Void = {},
        onOpenCashSafety: @escaping () -> Void = {},
        onOpenLongTerm: @escaping (UUID) -> Void = {
            _ in
        },
        onOpenReviewTarget: @escaping (WorkspaceTarget) -> Void = { _ in }
    ) {
        self.snapshot = snapshot
        self.referenceDate = referenceDate
        self.onOpenAssets = onOpenAssets
        self.onOpenReports = onOpenReports
        self.onOpenDataQuality = onOpenDataQuality
        self.onOpenCashSafety = onOpenCashSafety
        self.onOpenLongTerm = onOpenLongTerm
        self.onOpenReviewTarget = onOpenReviewTarget
    }

    var body: some View {
        let dashboard = DashboardPresenter().present(snapshot, referenceDate: referenceDate)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                statusHeader(dashboard)
                financialGrid(dashboard)
                ledgerCounts(dashboard)
                workflowGrid(dashboard)
                allocationSection(dashboard)
            }
            .frame(maxWidth: 1_100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(20)
        }
        .navigationTitle("总览")
    }

    private func statusHeader(_ dashboard: DashboardPresentation) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("财务状态")
                    .font(.title2.weight(.semibold))
                Text("基于当前账本与报告币种 \(snapshot.reportingCurrency.isoCode)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 5) {
                Label(
                    dashboard.assets.isComplete && dashboard.liabilities.isComplete
                        ? "财务汇总完整" : "部分覆盖",
                    systemImage: dashboard.assets.isComplete && dashboard.liabilities.isComplete
                        ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(
                    dashboard.assets.isComplete && dashboard.liabilities.isComplete
                        ? Color.secondary : Color.orange
                )
                Text("更新于 \(dashboard.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func financialGrid(_ dashboard: DashboardPresentation) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 205), spacing: 12)],
            spacing: 12
        ) {
            netWorthCard(dashboard.netWorth)
            assetCard(dashboard.assets)
            liabilityCard(dashboard.liabilities)
        }
    }

    @ViewBuilder
    private func netWorthCard(_ netWorth: DashboardNetWorthPresentation) -> some View {
        switch netWorth {
        case .available(let value):
            DashboardFactCard(
                title: "净资产",
                value: formatter.string(from: value),
                detail: "资产与负债均已完整覆盖",
                systemImage: "equal.circle",
                accessibilityValue: formatter.accessibilityString(from: value)
            )
        case .unavailable(let reason):
            DashboardFactCard(
                title: "净资产暂不可用",
                value: "—",
                detail: netWorthGapText(reason),
                systemImage: "equal.circle",
                accessibilityValue: "暂不可用"
            )
        }
    }

    @ViewBuilder
    private func assetCard(_ coverage: DashboardAssetCoverage) -> some View {
        switch coverage.value {
        case .complete(let value):
            DashboardFactCard(
                title: "总资产",
                value: formatter.string(from: value),
                detail: coverageText(coverage.summary),
                systemImage: "building.columns",
                accessibilityValue: formatter.accessibilityString(from: value)
            )
        case .partial(let value):
            DashboardFactCard(
                title: "已覆盖资产价值",
                value: formatter.string(from: value),
                detail: coverageText(coverage.summary),
                systemImage: "building.columns",
                accessibilityValue: formatter.accessibilityString(from: value)
            )
        case .unavailable:
            DashboardFactCard(
                title: "已覆盖资产价值",
                value: "暂不可用",
                detail: coverageText(coverage.summary),
                systemImage: "building.columns",
                accessibilityValue: "暂不可用"
            )
        }
    }

    @ViewBuilder
    private func liabilityCard(_ coverage: DashboardLiabilityCoverage) -> some View {
        switch coverage.value {
        case .complete(let value):
            DashboardFactCard(
                title: "总负债",
                value: formatter.string(from: value),
                detail: coverageText(coverage.summary),
                systemImage: "creditcard",
                accessibilityValue: formatter.accessibilityString(from: value)
            )
        case .partial(let value):
            DashboardFactCard(
                title: "已覆盖负债余额",
                value: formatter.string(from: value),
                detail: coverageText(coverage.summary),
                systemImage: "creditcard",
                accessibilityValue: formatter.accessibilityString(from: value)
            )
        case .unavailable:
            DashboardFactCard(
                title: "已覆盖负债余额",
                value: "暂不可用",
                detail: coverageText(coverage.summary),
                systemImage: "creditcard",
                accessibilityValue: "暂不可用"
            )
        }
    }

    private func ledgerCounts(_ dashboard: DashboardPresentation) -> some View {
        GroupBox("账本范围") {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 135), spacing: 10)],
                spacing: 10
            ) {
                DashboardCountFact(
                    title: "账户",
                    value: dashboard.activeAccountCount,
                    systemImage: "rectangle.stack"
                )
                DashboardCountFact(
                    title: "活跃资产",
                    value: dashboard.assets.activeAssetCount,
                    systemImage: "building.columns"
                )
                DashboardCountFact(
                    title: "活跃负债",
                    value: dashboard.liabilities.activeLiabilityCount,
                    systemImage: "creditcard"
                )
                DashboardCountFact(
                    title: "未归属资产",
                    value: dashboard.unassignedAssetCount,
                    systemImage: "questionmark.folder"
                )
            }
            .padding(.vertical, 4)
        }
    }

    private func workflowGrid(_ dashboard: DashboardPresentation) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 300), spacing: 12)],
            spacing: 12
        ) {
            cashSafetyCard(
                dashboard.cashSafety,
                attention:
                    dashboard.cashSafetyAttention
            )
            longTermCard(dashboard.longTerm)
            comparisonCard(dashboard.comparableChange)
            reviewDueCard(dashboard.reviewDue)
            nextStepCard(dashboard)
        }
    }

    private func cashSafetyCard(
        _ summary: DashboardCashSafetySummary?,
        attention:
            DashboardCashSafetyAttention?
    ) -> some View {
        GroupBox("未来 90 天现金安全") {
            VStack(alignment: .leading, spacing: 10) {
                if let attention {
                    Label(
                        cashSafetyAttentionTitle(
                            attention
                        ),
                        systemImage:
                            "exclamationmark.triangle"
                    )
                    .font(.headline)
                    .foregroundStyle(.orange)
                    Text(
                        cashSafetyAttentionDetail(
                            attention
                        )
                    )
                    .foregroundStyle(.secondary)
                    Button(
                        "前往现金安全处理",
                        action: onOpenCashSafety
                    )
                } else if let summary {
                    Text(
                        summary.minimumLowerBalance
                            == summary.minimumUpperBalance
                            ? formatter.string(
                                from:
                                    summary.minimumLowerBalance
                            )
                            : "\(formatter.string(from: summary.minimumLowerBalance)) – \(formatter.string(from: summary.minimumUpperBalance))"
                    )
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    Text(
                        summary.earliestShortfallDate.map {
                            "最早总体不足：\(financialDateText($0))"
                        } ?? "总体区间下界未低于 0"
                    )
                    .foregroundStyle(
                        summary.earliestShortfallDate == nil
                            ? Color.secondary
                            : Color.orange
                    )
                    Text(
                        "\(summary.affectedAccountCount) 个账户出现资金位置不足"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    Button(
                        "查看预测证据",
                        action: onOpenCashSafety
                    )
                } else {
                    Label(
                        "尚无现金安全预测",
                        systemImage: "chart.line.uptrend.xyaxis"
                    )
                    .font(.headline)
                    Text(
                        "前往现金安全维护事项并生成确定性 90 天预测。"
                    )
                    .foregroundStyle(.secondary)
                    Button(
                        "前往现金安全",
                        action: onOpenCashSafety
                    )
                }
                Text(
                    "账户不足是资金位置事实，不代表总体破产，也不会触发自动转账。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(
                maxWidth: .infinity,
                minHeight: 142,
                alignment: .topLeading
            )
            .padding(.vertical, 4)
        }
    }

    private func cashSafetyAttentionTitle(
        _ attention:
            DashboardCashSafetyAttention
    ) -> String {
        switch attention {
        case .stale:
            "预测已过期"
        case .incomplete:
            "预测证据不完整"
        }
    }

    private func cashSafetyAttentionDetail(
        _ attention:
            DashboardCashSafetyAttention
    ) -> String {
        switch attention {
        case .stale:
            "现金事项、报告币种、账本版本或预测日期已经变化。重新计算前不显示旧的现金安全结论。"
        case .incomplete(let gapCount):
            "有 \(gapCount) 项现金估值、汇率或月末基线缺口。缺失金额不会按 0 处理，补齐并重新计算前不显示余额或安全判断。"
        }
    }

    private func longTermCard(
        _ summary: DashboardLongTermSummary?
    ) -> some View {
        GroupBox("主要长期情景") {
            VStack(alignment: .leading, spacing: 10) {
                if let summary {
                    Text(summary.scenarioName)
                        .font(.headline)
                    Text(
                        longTermStatusText(summary.status)
                    )
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(
                        longTermStatusColor(summary.status)
                    )
                    Text(
                        "来源月末基线 \(financialDateText(summary.baselineCutoff))"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    Button("查看情景与下一步") {
                        onOpenLongTerm(
                            summary.scenarioVersionID
                        )
                    }
                } else {
                    Label(
                        "尚未选择主要情景",
                        systemImage: "chart.xyaxis.line"
                    )
                    .font(.headline)
                    Text(
                        "在计划工作区创建并明确选择一个主要长期情景。"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                Text(
                    "仅展示确定性覆盖状态；不显示成功率、综合分数或保证性结论。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .frame(
                maxWidth: .infinity,
                minHeight: 142,
                alignment: .topLeading
            )
            .padding(.vertical, 4)
        }
    }

    private func longTermStatusText(
        _ status: DashboardLongTermCoverageStatus
    ) -> String {
        switch status {
        case .covered:
            "当前情景覆盖到规划终点"
        case .shortfall(let year):
            "最早 \(year) 年出现不足"
        case .contributionGap(let value):
            "月投入仍差 \(formatter.string(from: value))"
        case .incomplete:
            "关键基线证据不完整"
        case .notGenerated:
            "尚未生成投影"
        }
    }

    private func longTermStatusColor(
        _ status: DashboardLongTermCoverageStatus
    ) -> Color {
        switch status {
        case .covered: .green
        case .shortfall, .contributionGap: .orange
        case .incomplete, .notGenerated: .secondary
        }
    }

    private func reviewDueCard(_ summary: DashboardReviewDueSummary) -> some View {
        GroupBox("到期复核") {
            VStack(alignment: .leading, spacing: 10) {
                if let earliest = summary.earliest {
                    Label(
                        "\(summary.count) 项财务对象需要更新",
                        systemImage: "calendar.badge.exclamationmark"
                    )
                    .font(.headline)
                    Text(
                        "最早：\(earliest.subjectName) · \(financialDateText(earliest.dueDate))"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    Button("前往复核") {
                        onOpenReviewTarget(
                            DashboardReviewNavigation.target(for: earliest)
                        )
                    }
                    .help("定位到对应财务对象及其对账入口")
                } else {
                    Label(
                        "当前没有按频率到期的复核",
                        systemImage: "checkmark.circle"
                    )
                    .font(.headline)
                    Text("按需复核不会仅因时间经过而生成提醒。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text("仅显示本地账本中的对象名称与日期，不会发送到云端。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
            .padding(.vertical, 4)
        }
    }

    private func financialDateText(_ value: FinancialDate) -> String {
        String(format: "%04d-%02d-%02d", value.year, value.month, value.day)
    }

    private func comparisonCard(_ comparison: DashboardComparableChangePresentation) -> some View {
        GroupBox("可比净资产变化") {
            VStack(alignment: .leading, spacing: 10) {
                switch comparison {
                case .available(let change):
                    Text(formatter.string(from: change.value))
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .accessibilityLabel("可比净资产变化")
                        .accessibilityValue(formatter.accessibilityString(from: change.value))
                    LabeledContent("基线日期") {
                        Text(change.baselineDate.formatted(date: .abbreviated, time: .shortened))
                    }
                    LabeledContent("比较期间") {
                        Text("\(change.periodStart.formatted(date: .abbreviated, time: .omitted)) – \(change.periodEnd.formatted(date: .abbreviated, time: .omitted))")
                    }
                    Text("仅陈述当前账本与归档报告的事实差值，不归因于市场、现金流、转账、计划或用户操作。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .unavailable(.noCompatibleBaseline):
                    Label("尚无可比基线", systemImage: "clock.badge.questionmark")
                        .font(.headline)
                    Text("生成首份周期报告后，后续账本可与最近兼容归档事实比较。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("生成首份周期报告", action: onOpenReports)
                        .help("前往周期报告工作区")
                case .unavailable(.currentNetWorthUnavailable):
                    Label("当前净资产不可用", systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text("先补齐估值或必要汇率，再计算可比差值。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("查看并修复数据", action: onOpenDataQuality)
                case .unavailable(.calculationFailed):
                    Label("可比差值暂不可用", systemImage: "exclamationmark.triangle")
                        .font(.headline)
                    Text("归档事实无法安全相减，请检查数据补全事项。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("查看数据补全", action: onOpenDataQuality)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
            .padding(.vertical, 4)
        }
    }

    private func nextStepCard(_ dashboard: DashboardPresentation) -> some View {
        GroupBox("下一步") {
            VStack(alignment: .leading, spacing: 10) {
                if dashboard.isEmpty {
                    Label("开始建立可信账本", systemImage: "plus.circle")
                        .font(.headline)
                    Text("添加第一项资产或负债后，总览会展示有边界的财务事实。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("前往资产", action: onOpenAssets)
                } else {
                    qualitySummary(dashboard.quality)
                    HStack {
                        Button("查看资产", action: onOpenAssets)
                        Button("查看数据补全", action: onOpenDataQuality)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func qualitySummary(_ quality: DashboardQualityPresentation) -> some View {
        switch quality {
        case .available(let criticalCount, let warningCount):
            Label(
                criticalCount == 0 && warningCount == 0
                    ? "数据补全中心没有待处理项"
                    : "\(criticalCount) 项需要处理 · \(warningCount) 项建议关注",
                systemImage: criticalCount == 0 && warningCount == 0
                    ? "checkmark.shield" : "exclamationmark.shield"
            )
            .font(.headline)
            Text(
                criticalCount > 0
                    ? "关键缺口会阻止部分财务汇总，其他独立事实仍保留。"
                    : "建议项不会阻止基础汇总，可按需要补充。"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        case .unavailable:
            Label("数据质量状态暂不可用", systemImage: "exclamationmark.shield")
                .font(.headline)
            Text("账本范围仍可查看，请前往数据质量工作区继续检查。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func allocationSection(_ dashboard: DashboardPresentation) -> some View {
        switch dashboard.allocation {
        case .available(let allocation) where !allocation.isEmpty:
            AllocationChart(allocation: allocation, formatter: formatter)
        case .available:
            EmptyView()
        case .unavailableDueToCoverage:
            GroupBox("资产类别集中度") {
                Label("覆盖完整后显示资产类别集中度", systemImage: "chart.pie")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            }
        }
    }

    private func coverageText(_ summary: DashboardCoverageSummary) -> String {
        var facts = [
            "纳入 \(summary.includedCount)/\(summary.totalCount) 项",
            "未纳入 \(summary.excludedCount) 项",
        ]
        if summary.missingValuationCount > 0 {
            facts.append("缺少估值 \(summary.missingValuationCount) 项")
        }
        if summary.missingExchangeRateCount > 0 {
            facts.append("缺少汇率 \(summary.missingExchangeRateCount) 项")
        }
        if summary.calculationFailureCount > 0 {
            facts.append("无法安全计算 \(summary.calculationFailureCount) 项")
        }
        return facts.joined(separator: " · ")
    }

    private func netWorthGapText(_ reason: DashboardNetWorthUnavailableReason) -> String {
        switch reason {
        case .assetCoverageIncomplete: "资产覆盖不完整，未将缺失项视为零"
        case .liabilityCoverageIncomplete: "负债覆盖不完整，未将缺失项视为零"
        case .multipleCoverageGaps: "资产与负债覆盖均不完整，未计算部分净资产"
        case .calculationFailed: "资产与负债无法安全相减"
        }
    }
}

private struct DashboardFactCard: View {
    let title: String
    let value: String
    let detail: String
    let systemImage: String
    let accessibilityValue: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 106, alignment: .topLeading)
        .padding(14)
        .modifier(DashboardCardSurface())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue + "，" + detail)
    }
}

private struct DashboardCountFact: View {
    let title: String
    let value: Int
    let systemImage: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(value)")
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(value) 项")
    }
}

private struct DashboardCardSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                .regularMaterial,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(.quaternary, lineWidth: 1)
            }
    }
}

private struct DashboardPreviewContent: View {
    var body: some View {
        if let snapshot = try? PreviewData.sampleSnapshot() {
            NavigationSplitView {
                List {
                    Label("总览", systemImage: "square.grid.2x2")
                }
                .listStyle(.sidebar)
                .navigationTitle("Prism")
            } detail: {
                DashboardView(snapshot: snapshot, referenceDate: snapshot.updatedAt)
            }
        } else {
            ContentUnavailableView("预览数据不可用", systemImage: "exclamationmark.triangle")
        }
    }
}

#Preview("Dashboard · minimum · light") {
    DashboardPreviewContent()
        .frame(width: 980, height: 640)
        .preferredColorScheme(.light)
}

#Preview("Dashboard · minimum · dark") {
    DashboardPreviewContent()
        .frame(width: 980, height: 640)
        .preferredColorScheme(.dark)
}

#Preview("Dashboard · default · light") {
    DashboardPreviewContent()
        .frame(width: 1_180, height: 760)
        .preferredColorScheme(.light)
}

#Preview("Dashboard · default · dark") {
    DashboardPreviewContent()
        .frame(width: 1_180, height: 760)
        .preferredColorScheme(.dark)
}
