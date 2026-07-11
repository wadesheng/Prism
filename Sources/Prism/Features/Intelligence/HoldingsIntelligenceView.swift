import SwiftUI

struct HoldingsIntelligenceView: View {
    let controller: HoldingsIntelligenceController?
    let failureMessage: String?
    let retry: (() async -> Void)?
    let marketDataController: MarketDataController?
    let query: String

    @State private var selectedEventID: String?
    @State private var filter: IntelligenceEventFilter = .all
    @State private var readEventIDs: Set<String> = []

    var body: some View {
        Group {
            if let controller {
                workspace(controller)
            } else {
                unavailable
            }
        }
        .navigationTitle("持仓情报")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    Task { await controller?.refresh() }
                } label: {
                    Label("刷新资讯", systemImage: "arrow.clockwise")
                }
                .disabled(controller == nil || controller?.isRefreshing == true)
                .help("刷新与当前持仓相关的官方资讯")

                Button {
                    Task { await controller?.generateNarrative() }
                } label: {
                    Label("本地分析", systemImage: "sparkles")
                }
                .disabled(
                    controller == nil || controller?.latestBrief == nil
                        || controller?.isRefreshing == true
                )
                .help("使用已配置的本地 Ollama 解释当前事实简报；不会切换云端")
            }
        }
    }

    private func workspace(_ controller: HoldingsIntelligenceController) -> some View {
        let presentation = IntelligencePresentation.make(
            snapshot: controller.snapshot,
            brief: controller.latestBrief,
            status: controller.status,
            lastRefreshAt: controller.lastRefreshAt,
            errorMessage: controller.lastErrorMessage
        )
        return HSplitView {
            eventList(presentation)
                .frame(minWidth: 250, idealWidth: 290, maxWidth: 340)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    IntelligenceHeroView(
                        presentation: presentation,
                        isRefreshing: controller.isRefreshing,
                        marketPresentation: marketDataController?.presentation
                    )
                    briefView(presentation)
                    if let selected = presentation.eventCards.first(where: {
                        $0.id == selectedEventID
                    }) {
                        NewsEventDetailView(event: selected)
                    } else if !presentation.eventCards.isEmpty {
                        ContentUnavailableView(
                            "选择一条相关事件",
                            systemImage: "newspaper",
                            description: Text("查看来源、关联依据、许可说明与原始链接。")
                        )
                        .frame(maxWidth: .infinity, minHeight: 180)
                    }
                }
                .padding(22)
                .frame(maxWidth: 980)
                .frame(maxWidth: .infinity)
            }
        }
        .onChange(of: selectedEventID) { _, value in
            if let value { readEventIDs.insert(value) }
        }
        .onChange(of: presentation.eventCards.map(\.id)) { _, ids in
            if let selectedEventID, !ids.contains(selectedEventID) {
                self.selectedEventID = nil
            }
        }
    }

    private func eventList(_ presentation: IntelligencePresentation) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("相关事件")
                        .font(.headline)
                    Spacer()
                    Text("\(filteredEvents(presentation).count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Picker("事件范围", selection: $filter) {
                    ForEach(IntelligenceEventFilter.allCases) { value in
                        Text(value.title).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(14)

            Divider()

            if filteredEvents(presentation).isEmpty {
                ContentUnavailableView(
                    filter == .unread ? "没有未读事件" : "暂无相关事件",
                    systemImage: filter == .unread ? "checkmark.circle" : "newspaper",
                    description: Text("资讯只会在存在可解释的持仓、类别、币种或宏观关系时出现。")
                )
            } else {
                List(selection: $selectedEventID) {
                    ForEach(groupedEvents(presentation)) { group in
                        Section(group.date.formatted(date: .abbreviated, time: .omitted)) {
                            ForEach(group.events) { event in
                                IntelligenceEventRow(
                                    event: event,
                                    isUnread: !readEventIDs.contains(event.id)
                                )
                                .tag(event.id)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
    }

    private func briefView(_ presentation: IntelligencePresentation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("每日简报")
                    .font(.title2.weight(.semibold))
                Spacer()
                if let model = presentation.narrativeSummary.modelID {
                    Label(model, systemImage: "desktopcomputer")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("事实模式")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if presentation.briefSections.isEmpty {
                ContentUnavailableView(
                    "尚无每日简报",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("刷新资讯后，Prism 会先生成可核验的事实简报。")
                )
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ForEach(presentation.briefSections) { section in
                    IntelligenceBriefSectionView(section: section)
                }
                NarrativeEvidenceFooter(summary: presentation.narrativeSummary)
                FailedSourcesDisclosure(sources: presentation.failedSources)
            }
        }
    }

    private func filteredEvents(
        _ presentation: IntelligencePresentation
    ) -> [IntelligenceEventCard] {
        presentation.eventCards.filter { event in
            let matchesFilter = filter == .all || !readEventIDs.contains(event.id)
            let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchesQuery = normalizedQuery.isEmpty
                || event.title.localizedCaseInsensitiveContains(normalizedQuery)
                || event.sourceName.localizedCaseInsensitiveContains(normalizedQuery)
                || event.reason.localizedCaseInsensitiveContains(normalizedQuery)
            return matchesFilter && matchesQuery
        }
    }

    private func groupedEvents(
        _ presentation: IntelligencePresentation
    ) -> [IntelligenceEventDayGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: filteredEvents(presentation)) {
            calendar.startOfDay(for: $0.publishedAt)
        }
        return grouped.keys.sorted(by: >).map {
            IntelligenceEventDayGroup(date: $0, events: grouped[$0] ?? [])
        }
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            ContentUnavailableView(
                failureMessage == nil ? "正在准备持仓情报" : "持仓情报不可用",
                systemImage: failureMessage == nil ? "newspaper" : "exclamationmark.triangle",
                description: Text(
                    failureMessage ?? "正在打开独立的本地加密资讯缓存。"
                )
            )
            if failureMessage != nil, let retry {
                Button("重试初始化") { Task { await retry() } }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct IntelligenceEventDayGroup: Identifiable {
    var id: Date { date }
    let date: Date
    let events: [IntelligenceEventCard]
}

private enum IntelligenceEventFilter: String, CaseIterable, Identifiable {
    case unread
    case all
    var id: String { rawValue }
    var title: String { self == .unread ? "未读" : "全部" }
}

private struct IntelligenceEventRow: View {
    let event: IntelligenceEventCard
    let isUnread: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Circle()
                .fill(isUnread ? Color.accentColor : .clear)
                .frame(width: 6, height: 6)
                .padding(.top, 6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(event.title)
                    .fontWeight(isUnread ? .semibold : .regular)
                    .lineLimit(2)
                Text(event.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(event.publishedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(isUnread ? "未读，" : "")\(event.title)，\(event.reason)")
    }
}

private struct IntelligenceHeroView: View {
    let presentation: IntelligencePresentation
    let isRefreshing: Bool
    let marketPresentation: MarketDataPresentation?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: presentation.availability.systemImage)
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(presentation.availability.status.tint)
                    .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 5) {
                    Text("今日与你有关")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Text(presentation.availability.title)
                        .font(.title2.weight(.semibold))
                    Text(presentation.availability.message)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isRefreshing { ProgressView().controlSize(.small) }
            }

            HStack(spacing: 12) {
                IntelligenceMetricTile(
                    value: "\(presentation.metrics.relatedEventCount)",
                    label: "相关事件",
                    systemImage: "newspaper"
                )
                IntelligenceMetricTile(
                    value: "\(presentation.metrics.exposureCount)",
                    label: "覆盖暴露",
                    systemImage: "scope"
                )
                IntelligenceMetricTile(
                    value: presentation.metrics.sourceCoverage.formatted(.percent.precision(.fractionLength(0))),
                    label: "来源覆盖",
                    systemImage: "network"
                )
            }

            HStack(spacing: 8) {
                if let lastRefreshAt = presentation.lastRefreshAt {
                    Label(
                        "最近刷新 \(lastRefreshAt.formatted(date: .abbreviated, time: .shortened))",
                        systemImage: "clock"
                    )
                }
                Spacer()
                if let marketPresentation {
                    Label(
                        "行情：\(marketPresentation.overallStatus.title)",
                        systemImage: marketPresentation.overallStatus.systemImage
                    )
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .contain)
    }
}

private struct IntelligenceMetricTile: View {
    let value: String
    let label: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(label, systemImage: systemImage)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct IntelligenceBriefSectionView: View {
    let section: IntelligenceBriefSection

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(section.kind.title, systemImage: section.kind.systemImage)
                .font(.headline)
                .foregroundStyle(section.kind == .localInferences ? .purple : .primary)
            ForEach(section.items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.text)
                    if let detail = item.detail {
                        Text(detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Text("证据 \(item.citations.count) 条")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if item.id != section.items.last?.id { Divider() }
            }
        }
        .padding(16)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(section.accessibilityLabel)
    }
}

private struct NarrativeEvidenceFooter: View {
    let summary: IntelligenceNarrativeSummary

    var body: some View {
        if !summary.risks.isEmpty || !summary.dataGaps.isEmpty || summary.confidence != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let confidence = summary.confidence {
                    LabeledContent("本地推断置信度", value: "\(confidence)")
                }
                if !summary.risks.isEmpty {
                    LabeledContent("风险", value: summary.risks.joined(separator: "；"))
                }
                if !summary.dataGaps.isEmpty {
                    LabeledContent("数据缺口", value: summary.dataGaps.joined(separator: "；"))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private struct FailedSourcesDisclosure: View {
    let sources: [IntelligenceFailedSource]

    var body: some View {
        if !sources.isEmpty {
            DisclosureGroup("本次失败来源（\(sources.count)）") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sources) { source in
                        HStack(alignment: .firstTextBaseline) {
                            Text(source.sourceID)
                                .textSelection(.enabled)
                            Spacer()
                            Text(source.errorCode)
                                .foregroundStyle(.secondary)
                            if let retryAfter = source.retryAfter {
                                Text("可重试：\(retryAfter.formatted(date: .omitted, time: .shortened))")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.caption)
                    }
                }
                .padding(.top, 8)
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

private extension IntelligenceAvailability {
    var tint: Color {
        switch self {
        case .available: .green
        case .partial, .stale: .orange
        case .unavailable: .secondary
        case .unlicensed: .red
        case .aiUnavailable: .purple
        }
    }
}
