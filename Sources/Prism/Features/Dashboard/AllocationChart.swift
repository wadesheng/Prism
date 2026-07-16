import Charts
import SwiftUI

struct AllocationChart: View {
    let allocation: [DashboardAllocation]
    let formatter: MoneyFormatter

    var body: some View {
        GroupBox("资产类别集中度") {
            if allocation.isEmpty {
                ContentUnavailableView(
                    "暂无资产类别集中度",
                    systemImage: "chart.pie",
                    description: Text("添加资产及当前估值后，这里会显示各资产类别的当前价值占比。")
                )
                    .frame(minHeight: 220)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 28) {
                        chart
                        legend
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        chart
                            .frame(maxWidth: .infinity, alignment: .center)
                        legend
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    private var chart: some View {
        Chart(allocation) { item in
            SectorMark(
                angle: .value("金额", item.value.amount),
                innerRadius: .ratio(0.62),
                angularInset: 1.5
            )
            .foregroundStyle(by: .value("类别", item.category.displayName))
        }
        .chartLegend(.hidden)
        .frame(width: 220, height: 220)
        .accessibilityLabel("资产类别集中度")
        .accessibilityValue(allocation.map {
            "\($0.category.displayName) \(formatter.accessibilityString(from: $0.value))"
        }.joined(separator: "，"))
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(allocation) { item in
                HStack {
                    Text(item.category.displayName)
                    Spacer()
                    Text(formatter.string(from: item.value))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
