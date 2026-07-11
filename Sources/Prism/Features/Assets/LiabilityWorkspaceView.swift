import SwiftUI

struct LiabilityWorkspaceView: View {
    let liabilities: [Liability]
    let query: String
    let onEdit: (Liability) -> Void
    let onArchive: (Liability) -> Void

    @State private var selectedLiabilityID: UUID?
    private let formatter = MoneyFormatter()

    var body: some View {
        if liabilities.isEmpty {
            ContentUnavailableView(
                query.isEmpty ? "还没有负债" : "没有匹配的负债",
                systemImage: "creditcard",
                description: Text(
                    query.isEmpty
                        ? "添加信用卡、贷款或房贷，获得准确的净资产与偿债分析。"
                        : "尝试调整搜索内容。"
                )
            )
        } else {
            HSplitView {
                Table(liabilities, selection: $selectedLiabilityID) {
                    TableColumn("名称", value: \.name)
                    TableColumn("类型") { Text($0.kind.displayName) }
                    TableColumn("币种") { Text($0.balance.currency.isoCode) }
                    TableColumn("余额") {
                        Text(formatter.string(from: $0.balance)).monospacedDigit()
                    }
                }
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if let id = ids.first,
                       let liability = liabilities.first(where: { $0.id == id }) {
                        Button("编辑") { onEdit(liability) }
                        Button("归档", role: .destructive) { onArchive(liability) }
                    }
                }

                inspector
                    .frame(minWidth: 220, idealWidth: 260, maxWidth: 320)
            }
            .onChange(of: liabilities.map(\.id)) { _, ids in
                if let selectedLiabilityID, !ids.contains(selectedLiabilityID) {
                    self.selectedLiabilityID = nil
                }
            }
        }
    }

    @ViewBuilder private var inspector: some View {
        if let id = selectedLiabilityID,
           let liability = liabilities.first(where: { $0.id == id }) {
            Form {
                LabeledContent("名称", value: liability.name)
                LabeledContent("类型", value: liability.kind.displayName)
                LabeledContent("余额", value: formatter.string(from: liability.balance))
                LabeledContent("年利率", value: interestRateLabel(liability))
                if let monthlyPayment = liability.monthlyPayment {
                    LabeledContent("每月还款", value: formatter.string(from: monthlyPayment))
                }
                if let dueDate = liability.dueDate {
                    LabeledContent(
                        "到期日",
                        value: dueDate.formatted(date: .abbreviated, time: .omitted)
                    )
                }
                HStack {
                    Button("编辑") { onEdit(liability) }
                        .keyboardShortcut(.return, modifiers: [.command])
                    Button("归档", role: .destructive) { onArchive(liability) }
                }
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView(
                "选择一项负债",
                systemImage: "sidebar.right",
                description: Text("余额、利率、还款信息和编辑操作会显示在这里。")
            )
        }
    }

    private func interestRateLabel(_ liability: Liability) -> String {
        NSDecimalNumber(decimal: liability.annualInterestRate)
            .multiplying(by: 100)
            .stringValue + "%"
    }
}
