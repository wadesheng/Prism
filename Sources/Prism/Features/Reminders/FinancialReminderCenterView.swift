import SwiftUI

enum FinancialReviewEvidenceAction:
    Equatable,
    Sendable
{
    case target(WorkspaceTarget)
    case marketDataSettings(
        HistoricalExchangeRateSettingsRequest
    )

    var target: WorkspaceTarget? {
        guard case .target(let target) =
                self else {
            return nil
        }
        return target
    }
}

struct FinancialReviewEvidenceActionResolver:
    Sendable
{
    func resolve(
        subject: FinancialReviewSubject,
        review: FinancialReviewSession,
        snapshot: LedgerSnapshot,
        availableAt: Date
    ) -> FinancialReviewEvidenceAction {
        let builder =
            MonthEndBaselineBuilder()
        let evidenceAvailableAt = max(
            availableAt,
            snapshot.updatedAt
        )
        let baseline = try? builder.build(
            ledger: snapshot,
            cutoff: review.period.end,
            reportingCurrency:
                snapshot.reportingCurrency,
            createdAt: evidenceAvailableAt,
            timeZone:
                review.businessTimeZone
        )
        let blocker =
            builder.confirmationBlocker(
                ledger: snapshot,
                period: review.period,
                reportingCurrency:
                    snapshot.reportingCurrency,
                subject: subject,
                availableAt:
                    evidenceAvailableAt,
                timeZone:
                    review.businessTimeZone
            )
        if blocker == .missingExchangeRate {
            let quote =
                snapshot.reportingCurrency
            let base =
                baseline.flatMap {
                    missingExchangeBase(
                        for: subject,
                        in: $0
                    )
                } ?? Currency.allCases.first {
                    $0 != quote
                }!
            return .marketDataSettings(
                HistoricalExchangeRateSettingsRequest(
                    base: base,
                    quote: quote,
                    cutoff:
                        review.period.end,
                    timeZoneIdentifier:
                        review
                            .timeZoneIdentifier
                )
            )
        }
        if subject.kind == .account,
           let account =
            snapshot.accounts.first(
                where: {
                    $0.id == subject.id
                        && !$0.isArchived
                }
           ),
           account.type != .securities,
           !account.type
            .supportsManualCashReconciliation,
           let baseline {
            let accountAssets =
                baseline.assets.filter {
                    $0.ownership.accountID
                        == subject.id
                }
            let evidenceTarget =
                accountAssets.first {
                    switch $0.status {
                    case .missing, .due,
                         .overdue, .partial:
                        true
                    case .reconciled,
                         .confirmed, .notDue:
                        false
                    }
                } ?? accountAssets.first
            if let evidenceTarget {
                return .target(
                    .assetValuation(
                        evidenceTarget.id
                    )
                )
            }
        }
        let target: WorkspaceTarget =
            switch subject.kind {
            case .account:
                .account(subject.id)
            case .asset:
                .assetValuation(
                    subject.id
                )
            case .liability:
                .liability(subject.id)
            }
        return .target(target)
    }

    private func missingExchangeBase(
        for subject:
            FinancialReviewSubject,
        in baseline:
            MonthEndFinancialBaseline
    ) -> Currency? {
        switch subject.kind {
        case .account:
            baseline.assets.first {
                $0.ownership.accountID
                    == subject.id
                    && $0.valuation != nil
                    && $0.convertedValue
                        == nil
            }?.valuation?.value.currency
        case .asset:
            baseline.assets.first {
                $0.id == subject.id
                    && $0.valuation != nil
                    && $0.convertedValue
                        == nil
            }?.valuation?.value.currency
        case .liability:
            baseline.liabilities.first {
                $0.id == subject.id
                    && $0.observation != nil
                    && $0.convertedValue
                        == nil
            }?.observation?.balance.currency
        }
    }
}

