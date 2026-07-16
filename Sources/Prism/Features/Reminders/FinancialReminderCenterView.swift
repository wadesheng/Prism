import SwiftUI

struct FinancialReminderCenterView: View {
    let reminders: [FinancialReminder]
    let referenceDate: Date
    @State private var filter: ReminderFilter = .all

    private var visibleReminders: [FinancialReminder] {
        switch filter {
        case .all: reminders
        case .critical: reminders.filter { $0.severity == .critical }
        case .warning: reminders.filter { $0.severity == .warning }
        case .info: reminders.filter { $0.severity == .info }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                summary
                Picker("提醒筛选", selection: $filter) {
                    ForEach(ReminderFilter.allCases) { option in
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
                            ReminderCard(reminder: reminder)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .navigationTitle(AppSection.reminders.title)
        .background(Color(nsColor: .windowBackgroundColor))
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

private enum ReminderFilter: String, CaseIterable, Identifiable {
    case all, critical, warning, info
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "全部"
        case .critical: "立即"
        case .warning: "近期"
        case .info: "计划"
        }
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
            }
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(.quaternary, lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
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
