import Charts
import SwiftUI

struct ReturnsAndRiskView: View {
    let presentation: ReturnsAndRiskPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("收益与风险", systemImage: "chart.xyaxis.line")
                .font(.title3.weight(.semibold))

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 185), spacing: 12)],
                spacing: 12
            ) {
                ForEach(presentation.metrics) { metric in
                    metricCard(metric)
                }
            }

            if !presentation.riskContributions.isEmpty {
                Divider()
                Text("风险贡献拆解")
                    .font(.headline)
                Chart(presentation.riskContributions) { point in
                    BarMark(
                        x: .value("风险占比", point.value),
                        y: .value("资产", point.label)
                    )
                    .foregroundStyle(point.value < 0 ? .green : .orange)
                    .annotation(position: .trailing) {
                        Text(point.value, format: .percent.precision(.fractionLength(1)))
                            .font(.caption2)
                            .monospacedDigit()
                    }
                }
                .frame(minHeight: 160)
                .accessibilityLabel("逐资产风险贡献图")
            }
        }
        .padding(18)
        .analysisSurface()
    }

    private func metricCard(_ metric: AnalysisMetricCardPresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(metric.title)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Image(systemName: metric.severity.symbolName)
                    .foregroundStyle(metric.severity.color)
                    .accessibilityHidden(true)
            }
            Text(metric.display.text)
                .font(metric.display.isAvailable ? .title3.weight(.semibold) : .caption)
                .foregroundStyle(metric.display.isAvailable ? .primary : .secondary)
                .monospacedDigit()
                .lineLimit(3)
            Text(metric.detail)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .padding(13)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}
