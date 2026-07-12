import SwiftUI

enum PlansWorkspaceMode: String, CaseIterable {
    case goals = "财务目标"
    case actions = "行动计划"
}

struct PlansWorkspaceView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let diagnostics: LocalDiagnosticsController?
    let query: String

    @State private var mode: PlansWorkspaceMode = .goals

    var body: some View {
        VStack(spacing: 0) {
            Picker("计划工作区", selection: $mode) {
                ForEach(PlansWorkspaceMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 340)
            .padding(.vertical, 12)

            Divider()

            switch mode {
            case .goals:
                FinancialGoalsView(
                    store: store,
                    snapshot: snapshot,
                    referenceDate: referenceDate,
                    query: query
                )
            case .actions:
                ActionPlansView(
                    store: store,
                    snapshot: snapshot,
                    referenceDate: referenceDate,
                    diagnostics: diagnostics,
                    query: query
                )
            }
        }
        .navigationTitle("计划")
    }
}
