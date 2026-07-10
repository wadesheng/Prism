import SwiftUI

struct SettingsView: View {
    var body: some View {
        Form {
            Text("AI、数据源、隐私、备份与通知设置将在后续阶段实现。")
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 280)
    }
}
