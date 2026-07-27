import SwiftUI

struct StressScenarioView: View {
    let presentation: StressAnalysisPresentation
    let onConfigure: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("压力测试", systemImage: "waveform.path.ecg.rectangle")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button(presentation.display.isAvailable ? "调整情景" : "配置情景") {
                    onConfigure()
                }
                .buttonStyle(.bordered)
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("压力后净资产变化")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(presentation.display.text)
                        .font(
                            presentation.display.isAvailable
                                ? .title2.weight(.semibold)
                                : .callout
                        )
                        .foregroundStyle(
                            presentation.display.isAvailable ? .primary : .secondary
                        )
                        .monospacedDigit()
                }
                Spacer()
                Image(systemName: presentation.severity.symbolName)
                    .font(.title2)
                    .foregroundStyle(presentation.severity.color)
            }
            Text(presentation.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
            if !presentation.assumptions.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("情景假设")
                        .font(.headline)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 210), spacing: 8)],
                        alignment: .leading,
                        spacing: 8
                    ) {
                        ForEach(presentation.assumptions, id: \.self) { assumption in
                            Label(assumption, systemImage: "arrow.down.right.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(10)
                    .background(
                        .quaternary.opacity(0.45),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                }
            }
            if !presentation.metrics.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 180), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(presentation.metrics) { metric in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(metric.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(metric.display.text)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(
                                    metric.display.isAvailable ? .primary : .secondary
                                )
                                .monospacedDigit()
                                .lineLimit(2)
                            Text(metric.detail)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
                        .padding(10)
                        .background(
                            .quaternary.opacity(0.45),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                    }
                }
            }
            if presentation.dataGapCount > 0 {
                Label(
                    "情景中有 \(presentation.dataGapCount) 项输入缺口",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .padding(18)
        .analysisSurface()
    }
}
