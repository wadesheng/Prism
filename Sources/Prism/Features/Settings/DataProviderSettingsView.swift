import SwiftUI

struct DataProviderSettingsView: View {
    let context: SharedAppContext
    let preferences: MarketDataProviderPreferences

    @State private var apiKey = ""
    @State private var licenseID = ""
    @State private var approvedVenues: Set<TradingVenue> = []
    @State private var commercialDisplayConfirmed = false
    @State private var hasExpiration = false
    @State private var expiresAt = Date().addingTimeInterval(365 * 24 * 3_600)
    @State private var keyStatus = "未检查"
    @State private var feedback: String?
    @State private var isUpdatingKey = false
    @State private var isSavingConfiguration = false
    private let keyStore = LocalDatabaseProviderAPIKeyStore()

    var body: some View {
        Form {
            Section("Twelve Data 报价") {
                LabeledContent("API Key", value: keyStatus)
                SecureField("输入后保存到本地数据库", text: $apiKey)
                HStack {
                    Button("保存 API Key") { Task { await saveKey() } }
                        .disabled(
                            isUpdatingKey
                                || apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                    Button("移除", role: .destructive) { Task { await deleteKey() } }
                        .disabled(isUpdatingKey)
                    Spacer()
                }
                Text("API Key 加密写入 owner-only 本地数据库，不写入偏好设置、账本、备份或日志。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("商业展示授权") {
                TextField("许可证或合同编号", text: $licenseID)
                VStack(alignment: .leading, spacing: 8) {
                    Text("获准市场")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260))]) {
                        ForEach(TradingVenue.allCases, id: \.self) { venue in
                            Toggle(
                                venue.displayName,
                                isOn: venueBinding(venue)
                            )
                        }
                    }
                }
                Toggle("授权有到期时间", isOn: $hasExpiration)
                if hasExpiration {
                    DatePicker(
                        "到期时间",
                        selection: $expiresAt,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                }
                Toggle(
                    "我确认当前合同允许 Prism 商业展示这些市场的数据",
                    isOn: $commercialDisplayConfirmed
                )
                Text("个人套餐默认不具备商业展示授权。未确认或授权过期时，Prism 会 fail closed，不使用历史缓存绕过授权。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link(
                    "查看 Twelve Data 使用说明",
                    destination: URL(
                        string: "https://support.twelvedata.com/en/articles/5332349-commercial-and-personal-usage"
                    )!
                )
            }

            Section("参考汇率") {
                LabeledContent("European Central Bank", value: "启用 · 参考/信息用途")
                Text("ECB 汇率不是交易执行价格；Prism 会保留来源观察值和信息用途标记。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button("保存授权并重新初始化") {
                        Task { await saveConfiguration() }
                    }
                    .disabled(isSavingConfiguration || context.isPreparingMarketData)
                    .keyboardShortcut(.defaultAction)
                    Spacer()
                    if preferences.entitlement == nil {
                        Label("开发/未授权", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Label("授权元数据有效", systemImage: "checkmark.seal")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                if let feedback {
                    Text(feedback)
                        .font(.caption)
                        .foregroundStyle(feedback.hasPrefix("已") ? .green : .red)
                }
            }
        }
        .formStyle(.grouped)
        .task { await load() }
    }

    private func venueBinding(_ venue: TradingVenue) -> Binding<Bool> {
        Binding(
            get: { approvedVenues.contains(venue) },
            set: { enabled in
                if enabled {
                    approvedVenues.insert(venue)
                } else {
                    approvedVenues.remove(venue)
                }
            }
        )
    }

    private func load() async {
        if let configuration = preferences.twelveDataConfiguration {
            licenseID = configuration.licenseID
            approvedVenues = configuration.approvedVenues
            commercialDisplayConfirmed = configuration.commercialDisplayConfirmed
            hasExpiration = configuration.expiresAt != nil
            expiresAt = configuration.expiresAt ?? expiresAt
        }
        do {
            _ = try await ProviderAPIKeyBackgroundAccess.apiKey(
                in: keyStore,
                for: TwelveDataQuoteProvider.providerID
            )
            keyStatus = "已保存在本地数据库"
        } catch ProviderAPIKeyStoreError.missing {
            keyStatus = "未配置"
        } catch {
            keyStatus = "本地数据库当前不可用"
        }
    }

    private func saveKey() async {
        guard !isUpdatingKey else { return }
        isUpdatingKey = true
        defer { isUpdatingKey = false }
        do {
            try await ProviderAPIKeyBackgroundAccess.saveAPIKey(
                apiKey,
                in: keyStore,
                for: TwelveDataQuoteProvider.providerID
            )
            apiKey = ""
            keyStatus = "已保存在本地数据库"
            feedback = "已安全保存 API Key。"
        } catch {
            feedback = "无法保存 API Key，请检查本地数据库权限。"
        }
    }

    private func deleteKey() async {
        guard !isUpdatingKey else { return }
        isUpdatingKey = true
        defer { isUpdatingKey = false }
        do {
            try await ProviderAPIKeyBackgroundAccess.deleteAPIKey(
                in: keyStore,
                for: TwelveDataQuoteProvider.providerID
            )
            apiKey = ""
            keyStatus = "未配置"
            feedback = "已从本地数据库移除 API Key。"
        } catch {
            feedback = "无法移除 API Key，请检查本地数据库权限。"
        }
    }

    private func saveConfiguration() async {
        guard !isSavingConfiguration else { return }
        isSavingConfiguration = true
        defer { isSavingConfiguration = false }
        do {
            let configuration = try TwelveDataProviderConfiguration(
                licenseID: licenseID,
                approvedVenues: approvedVenues,
                expiresAt: hasExpiration ? expiresAt : nil,
                commercialDisplayConfirmed: commercialDisplayConfirmed
            )
            preferences.save(configuration)
            await context.prepareMarketData(providerPreferences: preferences)
            await context.marketDataController?.refresh()
            feedback = context.marketDataFailureMessage == nil
                ? "已保存授权元数据并刷新相关行情。"
                : context.marketDataFailureMessage
        } catch {
            feedback = "授权信息无效：请填写合同编号并至少选择一个获准市场。"
        }
    }
}
