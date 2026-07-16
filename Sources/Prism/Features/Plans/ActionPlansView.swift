import SwiftUI

struct ActionPlansView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let diagnostics: LocalDiagnosticsController?
    let query: String
    @Binding var selection: UUID?
    let openDeterministicAnalysis: () -> Void

    @State private var isWorking = false
    @State private var showArchiveConfirmation = false
    @State private var localError: String?

    private var allRows: [ActionPlanListRowPresentation] {
        ActionPlanPresenter().listRows(
            history: snapshot.actionPlanHistory,
            ledger: snapshot,
            referenceDate: referenceDate,
            timeZone: .current
        )
    }

    private var rows: [ActionPlanListRowPresentation] {
        let planByID = Dictionary(
            uniqueKeysWithValues: snapshot.actionPlanHistory.plans.map { ($0.id, $0) }
        )
        return allRows.filter { row in
            guard let plan = planByID[row.id] else {
                return false
            }
            return WorkspaceSearch.matches(
                query: query,
                fields: PlansWorkspaceNavigator.actionPlanSearchFields(
                    row: row,
                    plan: plan
                )
            )
        }
    }

    var body: some View {
        Group {
            if allRows.isEmpty {
                ContentUnavailableView {
                    Label("还没有行动计划", systemImage: "checklist")
                } description: {
                    Text("行动计划只会在当前确定性分析发现类别配置偏离后，由你明确确认创建。")
                } actions: {
                    Button("前往确定性分析") { openDeterministicAnalysis() }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if rows.isEmpty {
                ContentUnavailableView(
                    "没有匹配的行动计划",
                    systemImage: "magnifyingglass",
                    description: Text("请尝试其他关键词。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    planList
                        .frame(
                            minWidth: PlansWorkspaceLayout.listMinimumWidth,
                            idealWidth: PlansWorkspaceLayout.listIdealWidth,
                            maxWidth: PlansWorkspaceLayout.listMaximumWidth
                        )
                    detailPane
                        .frame(
                            minWidth: PlansWorkspaceLayout.detailMinimumWidth,
                            maxWidth: .infinity,
                            maxHeight: .infinity
                        )
                }
            }
        }
        .onAppear { repairSelection() }
        .onChange(of: snapshot.revision) { _, _ in repairSelection() }
        .onChange(of: query) { _, _ in repairSelection() }
        .onChange(of: referenceDate) { _, _ in repairSelection() }
        .confirmationDialog(
            "归档这个行动计划？",
            isPresented: $showArchiveConfirmation
        ) {
            Button("归档", role: .destructive) { archiveSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("归档会停止复盘提醒，但保留计划、手动状态与历史证据。")
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    guard let plan = selectedPlan else { return }
                    review(plan.id)
                } label: {
                    Label("立即复盘", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .help("立即复盘（⇧⌘R）")
                .disabled(
                    isWorking || selectedPlan == nil || selectedPlan?.archivedAt != nil
                )
            }
        }
    }

    private var planList: some View {
        List(selection: $selection) {
            Section("行动计划") {
                ForEach(rows) { row in
                    HStack(spacing: 10) {
                        Image(systemName: row.status.systemImage)
                            .foregroundStyle(row.status.color)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(row.title)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(row.status.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(row.status.color)
                                    .lineLimit(1)
                            }
                            Text("\(row.progressText) · 目标 \(row.targetDateText)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .tag(row.id)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder private var detailPane: some View {
        if let plan = selectedPlan {
            let detail = ActionPlanPresenter().detail(
                plan: plan,
                ledger: snapshot,
                referenceDate: referenceDate,
                timeZone: .current
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    detailHeader(detail, plan: plan)

                    if detail.status == .reconfirmationRequired {
                        Label(
                            "报告币种或配置策略已变化。原计划保留为历史证据，请回到分析重新确认。",
                            systemImage: "arrow.triangle.2.circlepath.circle.fill"
                        )
                        .foregroundStyle(.orange)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    }

                    Text("类别任务")
                        .font(.title3.bold())
                    ForEach(detail.tasks) { task in
                        taskCard(task, plan: plan)
                    }

                    if let review = detail.latestReview {
                        latestReviewCard(review)
                    } else {
                        noReviewCard(plan: plan)
                    }

                    if !detail.dataGapTexts.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("证据边界", systemImage: "info.circle")
                                .font(.headline)
                            ForEach(detail.dataGapTexts, id: \.self) { text in
                                Text("• \(text)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(16)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
                    }

                    if let message = localError ?? store.lastError?.userFacingDescription {
                        Label(message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }
                .padding(24)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        } else {
            ContentUnavailableView("选择一个计划", systemImage: "sidebar.left")
        }
    }

    private func detailHeader(
        _ detail: ActionPlanDetailPresentation,
        plan: ActionPlan
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(detail.title)
                        .font(.largeTitle.bold())
                    Label(detail.status.title, systemImage: detail.status.systemImage)
                        .foregroundStyle(detail.status.color)
                }
                Spacer()
                Menu {
                    Button("立即复盘", systemImage: "arrow.clockwise") { review(plan.id) }
                        .disabled(isWorking || plan.archivedAt != nil)
                    Divider()
                    Button("归档计划", systemImage: "archivebox", role: .destructive) {
                        showArchiveConfirmation = true
                    }
                    .disabled(isWorking || plan.archivedAt != nil)
                } label: {
                    Label("计划操作", systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
            }
            ProgressView(value: detail.progress)
                .accessibilityLabel("计划进度")
                .accessibilityValue(detail.progress.formatted(.percent))
            VStack(alignment: .leading, spacing: 6) {
                Label(detail.createdAtText, systemImage: "clock")
                Label(detail.scheduleText, systemImage: "calendar")
                Label(detail.sourceText, systemImage: "doc.text.magnifyingglass")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func taskCard(
        _ task: ActionPlanTaskPresentation,
        plan: ActionPlan
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.category)
                        .font(.headline)
                    Text("\(task.direction) · \(task.priority)优先级")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("任务状态", selection: Binding(
                    get: { task.status },
                    set: { updateStatus(planID: plan.id, taskID: task.id, status: $0) }
                )) {
                    ForEach(ActionPlanTaskStatus.allCases, id: \.self) { status in
                        Text(status.displayTitle).tag(status)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                .disabled(isWorking || plan.archivedAt != nil)
                .accessibilityLabel("\(task.category)任务状态")
                .accessibilityValue(task.status.displayTitle)
            }
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 7) {
                GridRow {
                    Text("创建时占比").foregroundStyle(.secondary)
                    Text(task.currentWeight).monospacedDigit()
                    Text("目标占比").foregroundStyle(.secondary)
                    Text(task.targetWeight).monospacedDigit()
                }
                GridRow {
                    Text("回到边界").foregroundStyle(.secondary)
                    Text(task.boundaryAdjustment).monospacedDigit()
                    Text("达到目标").foregroundStyle(.secondary)
                    Text(task.targetAdjustment).monospacedDigit()
                }
                GridRow {
                    Text("目标区间").foregroundStyle(.secondary)
                    Text(task.targetRange)
                        .monospacedDigit()
                        .gridCellColumns(3)
                }
            }
            .font(.callout)
            Text("金额是类别级差额，不代表买卖任何具体证券。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    private func latestReviewCard(_ review: ActionPlanReviewPresentation) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("最近复盘", systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                Spacer()
                Text(review.reviewedAt)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(review.summary)
            ForEach(review.gapTexts, id: \.self) { text in
                Text("• \(text)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private func noReviewCard(plan: ActionPlan) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("尚未记录复盘", systemImage: "clock.arrow.circlepath")
                .font(.headline)
            Text("任务状态只来自你的手动更新；当前没有复盘事实，也不会根据持仓或交易自动判定任务完成。")
                .foregroundStyle(.secondary)
            Button("立即复盘") { review(plan.id) }
                .disabled(isWorking || plan.archivedAt != nil)
        }
        .padding(16)
        .background(.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private var selectedPlan: ActionPlan? {
        guard let selection, rows.contains(where: { $0.id == selection }) else { return nil }
        let planByID = Dictionary(
            uniqueKeysWithValues: snapshot.actionPlanHistory.plans.map { ($0.id, $0) }
        )
        return planByID[selection]
    }

    private func repairSelection() {
        selection = PlansWorkspaceNavigator.reconcileSelection(
            selection,
            visibleIDs: rows.map(\.id)
        )
    }

    private func updateStatus(
        planID: UUID,
        taskID: UUID,
        status: ActionPlanTaskStatus
    ) {
        isWorking = true
        localError = nil
        Task {
            let saved = await store.updateActionPlanTaskStatus(
                planID: planID,
                taskID: taskID,
                status: status,
                at: max(Date(), snapshot.updatedAt)
            )
            await recordSave(saved)
            isWorking = false
            if !saved { localError = store.lastError?.userFacingDescription }
        }
    }

    private func review(_ planID: UUID) {
        isWorking = true
        localError = nil
        Task {
            let saved = await store.recordActionPlanReview(
                planID: planID,
                at: max(Date(), snapshot.updatedAt),
                timeZone: .current
            )
            await recordSave(saved)
            isWorking = false
            if !saved { localError = store.lastError?.userFacingDescription }
        }
    }

    private func archiveSelected() {
        guard let selection else { return }
        isWorking = true
        localError = nil
        Task {
            let saved = await store.archiveActionPlan(
                id: selection,
                at: max(Date(), snapshot.updatedAt)
            )
            await recordSave(saved)
            isWorking = false
            if !saved { localError = store.lastError?.userFacingDescription }
        }
    }

    private func recordSave(_ saved: Bool) async {
        diagnostics?.enqueueRecord(
            event: .actionPlanSaved,
            result: saved ? .succeeded : .failed,
            failure: saved ? nil : .validationFailed
        )
    }
}

private extension ActionPlanPresentationStatus {
    var systemImage: String {
        switch self {
        case .active: "circle.dotted.circle"
        case .completed: "checkmark.circle.fill"
        case .archived: "archivebox.fill"
        case .reconfirmationRequired: "arrow.triangle.2.circlepath.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .active: .blue
        case .completed: .green
        case .archived: .secondary
        case .reconfirmationRequired: .orange
        }
    }
}

private extension ActionPlanTaskStatus {
    var displayTitle: String {
        switch self {
        case .pending: "待处理"
        case .inProgress: "进行中"
        case .completed: "已完成"
        case .skipped: "已跳过"
        }
    }
}
