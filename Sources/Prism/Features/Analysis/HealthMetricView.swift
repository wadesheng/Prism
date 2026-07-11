import SwiftUI

struct HealthMetricView: View {
    let metric: HealthMetricPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(metric.title, systemImage: metric.systemImage)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: metric.severity.symbolName)
                    .foregroundStyle(metric.severity.color)
                    .accessibilityHidden(true)
            }
            Text(metric.display.text)
                .font(metric.display.isAvailable ? .title2.weight(.semibold) : .callout)
                .foregroundStyle(metric.display.isAvailable ? .primary : .secondary)
                .monospacedDigit()
                .lineLimit(2)
            Text(metric.formulaExplanation)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .padding(16)
        .analysisSurface()
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func analysisSurface() -> some View {
        modifier(AnalysisSurfaceModifier())
    }
}

private struct AnalysisSurfaceModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 16))
        } else {
            content.background(
                .regularMaterial,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
    }
}

extension AnalysisPresentationSeverity {
    var color: Color {
        switch self {
        case .neutral: .secondary
        case .positive: .green
        case .warning: .orange
        case .critical: .red
        }
    }

    var symbolName: String {
        switch self {
        case .neutral: "circle.fill"
        case .positive: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .critical: "exclamationmark.octagon.fill"
        }
    }
}

private extension HealthMetricPresentation {
    var systemImage: String {
        switch metricID {
        case .emergencyFundMonths: "lifepreserver"
        case .debtRatio: "scale.3d"
        case .debtServicePressure: "creditcard.trianglebadge.exclamationmark"
        case .savingsRate: "chart.line.uptrend.xyaxis"
        }
    }
}
