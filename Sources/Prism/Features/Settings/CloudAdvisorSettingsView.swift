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
    @State private var openAIBaseURLDraft = ""
    @State private var openAIBaseURLErrorText: String?
    @State private var isKeyOperationInFlight = false
    @State private var hasViewedLatestPreview = false
    @State private var showsAutomaticConfirmation = false
    @State private var showsProviderChangeConfirmation = false
    @State private var showsProviderUseConfirmation = false
    @State private var pendingProviderSelection: CloudAdvisorProviderID?
    @State private var hasPendingProviderSelection = false

    var body: some View {
        Form {
            Section("云分析服务") {
                VStack(
                    alignment: .leading,
                    spacing: 6
                ) {
                    Text("云端服务")
                        .font(.callout)
                        .fontWeight(.medium)
                    Picker(
                        "云端服务",
                        selection:
                            providerSelectionBinding
                    ) {
                        Text("未选择")
                            .tag(
                                Optional<
                                    CloudAdvisorProviderID
                                >.none
                            )
                        ForEach(
                            CloudAdvisorProviderID
                                .allCases
                        ) { provider in
                            Text(
                                provider.displayName
                            )
                            .tag(
                                Optional(provider)
                            )
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(
                        !canChangeProvider
                    )
                }
                VStack(
                    alignment: .leading,
                    spacing: 4
                ) {
                    Text("固定模型")
                        .font(.callout)
                        .fontWeight(.medium)
                    Text(
                        selectedProvider?.modelID
                            ?? "—"
                    )
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                }
                if selectedProvider == .openAIResponses {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Base URL")
                            .font(.callout)
                            .fontWeight(.medium)
                        Text(
                            "留空使用 "
                                + OpenAIAdvisorConfiguration
                                .defaultBaseURL
                                .absoluteString
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(
                            horizontal: false,
                            vertical: true
                        )
                        TextField(
                            "OpenAI API 根地址",
                            text: $openAIBaseURLDraft
                        )
                        .labelsHidden()
                        .accessibilityLabel(
                            "OpenAI Base URL"
                        )
                        .textContentType(.URL)
                        .onSubmit { saveOpenAIBaseURL() }
                        .disabled(!canChangeOpenAIBaseURL)

                        HStack(spacing: 10) {
                            Button("保存 Base URL") {
                                saveOpenAIBaseURL()
                            }
                            .disabled(!canChangeOpenAIBaseURL)

                            Button("恢复 OpenAI 默认地址") {
                                openAIBaseURLDraft = ""
                                saveOpenAIBaseURL()
                            }
                            .disabled(
                                !canChangeOpenAIBaseURL
                                    || (controller?.openAIBaseURLString.isEmpty == true
                                        && openAIBaseURLDraft
                                            .trimmingCharacters(
                                                in: .whitespacesAndNewlines
                                            )
                                            .isEmpty)
                            )
                            Spacer()
                        }

                        if let openAIBaseURLErrorText {
                            Label(
                                openAIBaseURLErrorText,
                                systemImage: "exclamationmark.triangle.fill"
                            )
                            .font(.callout)
                            .foregroundStyle(.orange)
                        }
                        Text(
                            "接受 HTTPS 或 HTTP API 根地址，不要填写 /responses、/models 或具体模型路径。"
                                + "使用自定义地址时，API Key 与脱敏财务数据会发送到该主机；"
                                + "Prism 不验证其是否由 OpenAI 运营。"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(
                            horizontal: false,
                            vertical: true
                        )
                        if isUsingInsecureOpenAIBaseURL {
                            Label(
                                "HTTP 不加密传输，API Key 与分析数据可能被网络中的第三方读取或篡改。",
                                systemImage: "exclamationmark.shield.fill"
                            )
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(
                                horizontal: false,
                                vertical: true
                            )
                        }
                    }
                }
                VStack(
                    alignment: .leading,
                    spacing: 4
                ) {
                    Text("凭证状态")
                        .font(.callout)
                        .fontWeight(.medium)
                    Label(keyStatusText, systemImage: keyStatusSymbol)
                        .foregroundStyle(keyStatusColor)
                }

                SecureField(
                    selectedProvider?.apiKeyFieldLabel
                        ?? "请先选择云端服务",
                    text: $apiKeyDraft
                )
                    .textContentType(.password)
                    .onSubmit { saveKey() }
                    .disabled(isKeyOperationInFlight || selectedProvider == nil)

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
                            || selectedProvider == nil
                            || controller?.keyStatus == .loading
                    )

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

                Text("API Key 加密保存到当前数据空间的 owner-only 本地数据库。输入框只保留本次编辑草稿；保存、离开页面或重新打开设置时不会回显密钥。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(
                        horizontal: false,
                        vertical: true
                    )
            }

            Section("隐私边界") {
                if let selectedProvider {
                    Label(
                        AdvisorAnalysisPresentation.privacyDisclosure(
                            for: selectedProvider,
                            openAIBaseURLString:
                                controller?.openAIBaseURLString
                                ?? ""
                        ),
                        systemImage: "hand.raised.fill"
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    Text(
                        AdvisorAnalysisPresentation.billingDisclosure(
                            for: selectedProvider,
                            openAIBaseURLString:
                                controller?.openAIBaseURLString
                                ?? ""
                        )
                    )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(
                            horizontal: false,
                            vertical: true
                        )
                    if selectedProvider == .openAIResponses,
                       let customBaseURL = controller?.openAIBaseURLString,
                       !customBaseURL.isEmpty {
                        Label(
                            "当前自定义数据接收地址：\(customBaseURL)",
                            systemImage: "network.badge.shield.half.filled"
                        )
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(
                            horizontal: false,
                            vertical: true
                        )
                    }
                    LabeledContent("云端服务使用确认") {
                        Label(
                            controller?.hasCurrentProviderUseConfirmation == true
                                ? "已确认" : "尚未确认",
                            systemImage: controller?.hasCurrentProviderUseConfirmation == true
                                ? "checkmark.circle.fill" : "exclamationmark.circle"
                        )
                        .foregroundStyle(
                            controller?.hasCurrentProviderUseConfirmation == true
                                ? .green : .orange
                        )
                    }
                    if controller?.hasCurrentProviderUseConfirmation != true {
                        Button("确认使用 \(selectedProvider.shortName)") {
                            showsProviderUseConfirmation = true
                        }
                    }
                } else {
                    Label("选择云端服务后可查看并确认对应的数据处理说明。", systemImage: "hand.raised")
                        .foregroundStyle(.secondary)
                }
                Label(
                    "完整报告历史仅在当前 Mac 加密保存，不同步到其他设备。",
                    systemImage: "lock.doc"
                )
                .font(.callout)
                if let selectedProvider {
                    Link("查看 \(selectedProvider.shortName) 隐私说明", destination: selectedProvider.privacyURL)
                    if let termsURL = selectedProvider.termsURL {
                        Link("查看 DeepSeek 开放平台条款", destination: termsURL)
                    }
                }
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
                openAIBaseURLDraft = controller.openAIBaseURLString
                await controller.refreshKeyStatus()
            } else if !isPreparing {
                await retryInitialization()
            }
        }
        .onDisappear {
            apiKeyDraft = AdvisorKeyDraftPolicy.clearedOnDisappear(apiKeyDraft)
            openAIBaseURLDraft = controller?.openAIBaseURLString ?? ""
            openAIBaseURLErrorText = nil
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
            Text(
                "Prism 将每天自动向 \(selectedProvider?.shortName ?? "当前云端服务") "
                    + "发送刚刚预览的脱敏结构化财务数据和合格资讯事实。"
                    + "API 用量与费用由你的 "
                    + "\(selectedProvider?.shortName ?? "云端服务") 账户承担。"
            )
        }
        .confirmationDialog(
            "切换云端服务？",
            isPresented: $showsProviderChangeConfirmation,
            titleVisibility: .visible
        ) {
            Button("切换并关闭每日自动分析", role: .destructive) {
                guard hasPendingProviderSelection else { return }
                applyProviderSelection(pendingProviderSelection)
                hasPendingProviderSelection = false
                pendingProviderSelection = nil
            }
            Button("取消", role: .cancel) {
                hasPendingProviderSelection = false
                pendingProviderSelection = nil
            }
        } message: {
            Text("切换会关闭每日自动分析，但不会删除任何 API Key、云端服务使用确认或历史报告。")
        }
        .confirmationDialog(
            "确认使用 \(selectedProvider?.shortName ?? "当前云端服务")？",
            isPresented: $showsProviderUseConfirmation,
            titleVisibility: .visible
        ) {
            Button("确认数据处理说明并承担 API 费用") {
                _ = controller?.confirmCurrentProviderUse()
            }
            Button("取消", role: .cancel) {}
        } message: {
            if let selectedProvider {
                Text(
                    AdvisorAnalysisPresentation
                        .providerUseConfirmationDisclosure(
                            for: selectedProvider,
                            openAIBaseURLString:
                                controller?.openAIBaseURLString
                                ?? ""
                        )
                )
            }
        }
    }

    private var canSave: Bool {
        controller != nil
            && selectedProvider != nil
            && !isKeyOperationInFlight
            && controller?.keyStatus != .loading
            && !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canChangeOpenAIBaseURL: Bool {
        controller?.canChangeOpenAIBaseURL == true && !isKeyOperationInFlight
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
            && controller?.hasCurrentProviderUseConfirmation == true
            && hasViewedLatestPreview
    }

    private var dailyEnablementRequirements: String {
        var requirements: [String] = []
        if !hasCompletedOnboarding { requirements.append("完成首次引导") }
        if controller?.keyStatus != .configured { requirements.append("配置 API Key") }
        if controller?.connectionStatus != .succeeded { requirements.append("成功测试连接") }
        if controller?.hasCurrentProviderUseConfirmation != true { requirements.append("确认云端服务使用说明") }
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
        case .unavailable: "本地数据库不可用"
        case .failed: "读取失败"
        }
    }

    private var keyStatusSymbol: String {
        switch controller?.keyStatus {
        case .configured: "checkmark.shield.fill"
        case .missing: "key.slash"
        case .unavailable: "externaldrive.badge.exclamationmark"
        case .failed: "exclamationmark.triangle.fill"
        default: "clock"
        }
    }

    private var keyStatusColor: Color {
        switch controller?.keyStatus {
        case .configured: .green
        case .unavailable, .failed: .orange
        default: .secondary
        }
    }

    private var connectionMessage: (text: String, symbol: String, color: Color)? {
        guard let status = controller?.connectionStatus else { return nil }
        return switch status {
        case .idle: nil
        case .testing:
            (
                "正在验证 \(selectedProvider?.shortName ?? "云端服务") 连接…",
                "arrow.triangle.2.circlepath",
                .secondary
            )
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

    private func saveOpenAIBaseURL() {
        guard canChangeOpenAIBaseURL else { return }
        do {
            guard try controller?.setOpenAIBaseURL(openAIBaseURLDraft) == true else {
                return
            }
            openAIBaseURLDraft = controller?.openAIBaseURLString ?? ""
            openAIBaseURLErrorText = nil
            hasViewedLatestPreview = false
        } catch {
            openAIBaseURLErrorText =
                "Base URL 无效。请输入 HTTP 或 HTTPS API 根地址，"
                + "不要填写 /responses、/models、具体模型路径、账号、查询参数或片段。"
        }
    }

    private var isUsingInsecureOpenAIBaseURL: Bool {
        openAIBaseURLDraft
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("http://")
    }

    private var selectedProvider: CloudAdvisorProviderID? { controller?.selectedProvider }

    private var canChangeProvider: Bool {
        controller?.isProviderSelectionAvailable == true && !isKeyOperationInFlight
    }

    private var providerSelectionBinding: Binding<CloudAdvisorProviderID?> {
        Binding(
            get: { selectedProvider },
            set: { requested in
                guard requested != selectedProvider else { return }
                if dailyPreferences?.isEnabled == true {
                    pendingProviderSelection = requested
                    hasPendingProviderSelection = true
                    showsProviderChangeConfirmation = true
                } else {
                    applyProviderSelection(requested)
                }
            }
        )
    }

    private func applyProviderSelection(_ provider: CloudAdvisorProviderID?) {
        apiKeyDraft = AdvisorKeyDraftPolicy.clearedOnDisappear(apiKeyDraft)
        openAIBaseURLDraft = controller?.openAIBaseURLString ?? ""
        openAIBaseURLErrorText = nil
        hasViewedLatestPreview = false
        guard controller?.selectProvider(provider) == true else { return }
        Task { await controller?.refreshKeyStatus() }
    }
}
