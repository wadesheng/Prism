import SwiftUI

struct OnboardingDraft: Equatable, Sendable {
    var reportingCurrency: Currency = .cny
    var riskCapacityScore = 50
    var riskWillingnessScore = 50
    var investmentHorizonYears = 10
    var liquidityNeedScore = 50
    var maximumAcceptableDrawdown: Decimal = 0.2

    func makeRiskProfile(effectiveAt: Date) throws -> RiskProfileVersion {
        try RiskProfileVersion(
            questionnaireVersion: "prism-onboarding-v1",
            effectiveAt: effectiveAt,
            riskCapacityScore: riskCapacityScore,
            riskWillingnessScore: riskWillingnessScore,
            investmentHorizonYears: investmentHorizonYears,
            liquidityNeedScore: liquidityNeedScore,
            maximumAcceptableDrawdown: maximumAcceptableDrawdown
        )
    }

}

struct OnboardingView: View {
    let store: AppStore
    let preferences: AppPreferences
    let onCompleted: () async -> Void

    @State private var draft = OnboardingDraft()
    @State private var page = 0
    @State private var isSaving = false
    @State private var errorMessage: String?

    private let pageCount = 3

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                Image(systemName: pageSymbol)
                    .font(.system(size: 27, weight: .semibold))
                    .foregroundStyle(PrismTheme.accent)
                    .frame(width: 54, height: 54)
                    .glassEffect(
                        .regular,
                        in: .rect(cornerRadius: 16)
                    )
                VStack(alignment: .leading, spacing: 4) {
                    Text(pageTitle)
                        .font(.largeTitle.weight(.semibold))
                        .tracking(-0.5)
                    Text(pageSubtitle)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(page + 1) / \(pageCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 24)
            .background(.background)

            Divider()

            Group {
                switch page {
                case 0: privacyPage
                case 1: currencyPage
                case 2: riskPage
                default: riskPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 30)
            .padding(.vertical, 24)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .padding(.horizontal, 30)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            HStack {
                HStack(spacing: 7) {
                    ForEach(0..<pageCount, id: \.self) { index in
                        Capsule()
                            .fill(index == page ? Color.accentColor : Color.secondary.opacity(0.25))
                            .frame(width: index == page ? 24 : 8, height: 8)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("第 \(page + 1) 步，共 \(pageCount) 步")
                Spacer()
                if page > 0 {
                    Button("上一步") {
                        errorMessage = nil
                        page -= 1
                    }
                    .disabled(isSaving)
                }
                if page < pageCount - 1 {
                    Button("继续") {
                        errorMessage = nil
                        page += 1
                    }
                    .keyboardShortcut(.defaultAction)
                } else {
                    if isSaving { ProgressView().controlSize(.small) }
                    Button("完成设置") { finish() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(isSaving)
                }
            }
            .padding(20)
        }
        .frame(width: 760, height: 610)
        .interactiveDismissDisabled()
    }

    private var privacyPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("你的财务数据默认只留在这台 Mac。Prism 的确定性分析不依赖网络，也不会连接银行或券商。")
                .font(.title3)
            HStack(alignment: .top, spacing: 14) {
                boundaryCard(
                    "本地加密账本",
                    detail: "资产、负债、计划与分析输入保存在本地加密 SQLite。",
                    symbol: "lock.shield"
                )
                boundaryCard(
                    "有限外部数据",
                    detail: "只有已配置的行情和资讯来源会联网；财务账本不会发送给这些来源。",
                    symbol: "network"
                )
            }
            Text("Prism 提供财务分析和决策支持，不执行交易，也不推荐具体证券。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var currencyPage: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("选择总览、分析和计划默认使用的报告币种。所有原始金额仍保留自己的币种。")
                .font(.title3)
            Picker("默认报告币种", selection: $draft.reportingCurrency) {
                ForEach(Currency.allCases, id: \.self) { currency in
                    Text("\(currency.symbol)  \(currency.isoCode)").tag(currency)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("默认报告币种")
            GroupBox {
                Label(
                    "Prism 不会猜测缺失汇率。没有可靠汇率时，跨币种汇总会明确显示不可用。",
                    systemImage: "checkmark.shield"
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }
        }
    }

    private var riskPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                Text("这五项会保存为带版本和生效时间的风险画像。它不会自动产生交易指令。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                scoreSlider(
                    "财务承受能力",
                    detail: "收入、资产缓冲和负债结构承受波动的能力",
                    value: $draft.riskCapacityScore,
                    low: "较弱",
                    high: "较强"
                )
                scoreSlider(
                    "心理风险意愿",
                    detail: "面对亏损和波动时仍能坚持计划的意愿",
                    value: $draft.riskWillingnessScore,
                    low: "保守",
                    high: "积极"
                )
                scoreSlider(
                    "流动性需求",
                    detail: "未来几年对随时可用资金的依赖程度",
                    value: $draft.liquidityNeedScore,
                    low: "较低",
                    high: "较高"
                )
                HStack {
                    Stepper(
                        "投资期限：\(draft.investmentHorizonYears) 年",
                        value: $draft.investmentHorizonYears,
                        in: 1...50
                    )
                    Spacer()
                    Picker("最大可接受回撤", selection: $draft.maximumAcceptableDrawdown) {
                        ForEach([5, 10, 15, 20, 30, 40, 50], id: \.self) { percent in
                            Text("\(percent)%").tag(Decimal(percent) / 100)
                        }
                    }
                    .frame(width: 230)
                }
            }
        }
    }

    private func boundaryCard(_ title: String, detail: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint)
            Text(title).fontWeight(.semibold)
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 165, alignment: .topLeading)
            .background(
                Color(nsColor: .controlBackgroundColor).opacity(0.45),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(.quaternary, lineWidth: 1)
            }
    }

    private func scoreSlider(
        _ title: String,
        detail: String,
        value: Binding<Int>,
        low: String,
        high: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).fontWeight(.semibold)
                Spacer()
                Text("\(value.wrappedValue) / 100").monospacedDigit()
            }
            Text(detail).font(.caption).foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int($0.rounded()) }
                ),
                in: 0...100,
                step: 5
            )
            .accessibilityLabel(title)
            .accessibilityValue("\(value.wrappedValue)，满分 100")
            HStack {
                Text(low)
                Spacer()
                Text(high)
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
    }

    private func finish() {
        errorMessage = nil
        let profile: RiskProfileVersion
        do {
            profile = try draft.makeRiskProfile(effectiveAt: Date())
        } catch {
            errorMessage = "风险画像输入无效，请返回检查后重试。"
            return
        }

        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            guard await store.applyOnboardingConfiguration(
                reportingCurrency: draft.reportingCurrency,
                riskProfile: profile
            ) else {
                errorMessage = store.lastError?.userFacingDescription
                    ?? "首次设置未能保存，现有账本没有变化。"
                return
            }
            preferences.preferredReportCurrency = draft.reportingCurrency
            preferences.completeOnboarding()
            await onCompleted()
        }
    }

    private var pageTitle: String {
        ["欢迎使用 Prism", "选择报告币种", "建立风险画像"][page]
    }

    private var pageSubtitle: String {
        ["先确认数据边界，再开始建立个人财务账本。", "决定汇总口径，不改变原始金额。", "让分析匹配你的真实承受能力与需求。"][page]
    }

    private var pageSymbol: String {
        ["sparkles", "yensign.circle", "gauge.with.dots.needle.50percent"][page]
    }
}
