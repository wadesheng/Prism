import SwiftUI

struct IntelligenceSettingsView: View {
    let context: SharedAppContext
    let preferences: IntelligencePreferences

    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var showClearConfirmation = false

    var body: some View {
        Form {
            officialSources
            applySettings
            retention
            cache

            if let statusMessage {
                Label(statusMessage, systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .disabled(isWorking)
        .confirmationDialog(
            "清除资讯缓存、已读状态与全部简报？",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("清除资讯缓存与已读状态", role: .destructive) {
                Task { await clearCache() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("财务账本、行情缓存和 Provider API Key 不会被删除。此操作无法撤销。")
        }
    }

    private var officialSources: some View {
        Section("官方来源") {
            ForEach(OfficialNewsSources.all, id: \.sourceID) { source in
                HStack(alignment: .top, spacing: 12) {
                    Toggle(
                        isOn: Binding(
                            get: {
                                preferences.enabledOfficialSourceIDs.contains(source.sourceID)
                            },
                            set: { preferences.setOfficialSource(source.sourceID, enabled: $0) }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(source.displayName)
                            Text(source.attributionText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(source.permittedUse != .commercialDisplay)
                    Spacer()
                    Link("条款", destination: source.termsURL)
                        .font(.caption)
                }
                if source.permittedUse != .commercialDisplay {
                    Label("商业许可不足，保持关闭", systemImage: "lock")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private var applySettings: some View {
        Section {
            HStack {
                Text("来源与保留期变更会在应用后重新加载资讯运行时。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("应用全部资讯设置") { Task { await apply() } }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var retention: some View {
        Section("本地保留期") {
            Stepper(
                "资讯元数据：\(preferences.metadataRetentionDays) 天",
                value: Binding(
                    get: { preferences.metadataRetentionDays },
                    set: { preferences.metadataRetentionDays = $0 }
                ),
                in: 30...730,
                step: 30
            )
            Stepper(
                "简报 revision：\(preferences.briefRetentionDays) 天",
                value: Binding(
                    get: { preferences.briefRetentionDays },
                    set: { preferences.briefRetentionDays = $0 }
                ),
                in: 30...1_095,
                step: 30
            )
            Text("被保留简报引用的资讯证据不会先于简报删除。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var cache: some View {
        Section("资讯缓存") {
            LabeledContent("存储", value: AppBootstrap.storageDirectoryDisplayName + "/intelligence-cache.enc")
            LabeledContent("加密", value: "独立密钥 · ChaChaPoly")
            Button("清除资讯缓存、已读状态与简报…", role: .destructive) {
                showClearConfirmation = true
            }
        }
    }

    private func apply() async {
        await perform {
            await prepareRuntime()
            statusMessage = "资讯设置已应用。"
        }
    }

    private func clearCache() async {
        await perform {
            guard await context.clearIntelligenceCache() else {
                throw IntelligenceSettingsActionError.clearFailed
            }
            await prepareRuntime()
            statusMessage = "资讯缓存、已读状态与简报已清除；财务账本和顾问报告未更改。"
        }
    }

    private func prepareRuntime() async {
        let policy = try? IntelligenceRetentionPolicy(
            metadataRetentionDays: preferences.metadataRetentionDays,
            briefRetentionDays: preferences.briefRetentionDays
        )
        await context.prepareIntelligence(
            sources: preferences.configuredSources,
            retentionPolicy: policy ?? .standard
        )
        context.intelligenceController?.startScheduling()
    }

    private func perform(_ operation: () async throws -> Void) async {
        isWorking = true
        statusMessage = nil
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await operation()
        } catch {
            errorMessage = "操作失败；原设置和本地数据保持不变。"
        }
    }
}

private enum IntelligenceSettingsActionError: Error { case clearFailed }
