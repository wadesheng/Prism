import SwiftUI

struct OnboardingDraftPersistenceState:
    Equatable
{
    private(set) var unsavedProgress:
        OnboardingProgress?

    var message: String? {
        guard unsavedProgress != nil else {
            return nil
        }
        return "当前窗口内的草稿仍然保留，但尚未持久化到本地账本。请点击“重试保存”；保存成功前关闭此窗口可能丢失这些更改。"
    }

    mutating func recordFailure(
        for progress: OnboardingProgress
    ) {
        unsavedProgress = progress
    }

    mutating func recordSuccess(
        saved _: OnboardingProgress
    ) {
        unsavedProgress = nil
    }
}

struct OnboardingView: View {
    let store: AppStore
    let preferences: AppPreferences
    let onCompleted: () async -> Void

    @State private var progress =
        OnboardingProgress()
    @State private var didLoadProgress = false
    @State private var hasDisplayedUsefulResult =
        false
    @State private var hasCompleted = false
    @State private var isSaving = false
    @State private var showsImport = false
    @State private var errorMessage: String?
    @State private var draftPersistence =
        OnboardingDraftPersistenceState()
    @State private var isRetryingDraftSave =
        false

    private let pageCount = 4

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            pageContent
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity
                )
                .padding(.horizontal, 30)
                .padding(.vertical, 24)

            if let errorMessage {
                Label(
                    errorMessage,
                    systemImage:
                        "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.red)
                .padding(.horizontal, 30)
                .padding(.bottom, 8)
                .frame(
                    maxWidth: .infinity,
                    alignment: .leading
                )
            }

            if let message =
                    draftPersistence.message {
                HStack(
                    alignment: .firstTextBaseline,
                    spacing: 12
                ) {
                    Label(
                        message,
                        systemImage:
                            "externaldrive.badge.exclamationmark"
                    )
                    .foregroundStyle(.orange)
                    Spacer()
                    Button("重试保存") {
                        retryDraftSave()
                    }
                    .disabled(
                        isSaving
                            || isRetryingDraftSave
                    )
                }
                .padding(.horizontal, 30)
                .padding(.bottom, 8)
                .frame(
                    maxWidth: .infinity,
                    alignment: .leading
                )
            }

            Divider()
            footer
        }
        .frame(
            minWidth: 700,
            idealWidth: 780,
            minHeight: 620,
            idealHeight: 680
        )
        .interactiveDismissDisabled()
        .sheet(
            isPresented: $showsImport,
            onDismiss: {
                guard let message =
                        Self
                            .importDismissalMessage(
                                for: progress
                            ) else {
                    return
                }
                errorMessage = message
            }
        ) {
            let completedProgress =
                onboardingProgressAfterImport
            AssetImportView(
                store: store,
                diagnostics: nil,
                onboardingProgressAfterImport:
                    completedProgress
            ) {
                progress =
                    completedProgress
                errorMessage = nil
            }
        }
        .task {
            guard !didLoadProgress else {
                return
            }
            if let saved =
                    store.snapshot?
                        .onboardingProgress {
                progress = saved
            }
            didLoadProgress = true
        }
        .task(id: progress) {
            guard didLoadProgress,
                  !isSaving,
                  !hasCompleted else {
                return
            }
            guard store.snapshot?
                    .onboardingProgress
                    != progress else {
                return
            }
            try? await Task.sleep(
                for: .milliseconds(300)
            )
            guard !Task.isCancelled,
                  !isSaving,
                  !hasCompleted else {
                return
            }
            let candidate = progress
            await saveDraftProgress(candidate)
        }
    }

    static func importDismissalMessage(
        for progress: OnboardingProgress
    ) -> String? {
        guard progress.step < 3,
              progress.path
                == .importSnapshot else {
            return nil
        }
        return "导入已关闭，首次设置仍停留在导入步骤；已保存的财务数据不会丢失，可重新打开继续。"
    }

    @MainActor
    private func saveDraftProgress(
        _ candidate: OnboardingProgress
    ) async {
        let saved = await store
            .setOnboardingProgress(candidate)
        guard !Task.isCancelled,
              progress == candidate,
              !hasCompleted else {
            return
        }
        if saved {
            draftPersistence
                .recordSuccess(saved: candidate)
        } else {
            draftPersistence
                .recordFailure(for: candidate)
        }
    }

    private func retryDraftSave() {
        guard !isRetryingDraftSave else {
            return
        }
        isRetryingDraftSave = true
        let candidate = progress
        Task { @MainActor in
            await saveDraftProgress(candidate)
            isRetryingDraftSave = false
        }
    }

    private var onboardingProgressAfterImport:
        OnboardingProgress
    {
        var result = progress
        result.step = 3
        return result
    }

    private var header: some View {
        HStack(spacing: 18) {
            Image(systemName: pageSymbol)
                .font(
                    .system(
                        size: 27,
                        weight: .semibold
                    )
                )
                .foregroundStyle(PrismTheme.accent)
                .frame(width: 54, height: 54)
                .glassEffect(
                    .regular,
                    in: .rect(cornerRadius: 16)
                )
            VStack(
                alignment: .leading,
                spacing: 4
            ) {
                Text(pageTitle)
                    .font(
                        .largeTitle.weight(
                            .semibold
                        )
                    )
                    .tracking(-0.5)
                Text(pageSubtitle)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(
                "\(progress.step + 1) / \(pageCount)"
            )
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 24)
        .background(.background)
    }

    @ViewBuilder
    private var pageContent: some View {
        switch progress.step {
        case 0:
            privacyPage
        case 1:
            setupPage
        case 2:
            entryPage
        default:
            usefulResultPage
                .onAppear {
                    hasDisplayedUsefulResult =
                        hasUsefulFact
                }
        }
    }

    private var privacyPage: some View {
        VStack(
            alignment: .leading,
            spacing: 20
        ) {
            Text(
                "先确认数据边界，再建立你的第一条财务事实。"
            )
            .font(.title3)
            HStack(
                alignment: .top,
                spacing: 14
            ) {
                boundaryCard(
                    "本地加密账本",
                    detail:
                        "资产、负债、计划与确定性分析默认只保存在这台 Mac。",
                    symbol: "lock.shield"
                )
                boundaryCard(
                    "联网需要明确操作",
                    detail:
                        "只有在你配置服务并确认发送时，所选的脱敏分析数据才会发往对应地址。",
                    symbol: "network.badge.shield.half.filled"
                )
            }
            Text(
                "Prism 提供财务分析和决策支持，不执行交易，也不推荐具体证券。"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }

    private var setupPage: some View {
        VStack(
            alignment: .leading,
            spacing: 22
        ) {
            Text(
                "选择汇总口径和最方便的开始方式。账户归属可以稍后补充。"
            )
            .font(.title3)
            Picker(
                "默认报告币种",
                selection:
                    $progress.reportingCurrency
            ) {
                ForEach(
                    Currency.allCases,
                    id: \.self
                ) { currency in
                    Text(
                        "\(currency.symbol)  \(currency.isoCode)"
                    )
                    .tag(currency)
                }
            }
            .pickerStyle(.segmented)

            VStack(spacing: 12) {
                pathButton(
                    .manual,
                    title: "手工录入一项",
                    detail:
                        "只需名称、金额和币种，约 1 分钟。",
                    symbol: "square.and.pencil"
                )
                pathButton(
                    .importSnapshot,
                    title: "从 CSV 导入资产",
                    detail:
                        "先预览、映射和处理重复项，再写入账本。",
                    symbol:
                        "tablecells.badge.ellipsis"
                )
            }

            Label(
                "没有可靠汇率时，跨币种汇总会明确显示不可用，不会把缺失金额当作 0。",
                systemImage: "checkmark.shield"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }

    private var entryPage: some View {
        Group {
            switch progress.path {
            case .manual:
                manualEntryPage
            case .importSnapshot:
                importEntryPage
            case nil:
                ContentUnavailableView(
                    "尚未选择开始方式",
                    systemImage:
                        "arrow.left.circle",
                    description:
                        Text(
                            "返回上一步，选择手工录入或 CSV 导入。"
                        )
                )
            }
        }
    }

    private var manualEntryPage: some View {
        Form {
            Section("要记录什么") {
                Picker(
                    "类型",
                    selection:
                        $progress.manualDraft
                            .entryKind
                ) {
                    Text("资产")
                        .tag(
                            OnboardingEntryKind
                                .asset
                        )
                    Text("负债")
                        .tag(
                            OnboardingEntryKind
                                .liability
                        )
                }
                .pickerStyle(.segmented)
                TextField(
                    progress.manualDraft
                        .entryKind == .asset
                        ? "例如：工资卡余额"
                        : "例如：信用卡待还",
                    text:
                        $progress.manualDraft.name
                )
            }
            Section("金额") {
                TextField(
                    "当前金额",
                    text:
                        $progress.manualDraft.amount
                )
                Picker(
                    "币种",
                    selection:
                        $progress.manualDraft
                            .currency
                ) {
                    ForEach(
                        Currency.allCases,
                        id: \.self
                    ) {
                        Text($0.isoCode)
                            .tag($0)
                    }
                }
            }
            Section("分类") {
                if progress.manualDraft
                    .entryKind == .asset {
                    Picker(
                        "资产类别",
                        selection:
                            $progress.manualDraft
                                .assetCategory
                    ) {
                        ForEach(
                            AssetCategory.allCases
                                .filter {
                                    $0 != .stock
                                },
                            id: \.self
                        ) {
                            Text(
                                assetCategoryName(
                                    $0
                                )
                            )
                            .tag($0)
                        }
                    }
                    DatePicker(
                        "估值日期",
                        selection:
                            $progress.manualDraft
                                .valuationDate,
                        displayedComponents: .date
                    )
                    Text(
                        "股票需要在完成首次设置后，通过许可证券目录按精确代码验证并添加。"
                    )
                    .font(.caption)
                    .foregroundStyle(
                        .secondary
                    )
                } else {
                    Picker(
                        "负债类别",
                        selection:
                            $progress.manualDraft
                                .liabilityKind
                    ) {
                        ForEach(
                            LiabilityKind.allCases,
                            id: \.self
                        ) {
                            Text(
                                liabilityKindName(
                                    $0
                                )
                            )
                            .tag($0)
                        }
                    }
                }
            }
            Section {
                Text(
                    "这一步只保存一条可核对的事实；利率、账户归属、成本等可以稍后补充。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var importEntryPage: some View {
        VStack(
            alignment: .leading,
            spacing: 20
        ) {
            Text(
                "导入前会先显示有效行、错误行和可能重复项。只有你确认的资产会写入本地账本。"
            )
            .font(.title3)
            GroupBox {
                VStack(
                    alignment: .leading,
                    spacing: 10
                ) {
                    Label(
                        "至少需要 1 行有效资产",
                        systemImage:
                            "checkmark.circle"
                    )
                    Label(
                        "错误行可导出修正，不影响有效行预览",
                        systemImage:
                            "exclamationmark.triangle"
                    )
                    Label(
                        "取消或保存失败不会完成首次设置",
                        systemImage:
                            "arrow.uturn.backward.circle"
                    )
                }
                .padding(8)
                .frame(
                    maxWidth: .infinity,
                    alignment: .leading
                )
            }
            Button("打开资产快照导入…") {
                showsImport = true
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
    }

    private var usefulResultPage: some View {
        VStack(
            alignment: .leading,
            spacing: 18
        ) {
            if hasUsefulFact {
                Label(
                    "第一条财务事实已保存",
                    systemImage:
                        "checkmark.seal.fill"
                )
                .font(.title2.weight(.semibold))
                .foregroundStyle(.green)

                GroupBox("现在可以确认") {
                    VStack(
                        alignment: .leading,
                        spacing: 8
                    ) {
                        Text(savedFactSummary)
                            .font(.headline)
                        Text(firstConclusion)
                            .foregroundStyle(
                                .secondary
                            )
                    }
                    .padding(8)
                    .frame(
                        maxWidth: .infinity,
                        alignment: .leading
                    )
                }

                Text("继续补充后会解锁")
                    .font(.headline)
                HStack(
                    alignment: .top,
                    spacing: 12
                ) {
                    unlockCard(
                        "收支与现金",
                        "补充收入和支出，判断每月结余与现金安全。",
                        "banknote"
                    )
                    unlockCard(
                        "收益分析",
                        "补充成本和持仓，计算盈亏与回报。",
                        "chart.line.uptrend.xyaxis"
                    )
                    unlockCard(
                        "目标规划",
                        "建立目标与期限，检查资金覆盖。",
                        "target"
                    )
                }
            } else {
                ContentUnavailableView(
                    "还没有可分析的财务事实",
                    systemImage:
                        "tray.and.arrow.down",
                    description: Text(
                        "原因：尚未成功保存资产或负债。当前已保存 0 项；请返回录入，或重新打开导入。"
                    )
                )
            }
        }
    }

    private var footer: some View {
        HStack {
            HStack(spacing: 7) {
                ForEach(
                    0..<pageCount,
                    id: \.self
                ) { index in
                    Capsule()
                        .fill(
                            index == progress.step
                                ? Color.accentColor
                                : Color.secondary
                                    .opacity(0.25)
                        )
                        .frame(
                            width:
                                index
                                    == progress.step
                                    ? 24 : 8,
                            height: 8
                        )
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(
                "第 \(progress.step + 1) 步，共 \(pageCount) 步"
            )
            Spacer()
            if progress.step > 0 {
                Button("上一步") {
                    errorMessage = nil
                    progress.step -= 1
                }
                .disabled(isSaving)
            }
            if progress.step == 0 {
                Button("了解并继续") {
                    progress.step = 1
                }
                .keyboardShortcut(.defaultAction)
            } else if progress.step == 1 {
                Button("继续") {
                    guard progress.path != nil else {
                        errorMessage =
                            "请选择手工录入或 CSV 导入。"
                        return
                    }
                    applyReportingCurrencyAndContinue()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isSaving)
            } else if progress.step == 2,
                      progress.path == .manual {
                if isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("保存并查看结果") {
                    saveManualEntry()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isSaving)
            } else if progress.step == 3 {
                if isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("进入 Prism") {
                    finish()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(
                    isSaving
                        || !hasUsefulFact
                        || !hasDisplayedUsefulResult
                )
            }
        }
        .padding(20)
    }

    private var hasUsefulFact: Bool {
        guard let snapshot = store.snapshot else {
            return false
        }
        return snapshot.portfolio.assets
            .contains { !$0.isArchived }
            || snapshot.portfolio.liabilities
                .contains { !$0.isArchived }
    }

    private var savedFactSummary: String {
        guard let snapshot = store.snapshot else {
            return "账本尚未加载"
        }
        let assets = snapshot.portfolio.assets
            .count { !$0.isArchived }
        let liabilities = snapshot.portfolio
            .liabilities.count { !$0.isArchived }
        return "已保存 \(assets) 项资产、\(liabilities) 项负债"
    }

    private var firstConclusion: String {
        guard let snapshot = store.snapshot else {
            return "账本尚未加载，暂时不能生成结论。"
        }
        switch DashboardPresenter().present(
            snapshot,
            referenceDate: Date()
        ).netWorth {
        case let .available(value):
            return "按当前已录入数据，可确认净资产为 \(MoneyFormatter().string(from: value))。这是本地计算结果；未录入内容不会被猜测为 0。"
        case .unavailable:
            return "已录入内容可以单独查看，但净资产汇总暂不可用。通常是缺少估值或跨币种汇率；进入数据补全后会指出具体缺口。"
        }
    }

    private func pathButton(
        _ path: OnboardingPath,
        title: String,
        detail: String,
        symbol: String
    ) -> some View {
        Button {
            progress.path = path
            errorMessage = nil
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.title2)
                    .frame(width: 32)
                VStack(
                    alignment: .leading,
                    spacing: 3
                ) {
                    Text(title)
                        .fontWeight(.semibold)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(
                            .secondary
                        )
                }
                Spacer()
                Image(
                    systemName:
                        progress.path == path
                        ? "checkmark.circle.fill"
                        : "circle"
                )
                .foregroundStyle(
                    progress.path == path
                        ? Color.accentColor
                        : Color.secondary
                )
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            Color(
                nsColor:
                    .controlBackgroundColor
            ),
            in: RoundedRectangle(
                cornerRadius: 12
            )
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    progress.path == path
                        ? Color.accentColor
                        : Color.secondary
                            .opacity(0.2),
                    lineWidth:
                        progress.path == path
                        ? 2 : 1
                )
        }
    }

    private func boundaryCard(
        _ title: String,
        detail: String,
        symbol: String
    ) -> some View {
        VStack(
            alignment: .leading,
            spacing: 10
        ) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
            Text(title).fontWeight(.semibold)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(
            maxWidth: .infinity,
            minHeight: 165,
            alignment: .topLeading
        )
        .background(
            Color(
                nsColor:
                    .controlBackgroundColor
            ).opacity(0.45),
            in: RoundedRectangle(
                cornerRadius: 12
            )
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .stroke(
                    .quaternary,
                    lineWidth: 1
                )
        }
    }

    private func unlockCard(
        _ title: String,
        _ detail: String,
        _ symbol: String
    ) -> some View {
        VStack(
            alignment: .leading,
            spacing: 8
        ) {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
            Text(title).fontWeight(.semibold)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(
            maxWidth: .infinity,
            minHeight: 125,
            alignment: .topLeading
        )
        .background(
            Color(
                nsColor:
                    .controlBackgroundColor
            ),
            in: RoundedRectangle(
                cornerRadius: 10
            )
        )
    }

    private func saveManualEntry() {
        errorMessage = nil
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            var completedProgress =
                progress
            completedProgress.step = 3
            let saved: Bool
            do {
                switch progress.manualDraft
                    .entryKind {
                case .asset:
                    let entry = try progress
                        .manualDraft
                        .buildAssetEntry()
                    saved =
                        await store
                            .addOnboardingAsset(
                                entry.asset,
                                initialValuation:
                                    entry.valuation,
                                advancingTo:
                                    completedProgress
                            )
                case .liability:
                    let liability = try progress
                        .manualDraft
                        .buildLiability()
                    saved =
                        await store
                            .addOnboardingLiability(
                                liability,
                                advancingTo:
                                    completedProgress
                            )
                }
            } catch OnboardingManualDraftError
                .missingName {
                errorMessage =
                    "请输入名称；金额和其他已填内容仍然保留。"
                return
            } catch {
                errorMessage =
                    "请输入不小于 0 的有效金额；名称和其他已填内容仍然保留。"
                return
            }
            guard saved else {
                errorMessage =
                    if case .repository =
                        store.lastError {
                        "保存尚未完成；资产或负债、报告币种和首次设置进度均未更改。当前输入仍保留，可直接重试。"
                    } else {
                        store.lastError?
                            .userFacingDescription
                            ?? "保存失败；资产或负债与首次设置进度均未更改。当前输入仍保留，请检查后重试。"
                    }
                return
            }
            progress = completedProgress
        }
    }

    private func applyReportingCurrencyAndContinue() {
        errorMessage = nil
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            var nextProgress = progress
            nextProgress.step = 2
            guard await store
                .applyOnboardingReportingCurrency(
                    progress.reportingCurrency,
                    advancingTo:
                        nextProgress
                ) else {
                errorMessage =
                    if case .repository =
                        store.lastError {
                        "报告币种和首次设置进度均未保存，原有账本保持不变；当前选择仍保留，可直接重试。"
                    } else {
                        store.lastError?
                            .userFacingDescription
                            ?? "报告币种和首次设置进度未能保存，原有账本保持不变；请重试。"
                    }
                return
            }
            progress = nextProgress
        }
    }

    private func finish() {
        guard hasUsefulFact,
              hasDisplayedUsefulResult else {
            errorMessage =
                "请先成功保存一项资产或负债，并查看结果。"
            return
        }
        isSaving = true
        hasCompleted = true
        Task { @MainActor in
            guard await store.completeOnboarding(
                reportingCurrency:
                    progress.reportingCurrency
            ) else {
                hasCompleted = false
                isSaving = false
                errorMessage =
                    store.lastError?
                    .userFacingDescription
                    ?? "完成状态未能保存；财务数据已保留，请重试。"
                return
            }
            preferences.preferredReportCurrency =
                progress.reportingCurrency
            preferences.completeOnboarding()
            await onCompleted()
            isSaving = false
        }
    }

    private var pageTitle: String {
        [
            "欢迎使用 Prism",
            "选择开始方式",
            progress.path == .importSnapshot
                ? "导入资产快照"
                : "录入第一项",
            "第一份本地结论",
        ][progress.step]
    }

    private var pageSubtitle: String {
        [
            "先确认数据边界，再开始建立个人财务账本。",
            "选择报告币种，并从最容易的一条事实开始。",
            "先建立可核对的基础，详细信息以后再补。",
            "确认保存结果，并了解下一步能获得什么。",
        ][progress.step]
    }

    private var pageSymbol: String {
        [
            "sparkles",
            "arrow.triangle.branch",
            progress.path == .importSnapshot
                ? "tablecells"
                : "square.and.pencil",
            "checkmark.seal",
        ][progress.step]
    }

    private func assetCategoryName(
        _ category: AssetCategory
    ) -> String {
        switch category {
        case .cash: "现金"
        case .deposit: "存款"
        case .stock: "股票"
        case .fund: "基金"
        case .wealthManagement: "理财"
        case .bond: "债券"
        case .realEstate: "房产"
        case .insuranceCashValue:
            "保险现金价值"
        case .pension: "养老金"
        case .other: "其他"
        }
    }

    private func liabilityKindName(
        _ kind: LiabilityKind
    ) -> String {
        switch kind {
        case .creditCard: "信用卡"
        case .consumerLoan: "消费贷款"
        case .mortgage: "房贷"
        case .other: "其他"
        }
    }
}
