import SwiftUI

struct AdvisorReportView: View {
    let report: AdvisorReportPresentation
    let openDeterministicProposal: (ActionPlanProposal) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Label("概览", systemImage: "sparkles")
                    .font(.headline)
                reportItem(report.conclusion)
            }
            .reportSurface(emphasis: true)

            Label(report.accountEvidenceText, systemImage: "building.columns")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .reportSurface()

            Label(report.newsCoverageText, systemImage: "newspaper")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .reportSurface()

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 300), spacing: 12)],
                alignment: .leading,
                spacing: 12
            ) {
                ForEach(report.sections) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        Label(section.title, systemImage: section.symbolName)
                            .font(.headline)
                        if section.items.isEmpty {
                            Text("本次分析没有可验证内容。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(section.items) { item in
                                reportItem(item)
                                if item.id != section.items.last?.id {
                                    Divider()
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .reportSurface()
                }
            }

            HStack(spacing: 8) {
                metadata(report.confidenceText, symbol: "gauge.with.dots.needle.50percent")
                metadata(report.generatedAtText, symbol: "clock")
                metadata(report.ledgerRevisionText, symbol: "books.vertical")
                metadata(report.modelText, symbol: "cpu")
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }

    private func reportItem(_ item: AdvisorReportItemPresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.summary)
                .fixedSize(horizontal: false, vertical: true)
            if !item.evidence.isEmpty {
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
            if !item.newsCitations.isEmpty {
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

    private func metadata(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.quaternary, in: Capsule())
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
