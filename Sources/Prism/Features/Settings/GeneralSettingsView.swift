import SwiftUI

struct GeneralSettingsView: View {
    let context: SharedAppContext
    let preferences: AppPreferences
    let launchAtLoginController: LaunchAtLoginController

    @State private var selectedCurrency: Currency
    @State private var isSavingCurrency = false
    @State private var saveError: String?

    init(
        context: SharedAppContext,
        preferences: AppPreferences,
        launchAtLoginController: LaunchAtLoginController
    ) {
        self.context = context
        self.preferences = preferences
        self.launchAtLoginController = launchAtLoginController
        _selectedCurrency = State(
            initialValue: context.store?.snapshot?.reportingCurrency
                ?? preferences.preferredReportCurrency
        )
    }

    var body: some View {
        Form {
            Section("报告") {
                HStack(alignment: .center, spacing: 10) {
                    Picker("默认报告币种", selection: currencySelection) {
                        ForEach(Currency.allCases, id: \.self) { currency in
                            Text(currencyLabel(currency)).tag(currency)
                        }
                    }
                    .disabled(context.store?.snapshot == nil || isSavingCurrency)
                    .help("保存到账本成功后，才会更新默认报告币种偏好。")
                    .accessibilityLabel("默认报告币种")

                    if isSavingCurrency {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("正在保存报告币种")
                    }
                }

                Text("币种更改会以账本修订提交。Prism 不会自动补齐汇率；缺少换算汇率时，总览可能暂不可用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .accessibilityLabel("保存失败：\(saveError)")
                }
            }

            Section("状态") {
                LabeledContent("应用", value: applicationStatus)
                LabeledContent("账本", value: ledgerStatus)
                if let failure = context.failure {
                    Text(failure.message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("启动") {
                LabeledContent("登录时启动", value: launchPreferenceStatus)
                Text("启用后，macOS 会在你登录时打开 Prism，以便应用运行期间更新日报、资讯和提醒。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    if launchAtLoginController.status == .enabled
                        || launchAtLoginController.status == .requiresApproval {
                        Button("关闭登录时启动", role: .destructive) {
                            Task {
                                await launchAtLoginController.disable(
                                    preferences: preferences
                                )
                            }
                        }
                    } else {
                        Button("启用登录时启动…") {
                            Task {
                                await launchAtLoginController.enable(
                                    preferences: preferences
                                )
                            }
                        }
                    }
                    if launchAtLoginController.status == .requiresApproval {
                        Button("打开系统登录项设置") {
                            launchAtLoginController.openSystemSettings()
                        }
                    }
                    if launchAtLoginController.isWorking {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel("正在更新登录项")
                    }
                }
                .disabled(launchAtLoginController.isWorking)
                if let error = launchAtLoginController.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: activeReportingCurrency, initial: true) { _, currency in
            guard !isSavingCurrency, let currency else { return }
            selectedCurrency = currency
        }
        .task {
            await launchAtLoginController.refresh(preferences: preferences)
        }
    }

    private var currencySelection: Binding<Currency> {
        Binding(
            get: { selectedCurrency },
            set: { updateReportingCurrency($0) }
        )
    }

    private var activeReportingCurrency: Currency? {
        context.store?.snapshot?.reportingCurrency
    }

    private var applicationStatus: String {
        if context.isLoading { return "正在初始化" }
        if context.failure != nil { return "启动失败" }
        if context.store != nil { return "已就绪" }
        return "等待初始化"
    }

    private var ledgerStatus: String {
        guard let store = context.store else { return "不可用" }
        switch store.loadState {
        case .idle: return "等待载入"
        case .loading: return "正在载入"
        case .loaded: return "已载入 · 修订 \(store.snapshot?.revision ?? 0)"
        case .failed: return store.snapshot == nil ? "载入失败" : "已载入 · 最近操作失败"
        }
    }

    private var launchPreferenceStatus: String {
        switch launchAtLoginController.status {
        case .unknown: "正在检查"
        case .disabled: "关闭"
        case .enabled: "已启用"
        case .requiresApproval: "等待 macOS 批准"
        case .unavailable: "当前应用包不可用"
        }
    }

    private func updateReportingCurrency(_ currency: Currency) {
        let previousCurrency = activeReportingCurrency ?? selectedCurrency
        selectedCurrency = currency
        saveError = nil

        guard let store = context.store, store.snapshot != nil else {
            selectedCurrency = previousCurrency
            saveError = "账本尚未就绪，报告币种未更改。"
            return
        }

        isSavingCurrency = true
        Task { @MainActor in
            let succeeded = await store.updateReportingCurrency(currency)
            if succeeded, store.snapshot?.reportingCurrency == currency {
                preferences.preferredReportCurrency = currency
            } else {
                selectedCurrency = store.snapshot?.reportingCurrency ?? previousCurrency
                saveError = store.lastError?.userFacingDescription
                    ?? "报告币种未能保存，选择已恢复。"
            }
            isSavingCurrency = false
        }
    }

    private func currencyLabel(_ currency: Currency) -> String {
        switch currency {
        case .cny: "人民币（CNY）"
        case .hkd: "港币（HKD）"
        case .usd: "美元（USD）"
        }
    }
}
