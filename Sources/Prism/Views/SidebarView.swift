import SwiftUI

struct SidebarView: View {
    @Binding var selection: PrimaryWorkspace?
    let reminderCount: Int
    let onOpenReview: () -> Void

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(PrimaryWorkspace.allCases) { workspace in
                    Label(workspace.title, systemImage: workspace.systemImage)
                        .tag(workspace)
                        .accessibilityIdentifier(
                            "sidebar.workspace."
                                + workspace.id
                        )
                }
            }

            Section("需要处理") {
                Button(action: onOpenReview) {
                    HStack {
                        Label("需要处理", systemImage: "checklist")
                        Spacer()
                        if reminderCount > 0 {
                            Text("\(reminderCount)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                                .accessibilityLabel("没有需要处理的事项")
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    reminderCount > 0
                        ? "需要处理，\(reminderCount) 项"
                        : "需要处理，目前为空"
                )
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
