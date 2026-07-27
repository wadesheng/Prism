import SwiftUI

struct SidebarView: View {
    @Binding var selection: PrimaryWorkspace
    let reminderCount: Int
    let onOpenReview: () -> Void
    let onOpenDataQuality: () -> Void

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(PrimaryWorkspace.allCases) { workspace in
                    Label(workspace.title, systemImage: workspace.systemImage)
                        .tag(workspace)
                }
            }

            Section("复核") {
                Button(action: onOpenReview) {
                    HStack {
                        Label("待复核事项", systemImage: "checklist")
                        Spacer()
                        if reminderCount > 0 {
                            Text("\(reminderCount)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                                .accessibilityLabel("没有待复核事项")
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    reminderCount > 0
                        ? "待复核事项，\(reminderCount) 项"
                        : "待复核事项，目前为空"
                )

                Button(action: onOpenDataQuality) {
                    Label("数据完整性", systemImage: "checkmark.shield")
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Prism")
        .safeAreaInset(edge: .bottom) {
            HStack {
                Label("本地加密", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .help("打开设置")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}
