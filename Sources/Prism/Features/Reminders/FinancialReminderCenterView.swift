import SwiftUI

struct FinancialReminderCenterView: View {
    let reminders: [FinancialReminder]
    let referenceDate: Date
    let session: WorkspaceSession

    private var visibleReminders: [FinancialReminder] {
        reminders.filter(session.reminderFilter.includes)
    }

    private var filter: Binding<FinancialReminderFilter> {
        Binding(
            get: { session.reminderFilter },
            set: { session.updateReminderFilter($0) }
        )
    }

    private var visibleReminderIDs: [FinancialReminderID] {
        visibleReminders.map { FinancialReminderID($0.id) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    summary
                    Picker("提醒筛选", selection: filter) {
                        ForEach(FinancialReminderFilter.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("按严重程度筛选提醒")

                    if visibleReminders.isEmpty {
                        ContentUnavailableView(
                            reminders.isEmpty ? "目前没有待复核事项" : "此分组没有提醒",
                            systemImage: reminders.isEmpty ? "checkmark.circle" : "line.3.horizontal.decrease.circle",
                            description: Text(emptyDescription)
                        )
                        .frame(maxWidth: .infinity, minHeight: 280)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(visibleReminders) { reminder in
                                reminderRow(reminder)
                                    .id(WorkspaceScrollAnchor.reminder(
                                        FinancialReminderID(reminder.id)
                                    ))
                            }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: 980, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .onChange(of: visibleReminderIDs, initial: true) { _, _ in
                reconcileSelection()
                restoreScrollPosition(using: proxy)
            }
            .onChange(of: session.currentScrollAnchor) { _, _ in
                restoreScrollPosition(using: proxy)
            }
            .onChange(of: session.selectedReminderID) { _, _ in
                reconcileSelection()
            }
        }
        .navigationTitle(AppSection.reminders.title)
    }

    @ViewBuilder
    private func reminderRow(_ reminder: FinancialReminder) -> some View {
        let reminderID = FinancialReminderID(reminder.id)
        let isSelected = session.selectedReminderID == reminderID
        if let target = FinancialReminderNavigation.target(for: reminder) {
            Button {
                open(reminderID, target: target)
            } label: {
                ReminderCard(
                    reminder: reminder,
                    isSelected: isSelected,
                    showsObjectLink: true
                )
            }
            .buttonStyle(.plain)
            .accessibilityHint("打开对应资产详情，可返回此提醒")
        } else {
                ReminderCard(
                    reminder: reminder,
                    isSelected: isSelected,
                    showsObjectLink: false
                )
        }
    }

    private func open(
        _ reminderID: FinancialReminderID,
        target: WorkspaceTarget
    ) {
        session.drillDownFromReminder(id: reminderID, to: target)
    }

    private func reconcileSelection() {
        let selectedID = session.selectedReminderID
        let reconciledID = selectedID.flatMap { visibleReminderIDs.contains($0) ? $0 : nil }
            ?? visibleReminderIDs.first

        guard selectedID != reconciledID else { return }
        session.selectReminder(id: reconciledID)
        session.updateCurrentScrollAnchor(reconciledID.map(WorkspaceScrollAnchor.reminder))
    }

    private func restoreScrollPosition(using proxy: ScrollViewProxy) {
        guard let anchor = session.currentScrollAnchor,
              let reminderID = anchor.reminderID,
              visibleReminderIDs.contains(reminderID) else { return }
        proxy.scrollTo(anchor, anchor: .center)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.blue.gradient.opacity(0.16))
                Image(systemName: reminders.isEmpty ? "bell" : "bell.badge.fill")
                    .font(.system(size: 27, weight: .semibold))
                    .foregroundStyle(.blue)
            }
            .frame(width: 62, height: 62)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text("财务提醒中心")
                    .font(.largeTitle.weight(.bold))
                Text("基于本地账本和确定性分析生成 · 更新于 \(referenceDate.formatted(date: .abbreviated, time: .shortened))")
                    .foregroundStyle(.secondary)
                Text("提醒用于复核，不代表交易建议；Prism 不会自动赎回、续期或下单。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 12) {
            ReminderSummaryCard(
                title: "需要立即复核",
                count: reminders.count { $0.severity == .critical },
                systemImage: "exclamationmark.octagon.fill",
                tint: .red
            )
            ReminderSummaryCard(
                title: "近期关注",
                count: reminders.count { $0.severity == .warning },
                systemImage: "exclamationmark.triangle.fill",
                tint: .orange
            )
            ReminderSummaryCard(
                title: "计划复核",
                count: reminders.count { $0.severity == .info },
                systemImage: "info.circle.fill",
                tint: .blue
            )
        }
    }

    private var emptyDescription: String {
        if reminders.isEmpty {
            return "已检查到期与续期日期、目标进度、应急金、配置区间和数据新鲜度。没有足够证据的项目不会生成提醒。"
        }
        return "切换到“全部”或其他严重程度查看剩余事项。"
    }
}

private struct ReminderSummaryCard: View {
    let title: String
    let count: Int
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(count.formatted())
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }
        .padding(15)
        .frame(maxWidth: .infinity)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(tint.opacity(0.18), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)，\(count) 项")
    }
}

