import SwiftUI

enum ManualExchangeRateDraftError:
    Error,
    Equatable
{
    case identicalCurrencies
    case invalidRate
    case invalidDate
    case afterCutoff
    case invalidSource
}

struct ManualExchangeRateDraft:
    Equatable
{
    var base: Currency
    var quote: Currency
    var rateText: String
    var asOf: Date
    var source: String

    init(
        base: Currency = .usd,
        quote: Currency = .cny,
        rateText: String = "",
        asOf: Date = Date(),
        source: String =
            "用户提供的历史参考汇率"
    ) {
        self.base = base
        self.quote = quote
        self.rateText = rateText
        self.asOf = asOf
        self.source = source
    }

    func build(
        timeZone: TimeZone,
        cutoff: FinancialDate? = nil
    ) throws -> ExchangeRate {
        guard base != quote else {
            throw ManualExchangeRateDraftError
                .identicalCurrencies
        }
        let trimmedRate =
            rateText.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        guard !trimmedRate.isEmpty,
              let rate = Decimal(
                  string: trimmedRate,
                  locale: Locale(
                      identifier: "en_US_POSIX"
                  )
              ),
              !rate.isNaN,
              rate > .zero else {
            throw ManualExchangeRateDraftError
                .invalidRate
        }
        guard let financialDate =
                FinancialDate.businessDate(
                    from: asOf,
                    timeZone: timeZone
                ) else {
            throw ManualExchangeRateDraftError
                .invalidDate
        }
        if let cutoff,
           financialDate.isAfter(cutoff) {
            throw ManualExchangeRateDraftError
                .afterCutoff
        }
        let trimmedSource =
            source.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
        guard !trimmedSource.isEmpty else {
            throw ManualExchangeRateDraftError
                .invalidSource
        }
        return try ExchangeRate(
            base: base,
            quote: quote,
            rate: rate,
            asOf:
                financialDate.utcStartDate,
            source:
                "手工录入 · "
                + trimmedSource
        )
    }
}

struct DataProviderSettingsView: View {
    let context: SharedAppContext
    let preferences: MarketDataProviderPreferences
    let historicalExchangeRateRequest:
        HistoricalExchangeRateSettingsRequest?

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
    @State private var manualRateDraft =
        ManualExchangeRateDraft()
    @State private var manualRateFeedback:
        String?
    @State private var manualRateSaved =
        false
    @State private var isSavingManualRate =
        false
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

