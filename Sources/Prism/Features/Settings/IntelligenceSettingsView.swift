import SwiftUI

struct IntelligenceSettingsView: View {
    let context: SharedAppContext
    let preferences: IntelligencePreferences

    @State private var ollamaEnabled: Bool
    @State private var ollamaEndpoint: String
    @State private var ollamaModel: String
    @State private var customName = ""
    @State private var customFeedURL = ""
    @State private var customHomepageURL = ""
    @State private var customTermsURL = ""
    @State private var customRightsConfirmed = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var showClearConfirmation = false

    init(context: SharedAppContext, preferences: IntelligencePreferences) {
        self.context = context
        self.preferences = preferences
        _ollamaEnabled = State(initialValue: preferences.ollamaEnabled)
        _ollamaEndpoint = State(initialValue: preferences.ollamaEndpoint)
        _ollamaModel = State(initialValue: preferences.ollamaModel)
    }

    var body: some View {
        Form {
            officialSources
            customSources
            ollama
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
            "清除资讯缓存与全部简报？",
            isPresented: $showClearConfirmation,
            titleVisibility: .visible
        ) {
            Button("仅清除资讯缓存", role: .destructive) {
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

    private var customSources: some View {
        Section("自定义 RSS / Atom") {
            if preferences.customSources.isEmpty {
                Text("没有自定义订阅。添加前会实际验证 HTTPS、响应大小与 RSS/Atom 格式。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(preferences.customSources, id: \.sourceID) { source in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.displayName)
                            Text(source.feedURL.absoluteString)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("移除", role: .destructive) {
                            Task {
                                preferences.removeCustomSource(source.sourceID)
                                await prepareRuntime()
                            }
                        }
                        .controlSize(.small)
                    }
                }
            }

            TextField("名称", text: $customName)
            TextField("Feed HTTPS 地址", text: $customFeedURL)
            TextField("来源主页 HTTPS 地址", text: $customHomepageURL)
            TextField("使用条款 HTTPS 地址", text: $customTermsURL)
            Toggle("我确认有权在本机获取和显示此订阅", isOn: $customRightsConfirmed)
            Button("测试并添加") {
                Task { await testAndAddCustomSource() }
            }
            .disabled(
                customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || customFeedURL.isEmpty || customHomepageURL.isEmpty
                    || customTermsURL.isEmpty || !customRightsConfirmed
            )
        }
    }

    private var ollama: some View {
        Section("本地 Ollama") {
            Toggle("启用本地模型解释", isOn: $ollamaEnabled)
            TextField("端点", text: $ollamaEndpoint)
                .disabled(!ollamaEnabled)
            TextField("模型", text: $ollamaModel)
                .disabled(!ollamaEnabled)
            Text(preferences.noCloudFallbackCopy)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("测试连接") { Task { await testOllama() } }
                    .disabled(!ollamaEnabled)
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
            Button("清除资讯缓存与简报…", role: .destructive) {
                showClearConfirmation = true
            }
        }
    }

    private func apply() async {
        await perform {
            try preferences.saveOllama(
                enabled: ollamaEnabled,
                endpoint: ollamaEndpoint,
                model: ollamaModel
            )
            await prepareRuntime()
            statusMessage = "资讯设置已应用。"
        }
    }

    private func testOllama() async {
        await perform {
            let configuration = try OllamaConfiguration(
                endpoint: URL(string: ollamaEndpoint) ?? URL(fileURLWithPath: "/"),
                model: ollamaModel
            )
            try await OllamaConnectionTester().test(configuration)
            statusMessage = "Ollama 已连接，模型列表可访问。"
        }
    }

    private func testAndAddCustomSource() async {
        await perform {
            let source = try preferences.makeCustomSource(
                displayName: customName,
                feedURL: customFeedURL,
                homepageURL: customHomepageURL,
                termsURL: customTermsURL
            )
            let provider = RSSAtomNewsProvider(
                userAgent: AppBootstrap.intelligenceUserAgent
            )
            try await preferences.testAndAddCustomSource(
                source,
                provider: provider,
                rightsConfirmed: customRightsConfirmed
            )
            customName = ""
            customFeedURL = ""
            customHomepageURL = ""
            customTermsURL = ""
            customRightsConfirmed = false
            await prepareRuntime()
            statusMessage = "自定义订阅已验证并添加。"
        }
    }

    private func clearCache() async {
        await perform {
            guard await context.clearIntelligenceCache() else {
                throw IntelligenceSettingsActionError.clearFailed
            }
            await prepareRuntime()
            statusMessage = "资讯缓存与简报已清除；财务账本未更改。"
        }
    }

    private func prepareRuntime() async {
        let policy = try? IntelligenceRetentionPolicy(
            metadataRetentionDays: preferences.metadataRetentionDays,
            briefRetentionDays: preferences.briefRetentionDays
        )
        await context.prepareIntelligence(
            sources: preferences.configuredSources,
            ollamaConfiguration: preferences.ollamaConfiguration,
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
        } catch OllamaConfigurationError.nonLoopbackEndpoint {
            errorMessage = "Ollama 仅允许 localhost、127.0.0.1 或 ::1 的 HTTP 地址。"
        } catch NewsSourceValidationError.invalidFeedURL {
            errorMessage = "Feed 必须是有效的公共 HTTPS 地址。"
        } catch NewsProviderError.unsupportedFormat {
            errorMessage = "该地址没有返回可解析的 RSS 或 Atom。"
        } catch {
            errorMessage = "操作失败；原设置和本地数据保持不变。"
        }
    }
}

private enum IntelligenceSettingsActionError: Error { case clearFailed }

struct OllamaConnectionTester: Sendable {
    private let httpClient: any HTTPClient

    init(httpClient: any HTTPClient = URLSessionHTTPClient()) {
        self.httpClient = httpClient
    }

    func test(_ configuration: OllamaConfiguration) async throws {
        var request = URLRequest(url: configuration.endpoint.appendingPathComponent("api/tags"))
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let response = try await httpClient.send(
            request,
            timeout: 5,
            maximumResponseBytes: 256 * 1_024
        )
        guard response.statusCode == 200,
              (try? JSONSerialization.jsonObject(with: response.body)) != nil else {
            throw OllamaBriefProviderError.malformedResponse
        }
    }
}
