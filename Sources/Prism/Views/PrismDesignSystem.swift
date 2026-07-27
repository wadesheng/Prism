import SwiftUI

enum PrismTheme {
    static let accent = Color(
        red: 0.035,
        green: 0.53,
        blue: 0.50
    )
    static let contentMaxWidth: CGFloat = 1_180
    static let pagePadding: CGFloat = 28
    static let sectionSpacing: CGFloat = 28
    static let compactSpacing: CGFloat = 10
}

struct PrismPageHeader<Actions: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let actions: Actions

    init(
        _ title: String,
        subtitle: String,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.subtitle = subtitle
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.largeTitle.weight(.semibold))
                    .tracking(-0.7)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 20)
            actions
        }
    }
}

extension PrismPageHeader where Actions == EmptyView {
    init(_ title: String, subtitle: String) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

struct PrismSectionTitle: View {
    let index: Int?
    let title: String
    let subtitle: String?
    let systemImage: String?

    init(
        _ title: String,
        index: Int? = nil,
        subtitle: String? = nil,
        systemImage: String? = nil
    ) {
        self.index = index
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PrismTheme.accent)
                    .frame(width: 30, height: 30)
                    .background(
                        PrismTheme.accent.opacity(0.10),
                        in: Circle()
                    )
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(index.map { "\($0). \(title)" } ?? title)
                    .font(.headline)
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct PrismDivider: View {
    var body: some View {
        Divider()
            .overlay(.separator.opacity(0.65))
    }
}

struct PrismStatusDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

struct PrismMetric: View {
    let label: String
    let value: String
    let detail: String?
    let color: Color

    init(
        _ label: String,
        value: String,
        detail: String? = nil,
        color: Color = .primary
    ) {
        self.label = label
        self.value = value
        self.detail = detail
        self.color = color
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct PrismReviewRow: View {
    let title: String
    let detail: String
    let statusColor: Color
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                PrismStatusDot(color: statusColor)
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .frame(width: 154, alignment: .leading)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text(actionTitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
    }
}

extension View {
    func prismPageWidth() -> some View {
        frame(maxWidth: PrismTheme.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
    }

    func prismPrimaryTint() -> some View {
        tint(PrismTheme.accent)
    }
}