private struct ReminderCard: View {
    let reminder: FinancialReminder
    let isSelected: Bool
    let showsObjectLink: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: reminder.kind.systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(reminder.severity.tint)
                .frame(width: 38, height: 38)
                .background(reminder.severity.tint.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(reminder.title)
                        .font(.headline)
                    Spacer()
                    Text(reminder.severity.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(reminder.severity.tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            reminder.severity.tint.opacity(0.1),
                            in: Capsule()
                        )
                }
                Text(reminder.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if showsObjectLink {
                    Label("查看对象详情", systemImage: "arrow.right.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                        .padding(.top, 2)
                }
            }
        }
        .padding(16)
        .background(
            isSelected ? Color.accentColor.opacity(0.08) : Color.clear,
            in: RoundedRectangle(cornerRadius: 16)
        )
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    isSelected ? Color.accentColor : Color.primary.opacity(0.12),
                    lineWidth: isSelected ? 2 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(reminder.title)，\(reminder.severity.label)，\(reminder.detail)"
        )
        .accessibilityValue(isSelected ? "已选择" : "")
    }
}

private extension FinancialReminderKind {
    var systemImage: String {
        switch self {
        case .assetMaturity: "calendar.badge.clock"
        case .insuranceRenewal: "shield.lefthalf.filled.badge.checkmark"
        case .goalReview: "target"
        case .emergencyFund: "lifepreserver.fill"
        case .allocationBoundary: "chart.pie.fill"
        case .staleData: "clock.badge.exclamationmark"
        case .actionPlanReview: "checklist.checked"
        case .actionPlanReconfirmation: "arrow.triangle.2.circlepath.circle.fill"
        case .accountReview: "rectangle.stack.badge.clock"
        case .liabilityReview: "creditcard.trianglebadge.exclamationmark"
        case .assetReview: "building.columns.fill"
        case .cashOverallShortfall:
            "chart.line.downtrend.xyaxis"
        case .cashAccountShortfall:
            "rectangle.stack.badge.exclamationmark"
        case .expectedCashOccurrenceDue:
            "calendar.badge.exclamationmark"
        case .cashForecastStale:
            "arrow.clockwise.circle"
        case .longTermBaselineStale:
            "calendar.badge.exclamationmark"
        case .longTermScenarioReview:
            "clock.arrow.circlepath"
        case .longTermShortfall:
            "chart.line.downtrend.xyaxis"
        case .longTermContributionGap:
            "plus.forwardslash.minus"
        }
    }
}

private extension FinancialReminderSeverity {
    var label: String {
        switch self {
        case .critical: "立即复核"
        case .warning: "近期关注"
        case .info: "计划复核"
        }
    }

    var tint: Color {
        switch self {
        case .critical: .red
        case .warning: .orange
        case .info: .blue
        }
    }
}
