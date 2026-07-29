import SwiftUI

struct AnalysisSummaryView: View {
    let presentation: AnalysisSummaryPresentation
    let session: WorkspaceSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading
            conclusion

            if presentation.issues.isEmpty {
                if let nextDecision =
                    presentation.nextDecision {
                    nextDecisionCard(nextDecision)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    priorityHeading
                    ForEach(
                        Array(
                            presentation.issues.enumerated()
                        ),
                        id: \.element.id
                    ) { index, issue in
                        issueCard(
                            issue,
                            rank: index + 1
                        )
                    }
                }
            }
        }
        .padding(14)
        .analysisSurface()
    }

    private var heading: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Label(
                    headingTitle,
                    systemImage:
                        headingSymbol
                )
                .font(.title3.weight(.semibold))
                .foregroundStyle(headingColor)
                Text(
                    headingDetail
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text("无需云端分析")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    private var headingTitle: String {
        switch presentation.state {
        case .complete:
            "本地分析摘要"
        case .maintenance:
            "本地分析已生成"
        case .criticalAttention:
            "本地分析已生成，存在优先事项"
        case .incomplete:
            "本地分析已生成，部分结论需补数据"
        }
    }

    private var headingDetail: String {
        switch presentation.state {
        case .complete:
            "分析已完成 · 结论来自当前本地账本"
        case .maintenance:
            "核心结论可用 · 另有维护事项可按计划处理"
        case .criticalAttention:
            "结论来自当前本地账本 · 重要事项需要优先处理"
        case .incomplete:
            "可用结论来自当前本地账本 · 缺失数据不会按 0 处理"
        }
    }

    private var headingSymbol: String {
        switch presentation.state {
        case .complete:
            "checkmark.circle.fill"
        case .maintenance:
            "info.circle.fill"
        case .criticalAttention:
            "exclamationmark.octagon.fill"
        case .incomplete:
            "exclamationmark.triangle.fill"
        }
    }

    private var headingColor: Color {
        switch presentation.state {
        case .complete:
            .green
        case .maintenance:
            .blue
        case .criticalAttention:
            .red
        case .incomplete:
            .orange
        }
    }

    private var conclusion: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("总体结论")
                .font(.headline)
            Text(presentation.conclusion)
                .font(.body)
                .fixedSize(
                    horizontal: false,
                    vertical: true
                )
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    metadata
                }
                VStack(alignment: .leading, spacing: 4) {
                    metadata
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var metadata: some View {
        Text(
            "币种 \(presentation.currency.isoCode)"
        )
        Text(
            "分析日 \(presentation.referenceDate.formatted(date: .abbreviated, time: .omitted))"
        )
        Text(
            "账本修订 \(presentation.ledgerRevision)"
        )
    }

    private var priorityHeading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("优先处理")
                .font(.headline)
            Text(
                "下一步：先完成第 1 项；满足完成条件后会自动重算，无需手动重复评估。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(
                horizontal: false,
                vertical: true
            )
        }
    }

    private func issueCard(
        _ issue: AnalysisSummaryIssue,
        rank: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
                Label(
                    "\(rank). \(issue.title)",
                    systemImage: issue.severity.symbolName
                )
                .font(.headline)
                .foregroundStyle(issue.severity.tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
                Spacer(minLength: 12)
                Text(issue.status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(issue.severity.tint)
                    .lineLimit(1)
                Button(issue.actionTitle) {
                    open(issue.destination)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(issue.severity.tint)
            }
            Text("实际影响：\(issue.actualImpact)")
                .font(.callout)
                .lineLimit(1)
            DisclosureGroup(
                "查看完整影响、完成条件与本地依据"
            ) {
                VStack(
                    alignment: .leading,
                    spacing: 7
                ) {
                    explanationRow(
                        title: "实际影响",
                        text: issue.actualImpact
                    )
                    explanationRow(
                        title: "完成条件",
                        text: issue.completionCondition
                    )
                    explanationRow(
                        title: "本地依据",
                        text: issue.localEvidence
                    )
                }
                .padding(.top, 4)
            }
            .font(.caption)
        }
        .padding(9)
        .background(
            issue.severity.tint.opacity(0.06),
            in: RoundedRectangle(
                cornerRadius: 10,
                style: .continuous
            )
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: 10,
                style: .continuous
            )
            .stroke(
                issue.severity.tint.opacity(0.22),
                lineWidth: 1
            )
        }
        .accessibilityElement(
            children: .contain
        )
    }

    private func explanationRow(
        title: String,
        text: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.callout)
                .fixedSize(
                    horizontal: false,
                    vertical: true
                )
        }
    }

    private func nextDecisionCard(
        _ decision: AnalysisNextDecision
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(
                "下一项有价值的决策",
                systemImage: "arrow.right.circle.fill"
            )
            .font(.headline)
            .foregroundStyle(.blue)
            Text(decision.title)
                .font(.headline)
            Text(decision.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(
                    horizontal: false,
                    vertical: true
                )
            Button(decision.actionTitle) {
                open(decision.destination)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(
            Color.blue.opacity(0.06),
            in: RoundedRectangle(
                cornerRadius: 10,
                style: .continuous
            )
        )
    }

    private func open(
        _ destination: AnalysisSummaryDestination
    ) {
        switch destination {
        case let .dataCompletion(id):
            session.drillDown(
                to: .dataQualityIssue(
                    DataQualityIssueTargetID(
                        rawValue: id.rawValue
                    )
                )
            )
        case let .workspaceTarget(target):
            session.drillDown(to: target)
        case .longTermPlanning:
            session.drillDown(
                to: .longTermPlanning
            )
        }
    }
}

private extension FinancialReminderSeverity {
    var tint: Color {
        switch self {
        case .critical: .red
        case .warning: .orange
        case .info: .blue
        }
    }

    var symbolName: String {
        switch self {
        case .critical:
            "exclamationmark.octagon.fill"
        case .warning:
            "exclamationmark.triangle.fill"
        case .info:
            "info.circle.fill"
        }
    }
}
