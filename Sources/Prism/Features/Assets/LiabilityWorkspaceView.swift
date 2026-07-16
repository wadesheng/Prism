import SwiftUI

struct LiabilityWorkspaceView: View {
    let presentation: LiabilityWorkspacePresentation
    let query: String
    @Binding var selection: UUID?
    let onAdd: () -> Void
    let onEdit: (Liability) -> Void
    let onArchive: (Liability) -> Void

    private let formatter = MoneyFormatter()
    private var liabilities: [Liability] { presentation.visibleLiabilities }

    var body: some View {
        VStack(spacing: 0) {
            LiabilitySummaryStrip(
                summary: presentation.summary,
                formatter: formatter
            )
            Divider()

            if liabilities.isEmpty {
                emptyState
            } else {
                liabilitySplitView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            ContentUnavailableView(
                query.isEmpty ? "还没有负债" : "没有匹配的负债",
                systemImage: "creditcard",
                description: Text(
                    query.isEmpty
                        ? "添加信用卡、贷款或房贷，获得准确的净资产与偿债分析。"
                        : "尝试调整搜索内容，或添加一项新的负债。"
                )
            )
            Button {
                onAdd()
            } label: {
                Label("添加负债", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var liabilitySplitView: some View {
        HSplitView {
            Table(liabilities, selection: $selection) {
                TableColumn("名称", value: \.name)
                    .width(min: 110, ideal: 160)
                TableColumn("类型") { Text($0.kind.displayName) }
                    .width(min: 70, ideal: 90)
                TableColumn("币种") { Text($0.balance.currency.isoCode) }
                    .width(min: 50, ideal: 58)
                TableColumn("余额") {
                    Text(formatter.string(from: $0.balance))
                        .monospacedDigit()
                }
                .width(min: 100, ideal: 130)
            }
            .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
            .contextMenu(forSelectionType: UUID.self) { ids in
                if let id = ids.first,
                   let liability = liabilities.first(where: { $0.id == id }) {
                    Button("编辑") { onEdit(liability) }
                    Divider()
                    Button("归档", role: .destructive) { onArchive(liability) }
                }
            }

            inspector
                .frame(minWidth: 230, idealWidth: 260, maxWidth: 300)
                .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var inspector: some View {
        if let id = selection,
           let liability = liabilities.first(where: { $0.id == id }) {
            VStack(spacing: 0) {
                Form {
                    Section("负债详情") {
                        LabeledContent("名称", value: liability.name)
                        LabeledContent("类型", value: liability.kind.displayName)
                        LabeledContent(
                            "余额",
                            value: formatter.string(from: liability.balance)
                        )
                        LabeledContent("年利率", value: interestRateLabel(liability))
                        if let monthlyPayment = liability.monthlyPayment {
                            LabeledContent(
                                "每月还款",
                                value: formatter.string(from: monthlyPayment)
                            )
                        }
                        if let dueDate = liability.dueDate {
                            LabeledContent(
                                "到期日",
                                value: dueDate.formatted(
                                    date: .abbreviated,
                                    time: .omitted
                                )
                            )
                        }
                    }
                }
                .formStyle(.grouped)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()
                HStack(spacing: 10) {
                    Button {
                        onEdit(liability)
                    } label: {
                        Label("编辑", systemImage: "pencil")
                    }
                    .keyboardShortcut(.return, modifiers: [.command])

                    Spacer(minLength: 8)

                    Button(role: .destructive) {
                        onArchive(liability)
                    } label: {
                        Label("归档", systemImage: "archivebox")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(.bar)
            }
        } else {
            ContentUnavailableView(
                "选择一项负债",
                systemImage: "sidebar.right",
                description: Text("余额、利率、还款信息和编辑操作会显示在这里。")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func interestRateLabel(_ liability: Liability) -> String {
        NSDecimalNumber(decimal: liability.annualInterestRate)
            .multiplying(by: 100)
            .stringValue + "%"
    }
}

private struct LiabilitySummaryStrip: View {
    let summary: LiabilityWorkspaceSummary
    let formatter: MoneyFormatter

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("总负债")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(totalValue)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(coverageDescription)
                    .font(.caption2)
                    .foregroundStyle(totalIsUnavailable ? .orange : .secondary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 4)

            LiabilitySummaryMetric(
                title: "活跃负债",
                value: summary.activeLiabilityCount
            )
            LiabilitySummaryMetric(
                title: "汇率缺口",
                value: summary.missingExchangeRateCount,
                highlightsGap: summary.missingExchangeRateCount > 0
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var totalValue: String {
        switch summary.total {
        case .available(let value):
            formatter.string(from: value)
        case .unavailable:
            "不可用"
        }
    }

    private var coverageDescription: String {
        switch summary.total {
        case .available:
            "已完整折算并汇总"
        case .unavailable where summary.missingExchangeRateCount > 0:
            "缺少 \(summary.missingExchangeRateCount) 项汇率，未展示部分汇总"
        case .unavailable:
            "无法完整折算，未展示部分汇总"
        }
    }

    private var totalIsUnavailable: Bool {
        if case .unavailable = summary.total {
            return true
        }
        return false
    }
}

private struct LiabilitySummaryMetric: View {
    let title: String
    let value: Int
    var highlightsGap = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value.formatted())
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(highlightsGap ? .orange : .primary)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 52, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)，\(value) 项")
    }
}
