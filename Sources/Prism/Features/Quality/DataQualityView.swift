import SwiftUI

struct DataQualityView: View {
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let marketData: MarketDataPresentation?
    @State private var issues: [DataQualityIssue]?
    @State private var errorText: String?

    var body: some View {
        VStack(spacing: 0) {
            PrismPageHeader(
                "数据完整性",
                subtitle: "检查估值、汇率、时效性与行情授权，定位会影响判断的证据缺口"
            )
            .padding(.horizontal, PrismTheme.pagePadding)
            .padding(.top, 24)
            .padding(.bottom, 18)

            PrismDivider()

            if let marketData {
                HStack(spacing: 10) {
                    Image(systemName: marketData.overallStatus.systemImage)
                        .foregroundStyle(marketData.overallStatus.color)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("行情数据")
                            .font(.headline)
                        Text(marketData.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(12)
                .padding(.horizontal, 16)
            }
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
        }
        .navigationTitle("数据完整性")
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

extension MarketDataOverallStatus {
    var systemImage: String {
        switch self {
        case .available: "checkmark.circle.fill"
        case .partial: "circle.lefthalf.filled"
        case .stale: "clock.badge.exclamationmark"
        case .unavailable: "wifi.slash"
        case .unlicensed: "lock.trianglebadge.exclamationmark"
        }
    }

    var color: Color {
        switch self {
        case .available: .green
        case .partial, .stale: .orange
        case .unavailable: .secondary
        case .unlicensed: .red
        }
    }
}

private struct EvaluationID: Hashable {
    let revision: Int
    let referenceDate: Date
}
