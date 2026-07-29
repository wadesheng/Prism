import SwiftUI

struct AdvisorReportView: View {
    let report: AdvisorReportPresentation
    let openDeterministicProposal: (ActionPlanProposal) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            narrativeSection("结论", symbol: "sparkles", emphasis: true) {
                reportItem(report.conclusion, showsEvidence: false)
            }

            narrativeSection("依据", symbol: "checkmark.seal") {
                if !report.keyMetrics.isEmpty {
                    Label("关键指标", systemImage: "chart.bar.xaxis")
                        .font(.subheadline.weight(.semibold))
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 180), spacing: 10)],
                        alignment: .leading,
                        spacing: 10
                    ) {
                        ForEach(report.keyMetrics, id: \.self) { fact in
                            keyMetric(fact)
                        }
                    }
                }
                itemSummaries(
                    report.decisionEvidence,
                    emptyText: "本次结论主要由上方关键指标支持。"
                )
            }

            narrativeSection("影响", symbol: "exclamationmark.triangle") {
                itemSummaries(
                    report.impactItems,
                    emptyText:
                        "当前本地证据没有支持额外影响；这不代表未录入范围不存在风险。"
                )
            }

            narrativeSection("下一步", symbol: "arrow.right.circle") {
                itemSummaries(
                    report.actionItems,
                    emptyText:
                        "先处理本地分析或数据补全中心列出的首项问题；在资产、负债、现金流、目标或估值变化前，无需重复生成报告。"
                )
            }

            narrativeSection(
                "完成条件",
                symbol: "checkmark.circle"
            ) {
                itemSummaries(
                    report.completionConditions,
                    emptyText:
                        "本次没有独立完成条件；请以本地分析和数据补全中心的完成条件为准。"
                )
            }

            narrativeSection(
                "重新评估条件",
                symbol: "arrow.clockwise.circle"
            ) {
                itemSummaries(
                    report.reassessmentConditions,
                    emptyText:
                        "资产、负债、现金流、目标、估值或本地证据发生变化后，再重新生成解释。"
                )
            }

            DisclosureGroup("查看报告依据") {
                VStack(alignment: .leading, spacing: 14) {
                    Label(report.accountEvidenceText, systemImage: "building.columns")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Label(report.newsCoverageText, systemImage: "newspaper")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(report.sections) { section in
                        VStack(alignment: .leading, spacing: 10) {
                            Label(section.title, systemImage: section.symbolName)
                                .font(.headline)
                            ForEach(section.items) { item in
                                reportItem(item)
                                if item.id != section.items.last?.id { Divider() }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .reportSurface()
                    }

                    metadataRow
                }
                .padding(.top, 10)
            }
            .font(.headline)
            .padding(14)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder
    private func narrativeSection<Content: View>(
        _ title: String,
        symbol: String,
        emphasis: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.headline)
            content()
        }
        .reportSurface(emphasis: emphasis)
    }

    @ViewBuilder
    private func itemSummaries(
        _ items: [AdvisorReportItemPresentation],
        emptyText: String
    ) -> some View {
        if items.isEmpty {
            Text(emptyText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(items) { item in
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(.secondary)
                            .frame(width: 5, height: 5)
                            .padding(.top, 7)
                        reportItem(item, showsEvidence: false)
                    }
                }
            }
        }
    }

    private func reportItem(
        _ item: AdvisorReportItemPresentation,
        showsEvidence: Bool = true
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.summary)
                .fixedSize(horizontal: false, vertical: true)
            if showsEvidence, !item.evidence.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("本地依据")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(item.evidence, id: \.self) { fact in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Circle()
                                .fill(.secondary)
                                .frame(width: 4, height: 4)
                            Text(fact)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if showsEvidence, !item.newsCitations.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("本地资讯引用")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(item.newsCitations) { citation in
                        Link(destination: citation.originalURL) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(citation.title)
                                Text("\(citation.sourceName) · \(citation.publishedAtText)")
                                    .font(.caption2)
                                Text(citation.attributionText)
                                    .font(.caption2)
                            }
                        }
                        .buttonStyle(.link)
                    }
                }
            }
            if item.proposalTaskID != nil {
                if let proposal = item.deterministicProposal {
                    Button("查看确定性计划") {
                        openDeterministicProposal(proposal)
                    }
                    .buttonStyle(.link)
                } else {
                    Button("数据已变化") {}
                        .buttonStyle(.link)
                        .disabled(true)
                        .help("对应的确定性提案已不存在或当前账本基础已变化。")
                }
            }
        }
    }

    private var metadataRow: some View {
        HStack(spacing: 8) {
            metadata(report.confidenceText, symbol: "gauge.with.dots.needle.50percent")
            metadata(report.generatedAtText, symbol: "clock")
            metadata(report.ledgerRevisionText, symbol: "books.vertical")
            metadata(report.modelText, symbol: "cpu")
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private func metadata(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.quaternary, in: Capsule())
    }

    private func keyMetric(_ fact: String) -> some View {
        let parts = fact.split(separator: "：", maxSplits: 1).map(String.init)
        return VStack(alignment: .leading, spacing: 4) {
            Text(parts.first ?? fact)
                .font(.caption)
                .foregroundStyle(.secondary)
            if parts.count == 2 {
                Text(parts[1])
                    .font(.callout.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
    }
}

private extension View {
    func reportSurface(emphasis: Bool = false) -> some View {
        frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(16)
            .background(
                emphasis ? AnyShapeStyle(.tint.opacity(0.1)) : AnyShapeStyle(.thinMaterial),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(.quaternary, lineWidth: 1)
            }
    }
}
