import SwiftUI

struct NewsEventDetailView: View {
    let event: IntelligenceEventCard

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text("事件详情")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text(event.title)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                HStack(spacing: 10) {
                    Label(event.sourceName, systemImage: "building.columns")
                    Label(
                        event.publishedAt.formatted(date: .abbreviated, time: .shortened),
                        systemImage: "calendar"
                    )
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let excerpt = event.excerpt {
                Text(excerpt)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 9) {
                Label("为什么与你有关", systemImage: "scope")
                    .font(.headline)
                Text(event.reason)
                ForEach(event.relationships, id: \.id) { relationship in
                    HStack(alignment: .firstTextBaseline) {
                        Text(relationship.kind.displayTitle)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(relationship.evidence)
                            .textSelection(.enabled)
                    }
                    .font(.caption)
                }
            }
            .padding(14)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))

            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                GridRow {
                    Text("获取时间").foregroundStyle(.secondary)
                    Text(event.retrievedAt.formatted(date: .abbreviated, time: .standard))
                }
                GridRow {
                    Text("来源说明").foregroundStyle(.secondary)
                    Text(event.attribution)
                }
            }
            .font(.caption)

            HStack(spacing: 16) {
                Link(destination: event.originalURL) {
                    Label("在浏览器打开原文", systemImage: "arrow.up.right.square")
                }
                Link(destination: event.termsURL) {
                    Label("来源使用条款", systemImage: "doc.text")
                }
            }
            .font(.callout)
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .contain)
    }
}

private extension NewsRelationshipKind {
    var displayTitle: String {
        switch self {
        case .directHolding: "直接持仓"
        case .assetCategory: "资产类别"
        case .currency: "币种暴露"
        case .macroTopic: "宏观主题"
        }
    }
}
