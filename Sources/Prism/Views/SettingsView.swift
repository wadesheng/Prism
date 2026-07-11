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

            PrivacySettingsView(preferences: preferences)
                .tabItem { Label("隐私", systemImage: "hand.raised") }

            DataSettingsView()
                .tabItem { Label("数据", systemImage: "externaldrive") }

            DataProviderSettingsView(
                context: context,
                preferences: providerPreferences
            )
            .tabItem { Label("行情", systemImage: "chart.line.uptrend.xyaxis") }

            AISettingsView(preferences: preferences)
                .tabItem { Label("AI", systemImage: "sparkles") }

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
                LabeledContent("存储目录", value: "Application Support/Prism")
                    .help("为保护隐私，设置中不显示完整用户主目录路径。")
                LabeledContent("存储方式", value: "本地加密 SQLite")
                Text("完整用户主目录不会显示在这里。账本密钥保存在 macOS 钥匙串。")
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

private struct AISettingsView: View {
    let preferences: AppPreferences

    var body: some View {
        Form {
            Section("Provider 状态") {
                LabeledContent("本地模型", value: "请在“资讯”中配置 Ollama")
                LabeledContent("OpenAI Provider", value: "未配置")
                Text("持仓情报可调用仅限回环地址的本地 Ollama。Prism 不会把失败请求回退到 OpenAI 或其他云端模型。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("云端分析同意") {
                LabeledContent("状态", value: consentStatus)
                Text(PrivacySettingsCopy.providerUnavailable)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var consentStatus: String {
        preferences.cloudAnalysisConsent
            ? "已同意 · 无 Provider，不发送"
            : "关闭"
    }
}
