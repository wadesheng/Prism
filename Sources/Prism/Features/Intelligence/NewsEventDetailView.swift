import SwiftUI

struct NewsEventDetailView: View {
    let event: IntelligenceEventCard

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                Text("相关资讯事件")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Text(event.title)
                    .font(.title.weight(.semibold))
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

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    if let excerpt = event.excerpt {
                        Text(excerpt)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("来源未提供可展示的摘要，请在浏览器中查看原始页面。")
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                        GridRow {
                            Text("来源").foregroundStyle(.secondary)
                            Text(event.sourceName)
                        }
                        GridRow {
                            Text("发布时间").foregroundStyle(.secondary)
                            Text(event.publishedAt.formatted(date: .abbreviated, time: .standard))
                        }
                        GridRow {
                            Text("获取时间").foregroundStyle(.secondary)
                            Text(event.retrievedAt.formatted(date: .abbreviated, time: .standard))
                        }
                    }
                    .font(.callout)

                    Link(destination: event.originalURL) {
                        Label("在系统浏览器打开原文", systemImage: "arrow.up.right.square")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            } label: {
                Label("来源事实", systemImage: "text.quote")
                    .font(.headline)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Text(event.reason)
                        .font(.body.weight(.medium))

                    ForEach(event.relationships, id: \.id) { relationship in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(relationship.title)
                                    .font(.callout.weight(.medium))
                                Spacer()
                                Text(relationship.strengthLabel)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(relationship.anonymousExposure)
                                .font(.caption.weight(.medium))
                            Text(relationship.evidenceSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(relationship.ruleReference)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        if relationship.id != event.relationships.last?.id {
                            Divider()
                        }
                    }

                    Text("资产关系只解释资讯为何进入你的工作区，不代表资产已经受到影响。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            } label: {
                Label("资产关系", systemImage: "scope")
                    .font(.headline)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    Text("当前未生成情景推断")
                        .font(.callout.weight(.medium))
                    Text("本页保持事实模式，不根据标题猜测价格方向、风险变化或投资影响，也不构成证券建议。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            } label: {
                Label("情景推断", systemImage: "arrow.triangle.branch")
                    .font(.headline)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                        GridRow {
                            Text("许可标识").foregroundStyle(.secondary)
                            Text(event.licenseID).textSelection(.enabled)
                        }
                        GridRow {
                            Text("允许用途").foregroundStyle(.secondary)
                            Text(event.permittedUse.displayTitle)
                        }
                        GridRow {
                            Text("来源署名").foregroundStyle(.secondary)
                            Text(event.attribution).textSelection(.enabled)
                        }
                    }
                    .font(.callout)

                    Link(destination: event.termsURL) {
                        Label("查看来源使用条款", systemImage: "doc.text")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            } label: {
                Label("来源与许可", systemImage: "checkmark.shield")
                    .font(.headline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

private extension ExternalDataUse {
    var displayTitle: String {
        switch self {
        case .developmentOnly: "仅开发使用"
        case .personalOnly: "仅个人使用"
        case .commercialInternal: "允许商业内部使用"
        case .commercialDisplay: "允许商业展示"
        }
    }
}
