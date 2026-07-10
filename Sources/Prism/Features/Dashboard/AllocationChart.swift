import Charts
import SwiftUI

struct AllocationChart: View {
    let allocation: [DashboardAllocation]
    let formatter: MoneyFormatter

    var body: some View {
        GroupBox("资产配置") {
            if allocation.isEmpty {
                ContentUnavailableView("暂无资产配置", systemImage: "chart.pie", description: Text("添加资产及当前估值后，这里会显示配置比例。"))
                    .frame(minHeight: 220)
            } else {
                HStack(spacing: 28) {
                    Chart(allocation) { item in
                        SectorMark(angle: .value("金额", item.value.amount), innerRadius: .ratio(0.62), angularInset: 1.5)
                            .foregroundStyle(by: .value("类别", item.category.displayName))
                    }
                    .chartLegend(.hidden)
                    .frame(width: 220, height: 220)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(allocation) { item in
                            HStack {
                                Text(item.category.displayName)
                                Spacer()
                                Text(formatter.string(from: item.value)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }
}