            manualExchangeRate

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
        .task {
            await load()
            configureManualRateDraft()
        }
        .onChange(
            of: historicalExchangeRateRequest
        ) { _, _ in
            configureManualRateDraft()
        }
    }

    private var manualExchangeRate:
        some View
    {
        Section("手工历史参考汇率") {
            if let request =
                    historicalExchangeRateRequest {
                Label(
                    "正在补充截至 \(request.cutoffLabel) 的 \(request.base.isoCode)/\(request.quote.isoCode) 汇率",
                    systemImage:
                        "calendar.badge.exclamationmark"
                )
                .font(.callout.weight(.medium))
                Text(
                    "本次用于历史财务复核。汇率日期必须为 \(request.cutoffLabel) 或更早；保存后返回“需要处理”，本项会自动重新校验。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                Text(
                    "用于补录账本中缺少的历史参考汇率。请输入可核对的日期与来源；这不是交易成交价。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Picker(
                "基准币种",
                selection:
                    $manualRateDraft.base
            ) {
                ForEach(
                    Currency.allCases,
                    id: \.self
                ) {
                    Text($0.isoCode)
                        .tag($0)
                }
            }
            .onChange(
                of: manualRateDraft.base
            ) { _, base in
                if manualRateDraft.quote
                    == base {
                    manualRateDraft.quote =
                        Currency.allCases
                            .first {
                                $0 != base
                            } ?? .cny
                }
            }

            Picker(
                "报价币种",
                selection:
                    $manualRateDraft.quote
            ) {
                ForEach(
                    Currency.allCases.filter {
                        $0
                            != manualRateDraft
                                .base
                    },
                    id: \.self
                ) {
                    Text($0.isoCode)
                        .tag($0)
                }
            }

            LabeledContent(
                "换算关系"
            ) {
                HStack(spacing: 6) {
                    Text(
                        "1 \(manualRateDraft.base.isoCode) ="
                    )
                    TextField(
                        "例如 7.25",
                        text:
                            $manualRateDraft
                                .rateText
                    )
                    .frame(width: 110)
                    Text(
                        manualRateDraft
                            .quote.isoCode
                    )
                }
            }

            DatePicker(
                "汇率日期",
                selection:
                    $manualRateDraft.asOf,
                in:
                    ...manualRateMaximumDate,
                displayedComponents: .date
            )
            .environment(
                \.timeZone,
                manualRateTimeZone
            )

            TextField(
                "来源（例如银行月结单或央行参考价）",
                text:
                    $manualRateDraft.source
            )

            Button(
                historicalExchangeRateRequest
                    == nil
                    ? "保存历史参考汇率"
                    : "保存并重新校验财务复核"
            ) {
                Task {
                    await saveManualRate()
                }
            }
            .disabled(
                isSavingManualRate
                    || manualRateDraft
                        .rateText
                        .trimmingCharacters(
                            in:
                                .whitespacesAndNewlines
                        )
                        .isEmpty
            )

            if let manualRateFeedback {
                Label(
                    manualRateFeedback,
                    systemImage:
                        manualRateSaved
                        ? "checkmark.circle"
                        : "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(
                    manualRateSaved
                        ? .green
                        : .red
                )
            }
        }
    }

    private var manualRateTimeZone:
        TimeZone
    {
        historicalExchangeRateRequest?
            .timeZone ?? .current
    }

    private var manualRateMaximumDate:
        Date
    {
        historicalExchangeRateRequest?
            .cutoffDate()
            ?? Date()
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

    private func configureManualRateDraft() {
        manualRateFeedback = nil
        manualRateSaved = false
        if let request =
                historicalExchangeRateRequest {
            manualRateDraft.base =
                request.base
            manualRateDraft.quote =
                request.quote
            manualRateDraft.asOf =
                request.cutoffDate()
                    ?? request
                        .cutoff
                        .utcStartDate
            return
        }
        if let reportingCurrency =
                context.store?
                    .snapshot?
                    .reportingCurrency {
            manualRateDraft.quote =
                reportingCurrency
            if manualRateDraft.base
                == reportingCurrency {
                manualRateDraft.base =
                    Currency.allCases.first {
                        $0
                            != reportingCurrency
                    } ?? .usd
            }
        }
    }

    private func saveManualRate() async {
        guard !isSavingManualRate else {
            return
        }
        guard let store = context.store else {
            manualRateSaved = false
            manualRateFeedback =
                "账本尚未加载，请稍后重试。"
            return
        }
        isSavingManualRate = true
        manualRateSaved = false
        manualRateFeedback = nil
        defer {
            isSavingManualRate = false
        }
        do {
            let rate = try manualRateDraft
                .build(
                    timeZone:
                        manualRateTimeZone,
                    cutoff:
                        historicalExchangeRateRequest?
                            .cutoff
                )
            guard await store
                    .recordManualExchangeRate(
                        rate
                    ) else {
                manualRateFeedback =
                    store.lastError?
                        .userFacingDescription
                    ?? "参考汇率未保存，请刷新后重试。"
                return
            }
            manualRateSaved = true
            let date = FinancialDate
                .businessDate(
                    from: rate.asOf,
                    timeZone: .gmt
                )
            let dateLabel = date.map {
                String(
                    format:
                        "%04d-%02d-%02d",
                    $0.year,
                    $0.month,
                    $0.day
                )
            } ?? "所选日期"
            manualRateFeedback =
                "已保存 \(dateLabel) "
                + "\(rate.base.isoCode)/"
                + "\(rate.quote.isoCode) "
                + "参考汇率；返回“需要处理”后可继续复核。"
        } catch ManualExchangeRateDraftError
                    .afterCutoff {
            manualRateFeedback =
                "汇率日期不能晚于本次复核截止日。"
        } catch ManualExchangeRateDraftError
                    .identicalCurrencies {
            manualRateFeedback =
                "基准币种与报价币种不能相同。"
        } catch {
            manualRateFeedback =
                "请输入正数汇率、有效日期和可核对来源。"
        }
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
