import SwiftUI

struct DataQualityView: View {
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    @State private var issues: [DataQualityIssue]?
    @State private var errorText: String?

    var body: some View {
        Group {
            if let errorText {
                ContentUnavailableView("无法检查数据质量", systemImage: "exclamationmark.triangle", description: Text(errorText))
            } else if let issues, issues.isEmpty {
                ContentUnavailableView("数据质量良好", systemImage: "checkmark.shield", description: Text("当前账本未发现缺失估值、汇率或过期数据。"))
            } else if let issues {
                List {
                    ForEach(DataQualitySeverity.allCases.reversed(), id: \.self) { severity in
                        let matching = issues.filter { $0.severity == severity }
                        if !matching.isEmpty {
                            Section(severity.displayName) {
                                ForEach(matching, id: \.id) { issue in
                                    HStack(alignment: .top, spacing: 12) {
                                        Image(systemName: severity == .critical ? "exclamationmark.octagon.fill" : severity == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                                            .foregroundStyle(severity == .critical ? .red : severity == .warning ? .orange : .secondary)
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack { Text(issue.title).font(.headline); Text(issue.entityType.displayName).font(.caption).foregroundStyle(.secondary) }
                                            Text(issue.detail).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                    }
                }
            } else { ProgressView("正在检查账本…") }
        }
        .navigationTitle("数据质量")
        .task(id: EvaluationID(revision: snapshot.revision, referenceDate: referenceDate)) { evaluate() }
    }

    private func evaluate() {
        do {
            let evaluator = try DataQualityEvaluator(referenceDate: referenceDate, staleAfterDays: 30)
            issues = try evaluator.evaluate(portfolio: snapshot.portfolio, reportingCurrency: snapshot.reportingCurrency, exchangeRateBook: snapshot.exchangeRateBook)
            errorText = nil
        } catch {
            errorText = "检查过程遇到无效数据。请刷新账本后重试。"
            issues = nil
        }
    }
}

private struct EvaluationID: Hashable {
    let revision: Int
    let referenceDate: Date
}
