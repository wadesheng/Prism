import SwiftUI

struct SettingsView: View {
    let context: SharedAppContext
    let preferences: AppPreferences
    let providerPreferences: MarketDataProviderPreferences
    let intelligencePreferences: IntelligencePreferences

    var body: some View {
        TabView {
            GeneralSettingsView(context: context, preferences: preferences)
                .tabItem { Label("常规", systemImage: "gearshape") }

            PrivacySettingsView()
                .tabItem { Label("隐私", systemImage: "hand.raised") }

            DataSettingsView()
                .tabItem { Label("数据", systemImage: "externaldrive") }

            DataProviderSettingsView(
                context: context,
                preferences: providerPreferences
            )
            .tabItem { Label("行情", systemImage: "chart.line.uptrend.xyaxis") }

            IntelligenceSettingsView(
                context: context,
                preferences: intelligencePreferences
            )
            .tabItem { Label("资讯", systemImage: "newspaper") }
        }
        .frame(width: 720, height: 600)
    }
}

private struct DataSettingsView: View {
    var body: some View {
        Form {
            Section("本地账本") {
                LabeledContent("存储目录", value: AppBootstrap.storageDirectoryDisplayName)
                    .help("为保护隐私，设置中不显示完整用户主目录路径。")
                LabeledContent("存储方式", value: "本地加密 SQLite")
                Text("完整用户主目录不会显示在这里。\(AppBootstrap.keyProtectionDisplayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("备份") {
                LabeledContent("备份与恢复", value: "即将推出（当前不可用）")
                Text("当前版本不会创建自动备份，也没有恢复入口；请勿依赖尚未生成的备份。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
