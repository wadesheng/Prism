import SwiftUI

enum PrivacySettingsCopy {
    static let localAI =
        "财务账本、持仓与模型输入只交给本地 Ollama；Prism 不会发送到云端 AI，也没有云端回退。"
    static let networkBoundary =
        "联网仅用于你启用的行情 Provider、参考汇率与经过许可复核的资讯来源。"
    static let noTelemetry =
        "Prism 不上传或共享使用分析与诊断数据；加密诊断历史仅保存在当前 Mac，并可随时清除。"
}

struct PrivacySettingsView: View {
    var body: some View {
        Form {
            Section("本地 AI") {
                LabeledContent("分析边界", value: "仅限本机")
                Label(PrivacySettingsCopy.localAI, systemImage: "desktopcomputer")
                    .foregroundStyle(.secondary)
            }

            Section("本地保护") {
                LabeledContent("本地加密存储", value: "已启用")
                Text(
                    AppBootstrap.keyProtectionDisplayName
                        + " 账本、行情缓存、资讯缓存与本地诊断使用独立密钥。"
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("网络边界") {
                Label(PrivacySettingsCopy.networkBoundary, systemImage: "network")
                    .foregroundStyle(.secondary)
            }

            Section("使用分析") {
                LabeledContent("分析数据共享", value: "关闭且不可开启")
                Text(PrivacySettingsCopy.noTelemetry)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