struct FinancialReminderCenterView: View {
    let store: AppStore
    let reminders: [FinancialReminder]
    let dataCompletionItems: [DataCompletionItem]
    let referenceDate: Date
    let session: WorkspaceSession
    @State private var showsFinancialReviewStart =
        false
    @State private var reviewStartPeriod:
        FinancialReviewPeriod?
    @State private var isUpdatingReview = false
    @State private var reviewMessage: String?
    @State private var selectedReviewID: UUID?

    private var reviewSessionsForDisplay:
        [FinancialReviewSession]
    {
        FinancialReviewSessionPresentation
            .sessionsForDisplay(
                store.snapshot?
                    .financialReviewSessionHistory
                    .sessions ?? []
            )
    }

    private var selectedReviewSession:
        FinancialReviewSession?
    {
        reviewSessionsForDisplay.first {
            $0.id == selectedReviewID
        } ?? reviewSessionsForDisplay.first
    }

    private var deduplicatedReminders:
        [FinancialReminder]
    {
        AttentionItemDeduplicator.reminders(
            reminders,
            dataCompletionItems:
                dataCompletionItems
        )
    }

    private var visibleDataCompletionItems: [DataCompletionItem] {
        dataCompletionItems.filter {
            session.reminderFilter.includes(
                severity: $0.urgency
            )
        }
    }

    private var visibleReminders: [FinancialReminder] {
        guard session.attentionMode == .all else {
            return []
        }
        return deduplicatedReminders.filter(
            session.reminderFilter.includes
        )
    }

    private var attentionMode: Binding<AttentionWorkspaceMode> {
        Binding(
            get: { session.attentionMode },
            set: { session.selectAttentionMode($0) }
        )
    }

    private var filter: Binding<FinancialReminderFilter> {
        Binding(
            get: { session.reminderFilter },
            set: { session.updateReminderFilter($0) }
        )
    }

    private var visibleReminderIDs: [FinancialReminderID] {
        visibleReminders.map { FinancialReminderID($0.id) }
    }

    private var visibleDataCompletionIDs:
        [DataCompletionItemID] {
        visibleDataCompletionItems.map {
            DataCompletionItemID($0.id)
        }
    }

