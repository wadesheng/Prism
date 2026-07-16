import SwiftUI

struct HoldingsIntelligenceView: View {
    let controller: HoldingsIntelligenceController?
    let failureMessage: String?
    let retry: (() async -> Void)?
    let marketDataController: MarketDataController?
    let query: String
    let session: WorkspaceSession

    var body: some View {
        Group {
            if let controller {
                workspace(controller)
            } else {
                unavailable
            }
        }
        .navigationTitle(AppSection.intelligence.title)
        .toolbar {
            ToolbarItemGroup {
                Button {
                    Task { await controller?.refresh() }
                } label: {
                    Label("刷新资讯", systemImage: "arrow.clockwise")
                }
                .disabled(controller == nil || controller?.isRefreshing == true)
                .help("刷新与当前持仓相关的官方资讯")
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
        let projection = IntelligenceWorkspaceProjection(
            events: presentation.eventCards,
            query: query,
            filter: session.intelligenceFilter,
            readEventIDs: controller.readNewsEventIDs,
            temporarilyRetainedReadEventID: session.temporarilyRetainedReadEventID,
            selection: session.intelligenceSelection
        )
        return HSplitView {
            eventList(
                presentation,
                projection: projection,
                readEventIDs: controller.readNewsEventIDs
            )
                .frame(minWidth: 250, idealWidth: 290, maxWidth: 340)

            detailPane(
                presentation,
                projection: projection,
                controller: controller
            )
        }
        .onAppear {
            session.beginIntelligenceVisit(
                readEventIDs: controller.readNewsEventIDs
            )
        }
        .onDisappear { session.endIntelligenceVisit() }
        .onChange(of: projection.visibleEventIDs, initial: true) { _, ids in
            session.reconcileIntelligenceSelection(visibleEventIDs: ids)
        }
    }

    private func eventList(
        _ presentation: IntelligencePresentation,
        projection: IntelligenceWorkspaceProjection,
        readEventIDs: Set<NewsEventTargetID>
    ) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("情报工作区")
                        .font(.headline)
                    Spacer()
                    Text("\(projection.visibleEvents.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 7) {
                    Image(systemName: presentation.availability.systemImage)
                        .foregroundStyle(presentation.availability.status.tint)
                    Text(presentation.availability.title)
                    if !presentation.failedSources.isEmpty {
                        Text("· \(presentation.failedSources.count) 个来源失败")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Picker("事件范围", selection: intelligenceFilter) {
                    ForEach(IntelligenceEventFilter.allCases) { value in
                        Text(value.title).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(14)

            Divider()

            List(selection: intelligenceSelection) {
                Section {
                    IntelligenceBriefRow(presentation: presentation)
                    .contentShape(Rectangle())
                    .tag(IntelligenceWorkspaceSelection.todayBrief)
                }

                if projection.visibleEvents.isEmpty {
                    Section {
                        IntelligenceEventListEmptyRow(
                            title: emptyListTitle(
                                presentation,
                                projection: projection
                            ),
                            message: emptyListMessage(
                                presentation,
                                projection: projection
                            ),
                            systemImage: session.intelligenceFilter == .unread
                                ? "checkmark.circle"
                                : "newspaper"
                        )
                        .selectionDisabled(true)
                    }
                } else {
                    ForEach(groupedEvents(projection.visibleEvents)) { group in
                        Section(group.date.formatted(date: .abbreviated, time: .omitted)) {
                            ForEach(group.events) { event in
                                let eventID = NewsEventTargetID(rawValue: event.id)
                                IntelligenceEventRow(
                                    event: event,
                                    isUnread: !readEventIDs.contains(eventID)
                                )
                                .contentShape(Rectangle())
                                .tag(IntelligenceWorkspaceSelection.event(eventID))
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    private func detailPane(
        _ presentation: IntelligencePresentation,
        projection: IntelligenceWorkspaceProjection,
        controller: HoldingsIntelligenceController
    ) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                switch projection.selection {
                case .todayBrief:
                    IntelligenceHeroView(
                        presentation: presentation,
                        isRefreshing: controller.isRefreshing,
                        marketPresentation: marketDataController?.presentation
                    )
                    briefView(presentation)
                case .event:
                    if let event = projection.selectedEvent {
                        NewsEventDetailView(event: event)
                            .id(event.id)
                            .onAppear {
                                let eventID = NewsEventTargetID(rawValue: event.id)
                                guard session.confirmNewsEventDetailVisible(
                                    eventID,
                                    visibleEventIDs: projection.visibleEventIDs
                                ) else { return }
                                Task { await controller.markRead(eventID) }
                            }
                        FailedSourcesDisclosure(sources: presentation.failedSources)
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .id(projection.selection)
    }

    private func briefView(_ presentation: IntelligencePresentation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("今日简报")
                    .font(.title2.weight(.semibold))
                Spacer()
                Text("事实模式")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if presentation.briefSections.isEmpty {
                ContentUnavailableView(
                    "尚无今日简报",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text(
                        !presentation.hasCompletedCoverageCheck
                            ? "尚未完成资讯覆盖检查。刷新后将检查当前持仓、资产类别、币种与已启用宏观主题。"
                            : presentation.eventCards.isEmpty
                            ? "已检查当前持仓、资产类别、币种与已启用宏观主题，暂未形成可解释的相关事件。"
                            : "刷新资讯后，Prism 会生成带来源依据的事实简报。"
                    )
                )
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ForEach(presentation.briefSections) { section in
                    IntelligenceBriefSectionView(section: section)
                }
            }
            FailedSourcesDisclosure(sources: presentation.failedSources)
        }
    }

    private func groupedEvents(
        _ events: [IntelligenceEventCard]
    ) -> [IntelligenceEventDayGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: events) {
            calendar.startOfDay(for: $0.publishedAt)
        }
        return grouped.keys.sorted(by: >).map {
            IntelligenceEventDayGroup(date: $0, events: grouped[$0] ?? [])
        }
    }

    private var intelligenceSelection: Binding<IntelligenceWorkspaceSelection?> {
        Binding(
            get: { session.intelligenceSelection },
            set: { session.selectIntelligenceItem($0) }
        )
    }

    private var intelligenceFilter: Binding<IntelligenceEventFilter> {
        Binding(
            get: { session.intelligenceFilter },
            set: { session.updateIntelligenceFilter($0) }
        )
    }

    private func emptyListTitle(
        _ presentation: IntelligencePresentation,
        projection: IntelligenceWorkspaceProjection
    ) -> String {
        if !presentation.hasCompletedCoverageCheck { return "尚未完成覆盖检查" }
        if presentation.eventCards.isEmpty { return "暂无相关事件" }
        if projection.searchResults.isEmpty { return "没有匹配的事件" }
        return session.intelligenceFilter == .unread ? "没有未读事件" : "暂无相关事件"
    }

    private func emptyListMessage(
        _ presentation: IntelligencePresentation,
        projection: IntelligenceWorkspaceProjection
    ) -> String {
        if !presentation.hasCompletedCoverageCheck {
            return "刷新资讯后，将检查当前持仓、资产类别、币种及已启用宏观主题。"
        }
        if presentation.eventCards.isEmpty {
            return "已检查当前持仓、资产类别、币种及已启用宏观主题，当前没有形成确定性关系的事件。"
        }
        if projection.searchResults.isEmpty {
            return "尝试搜索事件标题、来源或资产关联原因。"
        }
        return "本次会话中打开过的事件仍可在“全部”中查看。"
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            ContentUnavailableView(
                failureMessage == nil ? "正在准备情报" : "情报不可用",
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

private struct IntelligenceBriefRow: View {
    let presentation: IntelligencePresentation

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "doc.text")
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text("今日简报")
                    .fontWeight(.semibold)
                Text("\(presentation.metrics.relatedEventCount) 条相关事件 · \(presentation.availability.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct IntelligenceEventListEmptyRow: View {
    let title: String
    let message: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: systemImage)
                .font(.callout.weight(.medium))
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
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
                .foregroundStyle(.primary)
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
        }
    }
}
