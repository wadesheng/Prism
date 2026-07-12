import SwiftUI

enum LocalDiagnosticsSettingsCopy {
    static let localOnly = "诊断历史仅保存在当前 Mac，不同步到其他设备。"
    static let retention = "最多保留最近 100 条，较早记录会自动移除。"
    static let noSensitiveContent = "不记录金额、持仓、账户名称、证券代码或自由文本。"
    static let clearConfirmation =
        "这会删除加密诊断文件并轮换独立密钥，不会影响财务账本、缓存或偏好设置。"
}

enum LocalDiagnosticsSettingsPolicy {
    static let allowsCopy = false
    static let allowsShare = false
    static let allowsExport = false
}

struct LocalDiagnosticsSettingsView: View {
    let controller: LocalDiagnosticsController?
    let initializationFailureMessage: String?
    let retryInitialization: () async -> Void
    let discardUnavailableHistory: () async -> Bool

    @State private var showsClearConfirmation = false
    @State private var feedback: String?

    var body: some View {
        Form {
            Section {
                localSummary
            }

            if controller?.isHistoryIncomplete == true {
                Section {
                    Label(
                        "部分操作的诊断记录未能保存；财务操作结果不受影响。",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(.orange)
                }
            }

            historyContent

            Section("管理") {
                HStack {
                    Button(
                        controller == nil ? "清除并重新开始" : "清除诊断历史",
                        role: .destructive
                    ) {
                        showsClearConfirmation = true
                    }
                    .disabled(controller?.isClearing == true)
                    Spacer()
                    if controller?.isClearing == true {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                Text(LocalDiagnosticsSettingsCopy.clearConfirmation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let feedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(
                            feedback.hasPrefix("已") ? Color.green : Color.red
                        )
                }
            }
        }
        .formStyle(.grouped)
        .task(id: controller.map { ObjectIdentifier($0) }) {
            if let controller {
                if controller.state == .idle { await controller.load() }
            } else {
                await retryInitialization()
            }
        }
        .confirmationDialog(
            "清除本机诊断历史？",
            isPresented: $showsClearConfirmation
        ) {
            Button("清除并轮换密钥", role: .destructive) {
                Task { await clearHistory() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(LocalDiagnosticsSettingsCopy.clearConfirmation)
        }
    }

    private var localSummary: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(.blue)
                    .frame(width: 34, height: 34)
                    .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text("双层本地诊断")
                        .font(.headline)
                    Text("加密历史用于自查；Apple 统一日志用于本机排障。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Label(LocalDiagnosticsSettingsCopy.localOnly, systemImage: "macbook")
                Label(LocalDiagnosticsSettingsCopy.retention, systemImage: "clock.arrow.circlepath")
                Label(LocalDiagnosticsSettingsCopy.noSensitiveContent, systemImage: "eye.slash")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var historyContent: some View {
        if let controller {
            switch controller.state {
            case .idle, .loading:
                Section("最近记录") {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在读取本机加密诊断历史…")
                            .foregroundStyle(.secondary)
                    }
                }
            case .empty:
                Section("最近记录") {
                    ContentUnavailableView(
                        "尚无诊断记录",
                        systemImage: "checkmark.shield",
                        description: Text("完成关键操作后，固定结果会显示在这里。")
                    )
                }
            case .ready(let history):
                let rows = LocalDiagnosticsPresentation.rows(for: history)
                Section("最近记录 · \(rows.count)") {
                    ForEach(rows) { row in
                        diagnosticRow(row)
                    }
                }
            case .failed(let failure):
                failureSection(failure)
            }
        } else {
            Section("最近记录") {
                ContentUnavailableView(
                    "本地诊断暂不可用",
                    systemImage: "exclamationmark.shield",
                    description: Text(
                        initializationFailureMessage
                            ?? "无法打开本机诊断存储；财务账本仍可正常使用。"
                    )
                )
                Button("重试") {
                    Task { await retryInitialization() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func diagnosticRow(_ row: LocalDiagnosticRow) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: row.symbolName)
                .foregroundStyle(color(for: row.tone))
                .font(.body)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(row.title)
                        .font(.body.weight(.medium))
                    Spacer()
                    Text(row.resultTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(color(for: row.tone))
                }
                Text(row.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(row.timestamp) · Prism \(row.appVersion)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, 3)
    }

    private func failureSection(
        _ failure: LocalDiagnosticsAvailabilityFailure
    ) -> some View {
        Section("最近记录") {
            ContentUnavailableView(
                failureTitle(failure),
                systemImage: "exclamationmark.shield",
                description: Text(failureDescription(failure))
            )
            Button("重试") {
                Task { await controller?.load() }
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    private func clearHistory() async {
        feedback = nil
        let succeeded: Bool
        if let controller {
            succeeded = await controller.clear()
        } else {
            succeeded = await discardUnavailableHistory()
        }
        if succeeded {
            feedback = "已清除诊断历史并轮换独立密钥。"
        } else {
            feedback = "清除未完成，请解锁 Mac、检查本地存储后重试。"
        }
    }

    private func color(for tone: LocalDiagnosticTone) -> Color {
        switch tone {
        case .success: .green
        case .warning: .orange
        case .danger: .red
        }
    }

    private func failureTitle(_ failure: LocalDiagnosticsAvailabilityFailure) -> String {
        switch failure {
        case .keychainLocked: "请先解锁 Mac"
        case .unrecoverable: "诊断历史无法验证"
        case .incompatible: "需要更新 Prism"
        case .unavailable: "本地诊断暂不可用"
        }
    }

    private func failureDescription(
        _ failure: LocalDiagnosticsAvailabilityFailure
    ) -> String {
        switch failure {
        case .keychainLocked:
            "解锁当前 Mac 后重试；Prism 不会创建新密钥覆盖现有历史。"
        case .unrecoverable:
            "不会显示或覆盖部分记录。你可以清除诊断历史后重新开始。"
        case .incompatible:
            "此诊断文件由更新版本创建，请先更新应用。"
        case .unavailable:
            "请检查磁盘空间与权限后重试；财务操作不受影响。"
        }
    }
}
