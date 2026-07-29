import SwiftUI

struct DecisionBriefView: View {
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let onOpenAssets: () -> Void
    let onOpenReports: () -> Void
    let onOpenDataQuality: () -> Void
    let onOpenCashSafety: () -> Void
    let onOpenLongTerm: (UUID) -> Void
    let onOpenReviewTarget: (WorkspaceTarget) -> Void

    private let formatter = MoneyFormatter()

    var body: some View {
        let brief = DashboardPresenter().present(
            snapshot,
            referenceDate: referenceDate
        )

        ScrollView {
            VStack(alignment: .leading, spacing: PrismTheme.sectionSpacing) {
                PrismPageHeader(
                    "决策简报",
                    subtitle: contextLine(brief)
                )
                changeSection(brief)
                PrismDivider()
                reviewSection(brief)
                PrismDivider()
                nextDecisionSection(brief)
                PrismDivider()
                evidenceSection(brief)
                allocationSection(brief)
                disclosureFooter
            }
            .prismPageWidth()
            .padding(PrismTheme.pagePadding)
        }
        .navigationTitle("决策简报")
    }

    private func contextLine(_ brief: DashboardPresentation) -> String {
        "基于已确认账本修订 · 更新于 "
            + brief.updatedAt.formatted(date: .abbreviated, time: .shortened)
            + " · 报告币种 \(snapshot.reportingCurrency.isoCode)"
    }

