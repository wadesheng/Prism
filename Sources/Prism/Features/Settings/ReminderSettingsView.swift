import SwiftUI

struct ReminderSettingsView: View {
    @Bindable var preferences: ReminderPreferences
    let controller: ReminderNotificationController

    var body: some View {
        Form {
            Section("应用内提醒") {
                LabeledContent("提醒中心", value: "始终可用")
                Text("到期、续期、目标、应急金、配置越界和数据过期提醒都在本机确定性生成，不需要系统通知权限。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("macOS 通知") {
                LabeledContent("系统权限", value: authorizationLabel)
                LabeledContent(
                    "Prism 通知",
                    value: preferences.systemNotificationsEnabled ? "已启用" : "关闭"
                )
                Text("通知只显示需要处理的事项数量，不包含资产名称、金额、目标或具体财务状况。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if preferences.systemNotificationsEnabled {
                    Picker("每日提醒时间", selection: $preferences.deliveryHour) {
                        ForEach(0..<24, id: \.self) { hour in
                            Text(String(format: "%02d:00", hour)).tag(hour)
                        }
                    }
                    Button("关闭系统通知", role: .destructive) {
                        Task { await controller.disable(preferences: preferences) }
                    }
                    .disabled(controller.isWorking)
                } else {
                    Button("启用系统通知…") {
                        Task { await controller.enable(preferences: preferences) }
                    }
                    .disabled(controller.isWorking)
                }
            }

            Section("运行边界") {
                Label(
                    "Prism 仅在应用运行时重新计算和更新下一次通知；退出后不承诺后台刷新。",
                    systemImage: "info.circle"
                )
                .foregroundStyle(.secondary)
                Text("系统可能在 Prism 退出后投递已经安排的一次通用提醒，但内容不会继续随账本变化更新。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if controller.isWorking || controller.errorMessage != nil {
                Section("状态") {
                    if controller.isWorking {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在更新系统通知设置…")
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let error = controller.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task { await controller.refreshAuthorization() }
    }

    private var authorizationLabel: String {
        switch controller.authorization {
        case .unknown: "正在检查"
        case .notRequested: "尚未请求"
        case .denied: "已拒绝"
        case .authorized: "已允许"
        }
    }
}