    private var totalItemCount: Int {
        deduplicatedReminders.count
            + dataCompletionItems.count
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let context =
                        session.returnContext {
                        returnToSourceBar(
                            context
                        )
                    }
                    header
                    financialReviewPanel
                    summary
                    Picker(
                        "事项范围",
                        selection: attentionMode
                    ) {
                        ForEach(
                            AttentionWorkspaceMode.allCases
                        ) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel(
                        "切换全部事项或数据补全中心"
                    )
                    Picker("紧急程度", selection: filter) {
                        ForEach(FinancialReminderFilter.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityLabel("按紧急程度筛选需要处理的事项")

                    if visibleReminders.isEmpty {
                        if visibleDataCompletionItems.isEmpty {
                        ContentUnavailableView(
                            totalItemCount == 0 ? "目前没有需要处理的事项" : "此分组没有事项",
                            systemImage: totalItemCount == 0 ? "checkmark.circle" : "line.3.horizontal.decrease.circle",
                            description: Text(emptyDescription)
                        )
                        .frame(maxWidth: .infinity, minHeight: 280)
                        } else {
                            completionItems
                        }
                    } else if visibleDataCompletionItems.isEmpty {
                        LazyVStack(spacing: 12) {
                            ForEach(visibleReminders) { reminder in
                                reminderRow(reminder)
                                    .id(WorkspaceScrollAnchor.reminder(
                                        FinancialReminderID(reminder.id)
                                    ))
                            }
                        }
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(visibleDataCompletionItems) {
                                dataCompletionRow($0)
                            }
                            ForEach(visibleReminders) { reminder in
                                reminderRow(reminder)
                                    .id(WorkspaceScrollAnchor.reminder(
                                        FinancialReminderID(reminder.id)
                                    ))
                            }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: 980, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .onChange(of: visibleReminderIDs, initial: true) { _, _ in
                reconcileSelection()
                restoreScrollPosition(using: proxy)
            }
            .onChange(
                of: visibleDataCompletionIDs,
                initial: true
            ) { _, _ in
                reconcileSelection()
                restoreScrollPosition(using: proxy)
            }
            .onChange(of: session.attentionMode) {
                _, _ in
                reconcileSelection()
                restoreScrollPosition(using: proxy)
            }
            .onChange(of: session.currentScrollAnchor) { _, _ in
                restoreScrollPosition(using: proxy)
            }
            .onChange(of: session.selectedReminderID) { _, _ in
                reconcileSelection()
            }
            .onChange(
                of:
                    reviewSessionsForDisplay
                    .map(\.id),
                initial: true
            ) { _, ids in
                if let selectedReviewID,
                   ids.contains(
                       selectedReviewID
                   ) {
                    return
                }
                selectedReviewID =
                    ids.first
            }
        }
        .navigationTitle("需要处理")
        .sheet(
            isPresented:
                $showsFinancialReviewStart
        ) {
            FinancialReviewStartView(
                referenceDate: referenceDate,
                initialPeriod:
                    reviewStartPeriod
            ) {
                period in
                let saved =
                    await store
                        .startFinancialReview(
                            period: period
                        )
                return saved
                    ? nil
                    : store.lastError?
                        .userFacingDescription
            }
        }
        .onChange(
            of: showsFinancialReviewStart
        ) { _, isPresented in
            if !isPresented {
                reviewStartPeriod = nil
            }
        }
        .onChange(
            of:
                session
                    .pendingFinancialReviewPeriod,
            initial: true
        ) { _, _ in
            applyPendingReviewRoute()
        }
        .sheet(
            isPresented: Binding(
                get: {
                    session.dataCompletionDestination != nil
                },
                set: { isPresented in
                    if !isPresented {
                        session.dismissDataCompletion()
                    }
                }
            )
        ) {
            switch session.dataCompletionDestination {
            case .cashFlow:
                AnalysisInputEditor(
                    store: store,
                    initialSection: .cashFlow
                )
            case let .transactions(assetID):
                AnalysisInputEditor(
                    store: store,
                    initialSection: .transactions,
                    initialAssetID: assetID
                )
            case .goals:
                AnalysisInputEditor(
                    store: store,
                    initialSection: .goals
                )
            case .assetValuation, .assetDetails,
                 .marketDataSettings,
                 .stressScenario, .longTermPlanning, nil:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var financialReviewPanel:
        some View {
        GroupBox {
            if let review = selectedReviewSession,
               let snapshot = store.snapshot {
                let progress = snapshot
                    .financialReviewProgress(
                        for: review
                    )
                VStack(
                    alignment: .leading,
                    spacing: 10
                ) {
                    if reviewSessionsForDisplay
                        .count > 1 {
                        Picker(
                            "复核期间",
                            selection:
                                Binding(
                                    get: {
                                        selectedReviewID
                                            ?? review.id
                                    },
                                    set: {
                                        selectedReviewID =
                                            $0
                                    }
                                )
                        ) {
                            ForEach(
                                reviewSessionsForDisplay
                            ) { candidate in
                                Text(
                                    PeriodicReportDatePresentation
                                        .reviewRange(
                                            start: candidate
                                                .period.start,
                                            end: candidate
                                                .period.end
                                        )
                                )
                                .tag(candidate.id)
                            }
                        }
                    }
                    HStack {
                        Label(
                            review.status
                                == .completed
                                ? "最近一次财务复核已完成"
                                : review.status
                                    == .paused
                                    ? "财务复核已暂停"
                                    : "财务复核进行中",
                            systemImage:
                                review.status
                                    == .completed
                                    ? "checkmark.seal.fill"
                                    : "checklist"
                        )
                        .font(.headline)
                        Spacer()
                        Text(
                            "\(progress.completedCount)/\(progress.totalCount) 项"
                        )
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    }
                    ProgressView(
                        value: Double(
                            progress.completedCount
                        ),
                        total: Double(
                            max(
                                progress.totalCount,
                                1
                            )
                        )
                    )
                    Text(
                        reviewScopeDescription(
                            review,
                            progress: progress
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    HStack {
                        if review.status
                            != .completed,
                           let next =
                            progress
                                .remainingSubjects
                                .first {
                            let action =
                                FinancialReviewEvidenceActionResolver()
                                    .resolve(
                                    subject: next,
                                    review: review,
                                    snapshot:
                                        snapshot,
                                    availableAt:
                                        referenceDate
                                )
                            if case let
                                .marketDataSettings(
                                    exchangeRateRequest
                                ) = action {
                                SettingsLink {
                                    Label(
                                        "补充截至 \(exchangeRateRequest.cutoffLabel) 的 \(exchangeRateRequest.base.isoCode)/\(exchangeRateRequest.quote.isoCode) 汇率",
                                        systemImage:
                                            "arrow.left.arrow.right.circle"
                                    )
                                }
                                .buttonStyle(
                                    .borderedProminent
                                )
                                .simultaneousGesture(
                                    TapGesture()
                                        .onEnded {
                                            SettingsNavigationRouter
                                                .request(
                                                    .marketData,
                                                    historicalExchangeRate:
                                                        exchangeRateRequest
                                                )
                                        }
                                )
                                Text(
                                    "新事实已保存，但缺少截止日前可用的换算汇率；设置页会预填币种和 \(exchangeRateRequest.cutoffLabel)，补齐后本项会自动完成。"
                                )
                                .font(.caption)
                                .foregroundStyle(
                                    .secondary
                                )
                            } else {
                                Button(
                                    "处理下一项："
                                        + reviewSubjectName(
                                            next,
                                            snapshot:
                                                snapshot
                                        )
                                ) {
                                    openReviewSubject(
                                        next,
                                        cutoff:
                                            review.period.end,
                                        timeZoneIdentifier:
                                            review
                                                .timeZoneIdentifier,
                                        target:
                                            action.target
                                    )
                                }
                                .buttonStyle(
                                    .borderedProminent
                                )
                                if review.status
                                    == .inProgress,
                                   next.kind
                                    != .liability {
                                    Button(
                                        next.kind
                                            == .account
                                            ? "确认账户事实已核对"
                                            : "确认资产事实已核对"
                                    ) {
                                        confirmReviewSubject(
                                            next,
                                            reviewID:
                                                review.id
                                        )
                                    }
                                } else if next.kind
                                    == .liability {
                                    Text(
                                        "负债需录入截至本期末的新余额，不能用“无变化”代替。"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(
                                        .secondary
                                    )
                                }
                            }
                        }
                        Spacer()
                        if review.status
                            != .completed {
                            Button(
                                review.status
                                    == .paused
                                    ? "继续复核"
                                    : "暂停复核"
                            ) {
                                updateReviewPauseState(
                                    review
                                )
                            }
                        } else {
                            Button(
                                "开始新的复核…"
                            ) {
                                reviewStartPeriod =
                                    nil
                                showsFinancialReviewStart =
                                    true
                            }
                        }
                    }
                    .disabled(isUpdatingReview)
                }
            } else {
                HStack {
                    VStack(
                        alignment: .leading,
                        spacing: 3
                    ) {
                        Text("财务复核")
                            .font(.headline)
                        Text(
                            "按期间固定到期范围；更新或确认事实后自动计算进度，完成后才能冻结月末基线。"
                        )
                        .font(.caption)
                        .foregroundStyle(
                            .secondary
                        )
                    }
                    Spacer()
                    Button("开始财务复核…") {
                        reviewStartPeriod = nil
                        showsFinancialReviewStart =
                            true
                    }
                    .buttonStyle(
                        .borderedProminent
                    )
                }
            }
            if let reviewMessage {
                Text(reviewMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } label: {
            Label(
                "复核会话",
                systemImage: "checklist.checked"
            )
        }
    }

    private func reviewScopeDescription(
        _ review: FinancialReviewSession,
        progress: FinancialReviewProgress
    ) -> String {
        if progress.totalCount == 0 {
            return "本期没有到期事实；已记录“本期无需更新”的月末确认，可直接冻结基线。"
        }
        if progress.isComplete {
            return "本期固定范围已全部取得证据，可以冻结月末基线。"
        }
        return "本期范围固定为 \(progress.totalCount) 项，尚余 \(progress.remainingSubjects.count) 项；离开后可继续。"
    }

    private func applyPendingReviewRoute() {
        guard let period =
                session
                    .consumePendingFinancialReviewPeriod()
        else {
            return
        }
        if let existing =
            reviewSessionsForDisplay.first(
                where: {
                    $0.period == period
                }
            ) {
            selectedReviewID = existing.id
            reviewStartPeriod = nil
            showsFinancialReviewStart = false
            return
        }
        reviewStartPeriod = period
        showsFinancialReviewStart = true
    }

    private func returnToSourceBar(
        _ context: WorkspaceReturnContext
    ) -> some View {
        HStack(spacing: 10) {
            Label(
                "已从\(context.section.title)打开需要处理",
                systemImage: "scope"
            )
            .font(.callout)
            Spacer()
            Button {
                _ = session.returnToSource()
            } label: {
                Label(
                    "返回\(context.section.title)",
                    systemImage:
                        "arrow.uturn.backward"
                )
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.bar)
    }

    private func reviewSubjectName(
        _ subject: FinancialReviewSubject,
        snapshot: LedgerSnapshot
    ) -> String {
        switch subject.kind {
        case .account:
            return snapshot.accounts.first {
                $0.id == subject.id
            }?.name ?? "账户"
        case .asset:
            return snapshot.portfolio.assets.first {
                $0.id == subject.id
            }?.name ?? "资产"
        case .liability:
            return snapshot.portfolio
                .liabilities.first {
                    $0.id == subject.id
                }?.name ?? "负债"
        }
    }

    private func openReviewSubject(
        _ subject: FinancialReviewSubject,
        cutoff: FinancialDate,
        timeZoneIdentifier: String,
        target: WorkspaceTarget?
    ) {
        session
            .drillDownToFinancialReviewEvidence(
                subject: subject,
                cutoff: cutoff,
                timeZoneIdentifier:
                    timeZoneIdentifier,
                target: target
            )
    }

    private func confirmReviewSubject(
        _ subject: FinancialReviewSubject,
        reviewID: UUID
    ) {
        let subjectName = store.snapshot.map {
            reviewSubjectName(
                subject,
                snapshot: $0
            )
        } ?? "当前对象"
        isUpdatingReview = true
        reviewMessage =
            "正在确认\(subjectName)的本期事实已核对…"
        Task { @MainActor in
            defer {
                isUpdatingReview = false
            }
            let saved: Bool
            switch subject.kind {
            case .account:
                saved = await store
                    .confirmFinancialReviewFact(
                        sessionID: reviewID,
                        accountID: subject.id
                    )
            case .asset:
                saved = await store
                    .confirmFinancialReviewAssetFact(
                        sessionID: reviewID,
                        assetID: subject.id
                    )
            case .liability:
                saved = false
            }
            reviewMessage = saved
                ? "\(subjectName)的本期事实已完成核对；已记录账本版本并重新计算复核进度。"
                : store.lastError?
                    .userFacingDescription
                    ?? "\(subjectName)的核对确认未保存，请刷新后重试。"
        }
    }

    private func updateReviewPauseState(
        _ review: FinancialReviewSession
    ) {
        isUpdatingReview = true
        Task { @MainActor in
            defer {
                isUpdatingReview = false
            }
            let saved =
                review.status == .paused
                ? await store
                    .resumeFinancialReview(
                        sessionID: review.id
                    )
                : await store
                    .pauseFinancialReview(
                        sessionID: review.id
                    )
            reviewMessage = saved
                ? (
                    review.status == .paused
                        ? "复核已继续。"
                        : "复核已暂停，进度和固定范围均已保存。"
                )
                : store.lastError?
                    .userFacingDescription
                    ?? "复核状态未更新。"
        }
    }

    private var completionItems: some View {
        LazyVStack(spacing: 12) {
            ForEach(visibleDataCompletionItems) {
                dataCompletionRow($0)
            }
        }
    }

    private func dataCompletionRow(
        _ item: DataCompletionItem
    ) -> some View {
        let itemID = DataCompletionItemID(item.id)
        return DataCompletionCard(
            item: item,
            session: session,
            isSelected:
                session.selectedDataCompletionID
                    == itemID,
            onSelect: {
                session.selectDataCompletion(
                    id: itemID
                )
                session.updateCurrentScrollAnchor(
                    .dataCompletion(itemID)
                )
            }
        )
        .id(
            WorkspaceScrollAnchor
                .dataCompletion(itemID)
        )
    }

    @ViewBuilder
    private func reminderRow(_ reminder: FinancialReminder) -> some View {
        let reminderID = FinancialReminderID(reminder.id)
        let isSelected = session.selectedReminderID == reminderID
        let target = FinancialReminderNavigation
            .target(
                for: reminder,
                ledger: store.snapshot
            )
        Button {
            open(reminderID, target: target)
        } label: {
            ReminderCard(
                reminder: reminder,
                isSelected: isSelected,
                showsObjectLink: true
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint(
            "打开对应处理页面，可返回此提醒"
        )
    }

    private func open(
        _ reminderID: FinancialReminderID,
        target: WorkspaceTarget
    ) {
        session.drillDownFromReminder(id: reminderID, to: target)
    }

    private func reconcileSelection() {
        if session.attentionMode == .dataCompletion {
            let selectedID =
                session.selectedDataCompletionID
            let reconciledID = selectedID.flatMap {
                visibleDataCompletionIDs.contains($0)
                    ? $0 : nil
            } ?? visibleDataCompletionIDs.first
            guard selectedID != reconciledID else {
                return
            }
            session.selectDataCompletion(
                id: reconciledID
            )
            session.updateCurrentScrollAnchor(
                reconciledID.map(
                    WorkspaceScrollAnchor
                        .dataCompletion
                )
            )
            return
        }
        let selectedID = session.selectedReminderID
        let reconciledID = selectedID.flatMap { visibleReminderIDs.contains($0) ? $0 : nil }
            ?? visibleReminderIDs.first

        guard selectedID != reconciledID else { return }
        session.selectReminder(id: reconciledID)
        session.updateCurrentScrollAnchor(reconciledID.map(WorkspaceScrollAnchor.reminder))
    }

    private func restoreScrollPosition(using proxy: ScrollViewProxy) {
        guard let anchor =
                session.currentScrollAnchor else {
            return
        }
        if let reminderID = anchor.reminderID,
           visibleReminderIDs.contains(reminderID) {
            proxy.scrollTo(anchor, anchor: .center)
            return
        }
        if let dataCompletionID =
                anchor.dataCompletionID,
           visibleDataCompletionIDs.contains(
               dataCompletionID
           ) {
            proxy.scrollTo(anchor, anchor: .center)
        }
    }

    private var header: some View {
        PrismPageHeader(
            session.attentionMode == .dataCompletion
                ? "数据补全中心" : "需要处理",
            subtitle: "每项都来自本地账本事实，并明确说明需要更新、补数据、确认或决策 · 更新于 \(referenceDate.formatted(date: .abbreviated, time: .shortened))"
        )
    }

    private var summary: some View {
        HStack(spacing: 18) {
            PrismMetric(
                "优先处理",
                value: priorityItemCount.formatted(),
                detail: "风险较高，建议先处理",
                color: .red
            )
            PrismDivider()
            PrismMetric(
                "近期处理",
                value: (
                    deduplicatedReminders.count {
                        $0.severity == .warning
                    } + dataCompletionItems.count {
                        $0.urgency == .warning
                    }
                ).formatted(),
                detail: "建议近期完成",
                color: .orange
            )
            PrismDivider()
            PrismMetric(
                "按计划处理",
                value: plannedItemCount.formatted(),
                detail: "可按计划安排",
                color: PrismTheme.accent
            )
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private var plannedItemCount: Int {
        deduplicatedReminders.count {
            $0.severity == .info
        }
            + dataCompletionItems.count {
                $0.urgency == .info
            }
    }

    private var priorityItemCount: Int {
        deduplicatedReminders.count {
            $0.severity == .critical
        }
            + dataCompletionItems.count {
                $0.urgency == .critical
            }
    }

    private var emptyDescription: String {
        if totalItemCount == 0 {
            return "已检查数据缺口、到期与续期日期、目标进度、应急金、配置区间和数据新鲜度。没有足够证据的项目不会生成事项。"
        }
        return "切换到“全部”或其他紧急程度查看剩余事项。"
    }
}

enum AttentionItemDeduplicator {
    static func reminders(
        _ reminders: [FinancialReminder],
        dataCompletionItems:
            [DataCompletionItem]
    ) -> [FinancialReminder] {
        let valuationAssetIDs = Set(
            dataCompletionItems.compactMap {
                item -> UUID? in
                guard case let
                        .assetValuation(assetID)
                        = item.destination else {
                    return nil
                }
                return assetID
            }
        )
        return reminders.filter {
            !(
                (
                    $0.kind == .staleData
                        || $0.kind
                            == .assetReview
                )
                    && valuationAssetIDs
                        .contains($0.entityID)
            )
        }
    }
}

enum FinancialReviewSessionPresentation {
    static func sessionsForDisplay(
        _ sessions:
            [FinancialReviewSession]
    ) -> [FinancialReviewSession] {
        let open = sessions.filter {
            $0.status.isOpen
        }
        if !open.isEmpty {
            return open
        }
        return sessions.last.map { [$0] }
            ?? []
    }
}

private struct DataCompletionCard: View {
    let item: DataCompletionItem
    let session: WorkspaceSession
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Label(
                    item.title,
                    systemImage: "rectangle.and.pencil.and.ellipsis"
                )
                .font(.headline)
                Spacer()
                HStack(spacing: 6) {
                    Text(item.requirement.title)
                        .foregroundStyle(
                            item.requirement.tint
                        )
                    Text(item.status.title)
                        .foregroundStyle(.purple)
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    item.requirement.tint.opacity(0.1),
                    in: Capsule()
                )
            }
            Text(item.detail)
                .font(.callout)
                .foregroundStyle(.secondary)
            LabeledContent(
                "需要补充",
                value: item.missingFields.joined(
                    separator: "、"
                )
            )
            LabeledContent(
                "恢复结果",
                value: item.affectedResults.joined(
                    separator: "、"
                )
            )
            Text("完成条件：\(item.completionCondition)")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                actionControl
            }
        }
        .padding(16)
        .background(
            isSelected
                ? Color.accentColor.opacity(0.08)
                : Color.purple.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 16)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    isSelected
                        ? Color.accentColor
                        : Color.purple.opacity(0.2),
                    lineWidth: isSelected ? 2 : 1
                )
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var actionControl: some View {
        switch item.destination {
        case .cashFlow:
            Button {
                onSelect()
                session.presentDataCompletion(.cashFlow)
            } label: {
                actionLabel
            }
            .buttonStyle(.borderedProminent)
        case let .assetValuation(id):
            Button {
                onSelect()
                session.drillDown(
                    to: .assetValuation(id)
                )
            } label: {
                actionLabel
            }
            .buttonStyle(.borderedProminent)
        case let .assetDetails(id):
            Button {
                onSelect()
                session.drillDown(
                    to: .assetDetails(id)
                )
            } label: {
                actionLabel
            }
            .buttonStyle(.borderedProminent)
        case .marketDataSettings:
            SettingsLink {
                actionLabel
            }
            .buttonStyle(.borderedProminent)
            .simultaneousGesture(
                TapGesture().onEnded {
                    onSelect()
                    SettingsNavigationRouter
                        .request(.marketData)
                }
            )
        case .transactions, .goals:
            Button {
                onSelect()
                session.presentDataCompletion(
                    item.destination
                )
            } label: {
                actionLabel
            }
            .buttonStyle(.borderedProminent)
        case .stressScenario:
            Button {
                onSelect()
                session.drillDown(
                    to: .stressScenarioInput
                )
            } label: {
                actionLabel
            }
            .buttonStyle(.borderedProminent)
        case .longTermPlanning:
            Button {
                onSelect()
                session.drillDown(
                    to: .longTermPlanning
                )
            } label: {
                actionLabel
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var actionLabel: some View {
        Label(
            item.actionTitle,
            systemImage: "arrow.right.circle.fill"
        )
    }
}

private extension DataCompletionRequirement {
    var tint: Color {
        switch self {
        case .blocking: .red
        case .enhancement: .blue
        }
    }
}

private struct ReminderCard: View {
    let reminder: FinancialReminder
    let isSelected: Bool
    let showsObjectLink: Bool

    private var actionStatus: FinancialActionStatus {
        FinancialActionStatus.status(for: reminder.kind)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: reminder.kind.systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(reminder.severity.tint)
                .frame(width: 38, height: 38)
                .background(reminder.severity.tint.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(reminder.title)
                        .font(.headline)
                    Spacer()
                    Text(actionStatus.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(actionStatus.tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            actionStatus.tint.opacity(0.1),
                            in: Capsule()
                        )
                }
                Text(reminder.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(actionStatus.guidance)
                    .font(.caption)
                    .foregroundStyle(actionStatus.tint)
                    .fixedSize(horizontal: false, vertical: true)
                if showsObjectLink {
                    Label("查看对象详情", systemImage: "arrow.right.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                        .padding(.top, 2)
                }
            }
        }
        .padding(16)
        .background(
            isSelected ? Color.accentColor.opacity(0.08) : Color.clear,
            in: RoundedRectangle(cornerRadius: 16)
        )
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    isSelected ? Color.accentColor : Color.primary.opacity(0.12),
                    lineWidth: isSelected ? 2 : 1
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(reminder.title)，\(actionStatus.title)，\(reminder.detail)，\(actionStatus.guidance)"
        )
        .accessibilityValue(isSelected ? "已选择" : "")
    }
}

private extension FinancialReminderKind {
    var systemImage: String {
        switch self {
        case .assetMaturity: "calendar.badge.clock"
        case .insuranceRenewal: "shield.lefthalf.filled.badge.checkmark"
        case .goalReview: "target"
        case .emergencyFund: "lifepreserver.fill"
        case .allocationBoundary: "chart.pie.fill"
        case .staleData: "clock.badge.exclamationmark"
        case .actionPlanReview: "checklist.checked"
        case .actionPlanReconfirmation: "arrow.triangle.2.circlepath.circle.fill"
        case .accountReview: "rectangle.stack.badge.clock"
        case .liabilityReview: "creditcard.trianglebadge.exclamationmark"
        case .assetReview: "building.columns.fill"
        case .cashOverallShortfall:
            "chart.line.downtrend.xyaxis"
        case .cashAccountShortfall:
            "rectangle.stack.badge.exclamationmark"
        case .expectedCashOccurrenceDue:
            "calendar.badge.exclamationmark"
        case .cashForecastStale:
            "arrow.clockwise.circle"
        case .longTermBaselineStale:
            "calendar.badge.exclamationmark"
        case .longTermScenarioReview:
            "clock.arrow.circlepath"
        case .longTermShortfall:
            "chart.line.downtrend.xyaxis"
        case .longTermContributionGap:
            "plus.forwardslash.minus"
        }
    }
}

private extension FinancialActionStatus {
    var tint: Color {
        switch self {
        case .pendingUpdate: .blue
        case .needsData: .purple
        case .pendingConfirmation: .teal
        case .needsAttention: .orange
        case .pendingDecision: .indigo
        case .recalculationRecommended: .cyan
        }
    }
}

private extension FinancialReminderSeverity {
    var tint: Color {
        switch self {
        case .critical: .red
        case .warning: .orange
        case .info: .blue
        }
    }
}