    private func changeSection(
        _ brief: DashboardPresentation
    ) -> some View {
        HStack(alignment: .top, spacing: 18) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(PrismTheme.accent)
                .frame(width: 42, height: 42)
                .background(
                    PrismTheme.accent.opacity(0.10),
                    in: Circle()
                )

            VStack(alignment: .leading, spacing: 8) {
                Text("1. 自上次确认以来，发生了什么变化？")
                    .font(.headline)
                Text(changeHeadline(brief))
                    .font(.title.weight(.semibold))
                    .tracking(-0.35)
                    .textSelection(.enabled)
                Text(changeEvidence(brief))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func changeHeadline(
        _ brief: DashboardPresentation
    ) -> String {
        switch brief.comparableChange {
        case .available(let change):
            let direction = change.value.amount >= 0 ? "增加" : "减少"
            let magnitude =
                change.value.amount >= 0
                ? change.value
                : (try? change.value.multiplied(by: -1)) ?? change.value
            return "可比净资产\(direction) "
                + formatter.string(from: magnitude)
        case .unavailable(.noCompatibleBaseline):
            return "尚无可比基线，当前变化不能安全归因。"
        case .unavailable(.currentNetWorthUnavailable):
            return "当前净资产证据不完整，暂不计算变化。"
        case .unavailable(.calculationFailed):
            return "归档事实与当前账本暂时无法安全比较。"
        }
    }

    private func changeEvidence(
        _ brief: DashboardPresentation
    ) -> String {
        switch brief.comparableChange {
        case .available(let change):
            return "比较期间 "
                + change.periodStart.formatted(date: .abbreviated, time: .omitted)
                + " – "
                + change.periodEnd.formatted(date: .abbreviated, time: .omitted)
                + "。Prism 只陈述差值，不猜测市场、现金流或用户操作原因。"
        case .unavailable(.noCompatibleBaseline):
            return "生成第一份周期报告后，后续账本才能与同币种、同口径的归档事实比较。"
        case .unavailable(.currentNetWorthUnavailable):
            return "缺失估值或必要汇率不会被当作零；补齐证据后才会恢复比较。"
        case .unavailable(.calculationFailed):
            return "请先补全必要数据；其他独立、可验证的财务事实仍然保留。"
        }
    }

    private func reviewSection(
        _ brief: DashboardPresentation
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PrismSectionTitle(
                "需要复核的事项",
                index: 2,
                systemImage: "exclamationmark"
            )

            VStack(spacing: 0) {
                if let attention =
                    brief.cashSafetyAttention {
                    PrismReviewRow(
                        title:
                            cashSafetyAttentionTitle(
                                attention
                            ),
                        detail:
                            cashSafetyAttentionDetail(
                                attention
                            ),
                        statusColor: .orange,
                        actionTitle: "处理",
                        action:
                            onOpenCashSafety
                    )
                    PrismDivider()
                } else if let cash = brief.cashSafety,
                   cash.earliestShortfallDate != nil {
                    PrismReviewRow(
                        title: "现金安全",
                        detail: "未来 90 天区间出现不足，需要复核资金位置。",
                        statusColor: .orange,
                        actionTitle: "查看",
                        action: onOpenCashSafety
                    )
                    PrismDivider()
                }

                if let earliest = brief.reviewDue.earliest {
                    PrismReviewRow(
                        title: "到期复核",
                        detail: "\(brief.reviewDue.count) 项需要更新，最早为 \(earliest.subjectName)。",
                        statusColor: .orange,
                        actionTitle: "定位",
                        action: {
                            onOpenReviewTarget(
                                DashboardReviewNavigation.target(for: earliest)
                            )
                        }
                    )
                    PrismDivider()
                }

                qualityReviewRow(brief.quality)

                if hasNoReviewItems(brief) {
                    HStack(spacing: 12) {
                        PrismStatusDot(color: .green)
                        Text("当前证据未产生需要优先处理的复核事项。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("查看数据补全", action: onOpenDataQuality)
                            .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                }
            }
            .background(
                .quaternary.opacity(0.22),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(.quaternary, lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private func qualityReviewRow(
        _ quality: DashboardQualityPresentation
    ) -> some View {
        switch quality {
        case .available(let criticalCount, let warningCount)
            where criticalCount > 0 || warningCount > 0:
            PrismReviewRow(
                title: "数据补全",
                detail: "\(criticalCount) 项阻塞 · \(warningCount) 项建议关注。",
                statusColor: criticalCount > 0 ? .red : .orange,
                actionTitle: "处理",
                action: onOpenDataQuality
            )
        case .unavailable:
            PrismReviewRow(
                title: "数据补全",
                detail: "当前无法生成数据补全摘要。",
                statusColor: .orange,
                actionTitle: "检查",
                action: onOpenDataQuality
            )
        case .available:
            EmptyView()
        }
    }

    private func hasNoReviewItems(
        _ brief: DashboardPresentation
    ) -> Bool {
        let cashNeedsReview =
            brief.cashSafetyNeedsRecalculation
                || brief.cashSafety?
                    .earliestShortfallDate != nil
        let qualityNeedsReview: Bool
        switch brief.quality {
        case .available(let critical, let warning):
            qualityNeedsReview = critical > 0 || warning > 0
        case .unavailable:
            qualityNeedsReview = true
        }
        return !cashNeedsReview
            && brief.reviewDue.count == 0
            && !qualityNeedsReview
    }

    private func nextDecisionSection(
        _ brief: DashboardPresentation
    ) -> some View {
        let decision = nextDecision(for: brief)
        return HStack(alignment: .center, spacing: 18) {
            Image(systemName: "scope")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(PrismTheme.accent)
                .frame(width: 42, height: 42)
                .background(
                    PrismTheme.accent.opacity(0.10),
                    in: Circle()
                )
            VStack(alignment: .leading, spacing: 6) {
                Text("3. 最有价值的下一步决策")
                    .font(.headline)
                Text(decision.title)
                    .font(.title2.weight(.semibold))
                Text(decision.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 18)
            Button(action: decision.action) {
                Label(decision.actionTitle, systemImage: "arrow.up.right")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private func evidenceSection(
        _ brief: DashboardPresentation
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("关键证据")
                .font(.headline)
            HStack(alignment: .top, spacing: 0) {
                netWorthMetric(brief.netWorth)
                Divider().padding(.horizontal, 20)
                assetMetric(brief.assets)
                Divider().padding(.horizontal, 20)
                liabilityMetric(brief.liabilities)
                Divider().padding(.horizontal, 20)
                PrismMetric(
                    "账本范围",
                    value:
                        "\(brief.activeAccountCount) 个账户 · "
                        + "\(brief.assets.activeAssetCount) 资产",
                    detail: "\(brief.unassignedAssetCount) 项资产尚未归属账户"
                )
            }
        }
    }

    @ViewBuilder
    private func netWorthMetric(
        _ value: DashboardNetWorthPresentation
    ) -> some View {
        switch value {
        case .available(let money):
            PrismMetric(
                "净资产",
                value: formatter.string(from: money),
                detail: "资产与负债均完整覆盖"
            )
        case .unavailable:
            PrismMetric(
                "净资产",
                value: "暂不可用",
                detail: "覆盖不足，未将缺失项视为零",
                color: .orange
            )
        }
    }

    @ViewBuilder
    private func assetMetric(
        _ value: DashboardAssetCoverage
    ) -> some View {
        switch value.value {
        case .complete(let money), .partial(let money):
            PrismMetric(
                value.isComplete ? "总资产" : "已覆盖资产",
                value: formatter.string(from: money),
                detail: "纳入 \(value.summary.includedCount)/\(value.summary.totalCount) 项"
            )
        case .unavailable:
            PrismMetric(
                "已覆盖资产",
                value: "暂不可用",
                detail: "缺少估值或必要汇率",
                color: .orange
            )
        }
    }

    @ViewBuilder
    private func liabilityMetric(
        _ value: DashboardLiabilityCoverage
    ) -> some View {
        switch value.value {
        case .complete(let money), .partial(let money):
            PrismMetric(
                value.isComplete ? "总负债" : "已覆盖负债",
                value: formatter.string(from: money),
                detail: "纳入 \(value.summary.includedCount)/\(value.summary.totalCount) 项"
            )
        case .unavailable:
            PrismMetric(
                "已覆盖负债",
                value: "暂不可用",
                detail: "缺少余额或必要汇率",
                color: .orange
            )
        }
    }

    @ViewBuilder
    private func allocationSection(
        _ brief: DashboardPresentation
    ) -> some View {
        switch brief.allocation {
        case .available(let allocation) where !allocation.isEmpty:
            AllocationChart(allocation: allocation, formatter: formatter)
        case .available:
            EmptyView()
        case .unavailableDueToCoverage:
            HStack {
                Label(
                    "资产类别集中度将在覆盖完整后显示",
                    systemImage: "chart.pie"
                )
                .foregroundStyle(.secondary)
                Spacer()
                Button("查看数据补全", action: onOpenDataQuality)
            }
            .font(.callout)
        }
    }

    private var disclosureFooter: some View {
        Label(
            "以上结果来自本地确定性计算，不构成交易执行或证券建议。",
            systemImage: "info.circle"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func nextDecision(
        for brief: DashboardPresentation
    ) -> DecisionBriefAction {
        if let attention =
            brief.cashSafetyAttention {
            return DecisionBriefAction(
                title:
                    cashSafetyAttentionTitle(
                        attention
                    ),
                detail:
                    cashSafetyAttentionDetail(
                        attention
                    ),
                actionTitle: "前往现金安全",
                action: onOpenCashSafety
            )
        }
        if let cash = brief.cashSafety,
           cash.earliestShortfallDate != nil {
            return DecisionBriefAction(
                title: "先复核未来 90 天的现金安全",
                detail: "总体或账户资金位置区间出现不足；Prism 不会自动调拨资金。",
                actionTitle: "查看现金安全",
                action: onOpenCashSafety
            )
        }

        switch brief.quality {
        case .available(let critical, _) where critical > 0:
            return DecisionBriefAction(
                title: "先补齐阻塞分析的关键证据",
                detail: "关键缺口会阻止部分汇总，但不会被静默解释为零。",
                actionTitle: "复核数据",
                action: onOpenDataQuality
            )
        case .unavailable:
            return DecisionBriefAction(
                title: "先恢复数据补全检查",
                detail: "当前无法确认哪些结论具有完整证据。",
                actionTitle: "检查数据",
                action: onOpenDataQuality
            )
        case .available:
            break
        }

        if let longTerm = brief.longTerm {
            switch longTerm.status {
            case .shortfall, .contributionGap, .incomplete, .notGenerated:
                return DecisionBriefAction(
                    title: "复核主要长期财富情景",
                    detail: "当前投影存在资金覆盖缺口或证据尚不完整。",
                    actionTitle: "打开长期情景",
                    action: {
                        onOpenLongTerm(longTerm.scenarioVersionID)
                    }
                )
            case .covered:
                break
        }
    }

        if let earliest = brief.reviewDue.earliest {
            return DecisionBriefAction(
                title: "完成最早到期的事实复核",
                detail: "\(earliest.subjectName) 已到预期复核时间。",
                actionTitle: "开始复核",
                action: {
                    onOpenReviewTarget(
                        DashboardReviewNavigation.target(for: earliest)
                    )
                }
            )
        }

        if brief.isEmpty {
            return DecisionBriefAction(
                title: "建立第一项可信财富事实",
                detail: "添加资产或负债后，Prism 才会生成有边界的决策简报。",
                actionTitle: "前往财富",
                action: onOpenAssets
            )
        }

        return DecisionBriefAction(
            title: "归档当前事实，建立下一次比较基线",
            detail: "周期报告会冻结当前证据，使后续变化能够安全比较。",
            actionTitle: "生成周期报告",
            action: onOpenReports
        )
    }

    private func cashSafetyAttentionTitle(
        _ attention:
            DashboardCashSafetyAttention
    ) -> String {
        switch attention {
        case .stale:
            "现金预测已过期"
        case .incomplete:
            "先补齐现金预测证据"
        }
    }

    private func cashSafetyAttentionDetail(
        _ attention:
            DashboardCashSafetyAttention
    ) -> String {
        switch attention {
        case .stale:
            "现金事项、报告币种、账本版本或预测日期已经变化；重新计算前不使用旧结论。"
        case .incomplete(let gapCount):
            "有 \(gapCount) 项现金估值、汇率或月末基线缺口；缺失金额不会按 0 处理，补齐并重新计算前不显示安全判断。"
        }
    }
}

private struct DecisionBriefAction {
    let title: String
    let detail: String
    let actionTitle: String
    let action: () -> Void
}
