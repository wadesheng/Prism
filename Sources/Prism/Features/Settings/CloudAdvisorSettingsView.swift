import SwiftUI

enum AdvisorKeyDraftPolicy {
    static func clearedOnDisappear(_ draft: String) -> String { "" }
    static func beginOperation(_ draft: String) -> (captured: String, remainingDraft: String) {
        (draft, "")
    }
}

struct CloudAdvisorSettingsView: View {
    let controller: AdvisorAnalysisController?
    let hasCompletedOnboarding: Bool
    let initializationFailureMessage: String?
    let isPreparing: Bool
    let retryInitialization: () async -> Void

    @State private var apiKeyDraft = ""
    @State private var isKeyOperationInFlight = false
    @State private var hasViewedLatestPreview = false
    @State private var showsAutomaticConfirmation = false

    var body: some View {
        Form {
            Section("云分析服务") {
                LabeledContent("Provider", value: "OpenAI Responses API")
                LabeledContent(
                    "固定模型",
                    value: OpenAIAdvisorConfiguration.requestModelID
                )
                LabeledContent("凭证状态") {
                    Label(keyStatusText, systemImage: keyStatusSymbol)
                        .foregroundStyle(keyStatusColor)
                }

                SecureField("OpenAI API Key", text: $apiKeyDraft)
                    .textContentType(.password)
                    .onSubmit { saveKey() }
                    .disabled(isKeyOperationInFlight)

                HStack(spacing: 10) {
                    Button("保存 API Key") { saveKey() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canSave)

                    Button("删除 API Key", role: .destructive) {
                        guard !isKeyOperationInFlight else { return }
                        let operation = AdvisorKeyDraftPolicy.beginOperation(apiKeyDraft)
                        apiKeyDraft = operation.remainingDraft
                        isKeyOperationInFlight = true
                        Task {
                            defer { isKeyOperationInFlight = false }
                            await controller?.deleteKey()
                        }
                    }
                    .disabled(
                        isKeyOperationInFlight
                            || controller == nil
                            || controller?.keyStatus == .loading
                    )

                    Spacer()

                    Button("测试连接") {
                        Task { await controller?.testConnection() }
                    }
                    .disabled(isKeyOperationInFlight || !canTestConnection)
                }

                if let connectionMessage {
                    Label(connectionMessage.text, systemImage: connectionMessage.symbol)
                        .font(.callout)
                        .foregroundStyle(connectionMessage.color)
                }

                Text("API Key 仅保存到当前 Mac 的 macOS 钥匙串。输入框只保留本次编辑草稿；保存、离开页面或重新打开设置时不会回显密钥。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("隐私边界") {
                Label(AdvisorAnalysisPresentation.privacyDisclosure, systemImage: "hand.raised.fill")
                    .fixedSize(horizontal: false, vertical: true)
                Text("只发送脱敏结构化财务指标与匿名 Account 聚合证据；Account/Institution 名称、逐 Account 余额、Transfer 明细和内部 UUID 均留在本地。请求明确设置 store:false，但不保证 OpenAI 的所有数据保留均关闭。")
                    .font(.callout)
                Text(AdvisorAnalysisPresentation.billingDisclosure)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Label(
                    "完整报告历史仅在当前 Mac 加密保存，不同步到其他设备。",
                    systemImage: "lock.doc"
                )
                .font(.callout)
                Link(
                    "查看 OpenAI 数据控制",
                    destination: URL(
                        string: "https://developers.openai.com/api/docs/guides/your-data"
                    )!
                )
                Text("Prism 使用结构化模板约束响应，并在本地进行安全校验与确定性渲染。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Section("每日自动分析") {
                LabeledContent("状态") {
                    Label(
                        dailyPreferences?.isEnabled == true ? "已开启" : "已关闭",
                        systemImage: dailyPreferences?.isEnabled == true
                            ? "checkmark.circle.fill" : "pause.circle"
                    )
                    .foregroundStyle(dailyPreferences?.isEnabled == true ? .green : .secondary)
                }

                HStack {
                    Picker("北京时间", selection: scheduleHourBinding) {
                        ForEach(0..<24, id: \.self) { hour in
                            Text(String(format: "%02d 时", hour)).tag(hour)
                        }
                    }
                    Picker("分钟", selection: scheduleMinuteBinding) {
                        ForEach([0, 15, 30, 45], id: \.self) { minute in
                            Text(String(format: "%02d 分", minute)).tag(minute)
                        }
                    }
                    Spacer()
                }
                .disabled(controller == nil)

                Button(hasViewedLatestPreview ? "已查看最新发送预览" : "查看最新发送预览") {
                    Task {
                        hasViewedLatestPreview = await controller?.refreshPreview() == true
                    }
                }
                .disabled(controller?.keyStatus != .configured)

                if hasViewedLatestPreview {
                    let scope = AdvisorInputDisclosurePresentation()
                    VStack(alignment: .leading, spacing: 5) {
                        Text(scope.valueDisclosure)
                        Text(scope.releaseBoundaryDisclosure)
                        Text("最新预览：将发送 \(controller?.analysisPreview.newsItemCount ?? 0) 条合格资讯事实；其余字段仅限下列固定组。")
                            .fontWeight(.semibold)
                        Text(scope.groups.map(\.title).joined(separator: " · "))
                        Text(scope.privacyText)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                HStack {
                    if dailyPreferences?.isEnabled == true {
                        Button("关闭每日自动分析", role: .destructive) {
                            controller?.disableDailyAnalysis()
                        }
                    } else {
                        Button("开启每日自动分析") {
                            showsAutomaticConfirmation = true
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canEnableDailyAnalysis)
                    }
                    Spacer()
                }

                if !canEnableDailyAnalysis, dailyPreferences?.isEnabled != true {
                    Text(dailyEnablementRequirements)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("仅在 Prism 运行且处于活动状态时按北京时间执行；错过时只补当天一次。自动请求失败不重试，也不发送 macOS 通知。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if controller == nil {
                Section {
                    HStack {
                        if isPreparing {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在准备云端分析服务…")
                                .foregroundStyle(.secondary)
                        } else {
                            Label(
                                initializationFailureMessage ?? "云端分析服务尚未就绪。",
                                systemImage: "exclamationmark.triangle"
                            )
                            .foregroundStyle(.orange)
                            Spacer()
                            Button("重试") { Task { await retryInitialization() } }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            if let controller {
                await controller.refreshKeyStatus()
            } else if !isPreparing {
                await retryInitialization()
            }
        }
        .onDisappear {
            apiKeyDraft = AdvisorKeyDraftPolicy.clearedOnDisappear(apiKeyDraft)
        }
        .confirmationDialog(
            "确认开启每日自动分析？",
            isPresented: $showsAutomaticConfirmation,
            titleVisibility: .visible
        ) {
            Button("确认自动发送并承担 API 费用") {
                do {
                    try controller?.enableDailyAnalysis(
                        hasCompletedOnboarding: hasCompletedOnboarding,
                        hasViewedLatestPreview: hasViewedLatestPreview,
                        confirmsAutomaticSendingAndBilling: true
                    )
                    controller?.startDailyScheduling()
                } catch {
                    controller?.disableDailyAnalysis()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("Prism 将每天自动向 OpenAI 发送刚刚预览的脱敏结构化财务数据和合格资讯事实。API 用量与费用由你的 OpenAI 账户承担。")
        }
    }

    private var canSave: Bool {
        controller != nil
            && !isKeyOperationInFlight
            && controller?.keyStatus != .loading
            && !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canTestConnection: Bool {
        controller?.keyStatus == .configured
            && controller?.connectionStatus != .testing
            && controller?.generationStatus != .generating
    }

    private var dailyPreferences: AdvisorDailyAnalysisPreferences? {
        controller?.dailyAnalysisPreferences
    }

    private var canEnableDailyAnalysis: Bool {
        hasCompletedOnboarding
            && controller?.keyStatus == .configured
            && controller?.connectionStatus == .succeeded
            && hasViewedLatestPreview
    }

    private var dailyEnablementRequirements: String {
        var requirements: [String] = []
        if !hasCompletedOnboarding { requirements.append("完成首次引导") }
        if controller?.keyStatus != .configured { requirements.append("配置 API Key") }
        if controller?.connectionStatus != .succeeded { requirements.append("成功测试连接") }
        if !hasViewedLatestPreview { requirements.append("查看最新发送预览") }
        return "开启前需要：\(requirements.joined(separator: "、"))。"
    }

    private var scheduleHourBinding: Binding<Int> {
        Binding(
            get: { dailyPreferences?.schedule.hour ?? 8 },
            set: { hour in
                try? controller?.setDailySchedule(
                    hour: hour,
                    minute: dailyPreferences?.schedule.minute ?? 0
                )
            }
        )
    }

    private var scheduleMinuteBinding: Binding<Int> {
        Binding(
            get: { dailyPreferences?.schedule.minute ?? 0 },
            set: { minute in
                try? controller?.setDailySchedule(
                    hour: dailyPreferences?.schedule.hour ?? 8,
                    minute: minute
                )
            }
        )
    }

    private var keyStatusText: String {
        guard let controller else { return isPreparing ? "正在准备" : "不可用" }
        return switch controller.keyStatus {
        case .loading: "正在检查"
        case .configured: "已安全保存"
        case .missing: "未配置"
        case .locked: "钥匙串已锁定"
        case .failed: "读取失败"
        }
    }

    private var keyStatusSymbol: String {
        switch controller?.keyStatus {
        case .configured: "checkmark.shield.fill"
        case .missing: "key.slash"
        case .locked: "lock.fill"
        case .failed: "exclamationmark.triangle.fill"
        default: "clock"
        }
    }

    private var keyStatusColor: Color {
        switch controller?.keyStatus {
        case .configured: .green
        case .locked, .failed: .orange
        default: .secondary
        }
    }

    private var connectionMessage: (text: String, symbol: String, color: Color)? {
        guard let status = controller?.connectionStatus else { return nil }
        return switch status {
        case .idle: nil
        case .testing: ("正在验证 OpenAI 连接…", "arrow.triangle.2.circlepath", .secondary)
        case .succeeded: ("连接成功，凭证与模型访问可用。", "checkmark.circle.fill", .green)
        case .failed(let error): (
            AdvisorAnalysisPresentation.message(for: error),
            "exclamationmark.triangle.fill",
            .orange
        )
        }
    }

    private func saveKey() {
        guard canSave else { return }
        let operation = AdvisorKeyDraftPolicy.beginOperation(apiKeyDraft)
        apiKeyDraft = operation.remainingDraft
        isKeyOperationInFlight = true
        Task {
            defer { isKeyOperationInFlight = false }
            await controller?.saveKey(operation.captured)
        }
    }
}
