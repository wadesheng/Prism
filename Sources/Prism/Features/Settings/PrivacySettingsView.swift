import SwiftUI

enum PrivacySettingsCopy {
    static let cloudAnalysisExplanation =
        "允许 Prism 将完整资产与持仓发送给已配置的 OpenAI API，用于云端分析。"
    static let providerUnavailable =
        "当前未配置任何云端 Provider；即使同意，Prism 也不会发送数据。"
    static let permanentlyExcluded =
        "身份、账号与凭证永远不会发送。"
}

struct PrivacySettingsView: View {
    let preferences: AppPreferences

    @State private var isShowingCloudConsentConfirmation = false

    var body: some View {
        Form {
            Section("云端分析") {
                Toggle("允许云端分析完整资产与持仓", isOn: cloudConsent)
                    .help("开启前会再次确认发送范围；关闭会立即生效。")
                    .accessibilityLabel("允许云端分析完整资产与持仓")

                Text(PrivacySettingsCopy.cloudAnalysisExplanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Label(
                    PrivacySettingsCopy.providerUnavailable,
                    systemImage: "icloud.slash"
                )
                .foregroundStyle(.secondary)
                Label(
                    PrivacySettingsCopy.permanentlyExcluded,
                    systemImage: "person.crop.circle.badge.xmark"
                )
                .foregroundStyle(.secondary)
            }

            Section("本地保护") {
                LabeledContent("本地加密存储", value: "已启用")
                Text("账本保存在本地加密 SQLite 中，密钥由 macOS 钥匙串保护。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("使用分析") {
                LabeledContent(
                    "分析数据共享",
                    value: preferences.analyticsSharing ? "开启" : "关闭且不可开启"
                )
                Text("Prism 当前不收集或共享产品使用分析。此设置没有开启入口。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .alert(
            "确认允许云端分析？",
            isPresented: $isShowingCloudConsentConfirmation
        ) {
            Button("取消", role: .cancel) {
                preferences.cloudAnalysisConsent = false
            }
            Button("确认开启", role: .destructive) {
                preferences.cloudAnalysisConsent = true
            }
        } message: {
            Text(
                PrivacySettingsCopy.cloudAnalysisExplanation
                    + "\n\n"
                    + PrivacySettingsCopy.providerUnavailable
                    + "\n\n"
                    + PrivacySettingsCopy.permanentlyExcluded
            )
        }
    }

    private var cloudConsent: Binding<Bool> {
        Binding(
            get: { preferences.cloudAnalysisConsent },
            set: { requestedValue in
                if requestedValue {
                    preferences.cloudAnalysisConsent = false
                    isShowingCloudConsentConfirmation = true
                } else {
                    isShowingCloudConsentConfirmation = false
                    preferences.cloudAnalysisConsent = false
                }
            }
        )
    }
}
