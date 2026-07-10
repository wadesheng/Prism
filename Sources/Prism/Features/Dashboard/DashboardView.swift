import SwiftUI

struct DashboardView: View {
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    private let formatter = MoneyFormatter()

    var body: some View {
        switch DashboardPresenter().present(snapshot, referenceDate: referenceDate) {
        case .available(let dashboard): available(dashboard)
        case .unavailable(let reason): unavailable(reason)
        }
    }

    private func available(_ dashboard: DashboardAvailablePresentation) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("净资产").font(.headline).foregroundStyle(.secondary)
                    Text(formatter.string(from: dashboard.netWorth))
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.7)
                        .accessibilityLabel("净资产")
                        .accessibilityValue(formatter.accessibilityString(from: dashboard.netWorth))
                    Text("更新于 \(dashboard.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 14)], spacing: 14) {
                    MetricCard(title: "总资产", value: formatter.string(from: dashboard.totalAssets), systemImage: "arrow.up.right", accessibilityValue: formatter.accessibilityString(from: dashboard.totalAssets))
                    MetricCard(title: "总负债", value: formatter.string(from: dashboard.totalLiabilities), systemImage: "arrow.down.right", accessibilityValue: formatter.accessibilityString(from: dashboard.totalLiabilities))
                    MetricCard(title: "活跃资产", value: "\(dashboard.activeAssetCount) 项", systemImage: "building.columns", accessibilityValue: "\(dashboard.activeAssetCount) 项")
                    MetricCard(title: "活跃负债", value: "\(dashboard.activeLiabilityCount) 项", systemImage: "creditcard", accessibilityValue: "\(dashboard.activeLiabilityCount) 项")
                }

                if let message = dashboard.emptyMessage {
                    ContentUnavailableView(message, systemImage: "tray", description: Text("使用工具栏中的“添加资产”开始建立可信账本。"))
                }

                AllocationChart(allocation: dashboard.allocation, formatter: formatter)

                if dashboard.qualityCriticalCount > 0 || dashboard.qualityWarningCount > 0 {
                    Label("数据质量：\(dashboard.qualityCriticalCount) 项需要处理，\(dashboard.qualityWarningCount) 项建议关注", systemImage: "exclamationmark.shield")
                        .foregroundStyle(dashboard.qualityCriticalCount > 0 ? .red : .orange)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(24)
        }
        .navigationTitle("总览")
    }

    private func unavailable(_ reason: DashboardUnavailableReason) -> some View {
        ContentUnavailableView(
            "总览暂不可用",
            systemImage: "exclamationmark.triangle",
            description: Text(reason == .missingExchangeRate ? "缺少换算到报告币种所需的汇率，请先完善数据质量。" : reason == .missingValuation ? "至少一项资产缺少当前估值，请先补充估值。" : "账本数据无法安全汇总，请检查数据质量。")
        )
    }
}

#Preview("Dashboard") {
    Group {
        if let snapshot = try? PreviewData.sampleSnapshot() {
            DashboardView(snapshot: snapshot, referenceDate: snapshot.updatedAt)
                .frame(width: 980, height: 640)
        } else {
            ContentUnavailableView("预览数据不可用", systemImage: "exclamationmark.triangle")
        }
    }
}
