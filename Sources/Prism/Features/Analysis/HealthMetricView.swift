import SwiftUI

struct HealthMetricView: View {
    let metric: HealthMetricPresentation

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: metric.systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            Text(metric.title)
                .font(.callout.weight(.medium))
                .frame(width: 150, alignment: .leading)
            Text(metric.display.text)
                .font(
                    metric.display.isAvailable
                        ? .headline : .callout
                )
                .foregroundStyle(metric.display.isAvailable ? .primary : .secondary)
                .monospacedDigit()
                .frame(width: 150, alignment: .leading)
            Text(metric.formulaExplanation)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 12)
            Label(
                metric.severity.title,
                systemImage: metric.severity.symbolName
            )
            .font(.callout.weight(.medium))
            .foregroundStyle(metric.severity.color)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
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
        content
            .background(
                Color(nsColor: .controlBackgroundColor).opacity(0.55),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(.quaternary, lineWidth: 1)
            }
    }
}

extension AnalysisPresentationSeverity {
    var title: String {
        switch self {
        case .neutral: "待复核"
        case .positive: "健康"
        case .warning: "关注"
        case .critical: "风险"
        }
    }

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
