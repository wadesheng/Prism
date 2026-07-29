import SwiftUI

struct PlansWorkspaceView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let diagnostics: LocalDiagnosticsController?
    let session: WorkspaceSession
    @State private var showCashEvents = false
    @State private var selectedCashEventID: UUID?

    private var presentation: PlansWorkspacePresentation {
        PlansWorkspacePresenter().present(
            ledger: snapshot,
            referenceDate: referenceDate,
            displayTimeZone: .current
        )
    }

    private var modeBinding: Binding<PlansWorkspaceMode> {
        Binding(
            get: { session.plansMode },
            set: { session.selectPlansMode($0) }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            workspaceHeader
            if let context = session.returnContext {
                targetBanner(context)
            }
            Divider()

            switch session.plansMode {
            case .cash:
                CashSafetyPlanningView(
                    store: store,
                    snapshot: snapshot,
                    referenceDate: referenceDate,
                    openCashEvents: {
                        selectedCashEventID = nil
                        showCashEvents = true
                    },
                    openFinancialReview:
                        openPreviousMonthFinancialReview,
                    openAssetValuation: {
                        session.drillDown(
                            to:
                                .assetValuation($0)
                        )
                    }
                )
            case .goals:
                FinancialGoalsView(
                    store: store,
                    goals: presentation.goals,
                    query: session.plansQuery(for: .goals),
                    selection: Binding(
                        get: { session.selectedPlansItemID(for: .goals) },
                        set: { session.selectPlansItem(id: $0, in: .goals) }
                    )
                )
            case .actions:
                ActionPlansView(
                    store: store,
                    snapshot: snapshot,
                    referenceDate: referenceDate,
                    diagnostics: diagnostics,
                    query: session.plansQuery(for: .actions),
                    selection: Binding(
                        get: { session.selectedPlansItemID(for: .actions) },
                        set: { session.selectPlansItem(id: $0, in: .actions) }
                    ),
                    openDeterministicAnalysis: {
                        session.selectSection(.analysis)
                    }
                )
            case .wealth:
                LongTermWealthView(
                    store: store,
                    snapshot: snapshot,
                    query:
                        session.plansQuery(
                            for: .wealth
                        ),
                    selection: Binding(
                        get: {
                            session.selectedPlansItemID(
                                for: .wealth
                            )
                        },
                        set: {
                            session.selectPlansItem(
                                id: $0,
                                in: .wealth
                            )
                        }
                    ),
                    openDataCompletion: {
                        session
                            .drillDownToDataCompletionCenter()
                    },
                    openFinancialReview:
                        openPreviousMonthFinancialReview
                )
            }
        }
        .navigationTitle("计划")
        .toolbar {
            ToolbarItem {
                Button {
                    showCashEvents = true
                } label: {
                    Label(
                        "现金事项",
                        systemImage: "calendar.badge.plus"
                    )
                }
            }
        }
        .onAppear { applyPendingTarget() }
        .onChange(of: session.pendingTarget) { _, _ in applyPendingTarget() }
        .onChange(of: snapshot.revision) { _, _ in applyPendingTarget() }
        .sheet(isPresented: $showCashEvents) {
            ExpectedCashEventsView(
                store: store,
                snapshot: snapshot,
                initialSelectedEventID: selectedCashEventID
            )
        }
    }

    private var workspaceHeader: some View {
        VStack(alignment: .leading, spacing: 18) {
            PrismPageHeader(
                "计划",
                subtitle: "用确定性投影、明确假设和手动状态安排下一步。"
            ) {
                Picker("计划工作区", selection: modeBinding) {
                    ForEach(PlansWorkspaceMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 480)
            }

            HStack(alignment: .top, spacing: 0) {
                Button {
                    session.selectPlansMode(.goals)
                } label: {
                    PrismMetric(
                        "当前目标",
                        value: "\(presentation.activeGoalCount)",
                        detail: "未归档财务目标"
                    )
                }
                .buttonStyle(.plain)
                Divider().padding(.horizontal, 20)
                Button {
                    session.selectPlansMode(.goals)
                } label: {
                    PrismMetric(
                        "已识别风险",
                        value:
                            "\(presentation.goalRiskCoverage.knownRiskCount)",
                        detail: riskCoverageText,
                        color:
                            presentation.goalRiskCoverage.knownRiskCount > 0
                            ? .orange : .green
                    )
                }
                .buttonStyle(.plain)
                Divider().padding(.horizontal, 20)
                if let milestone = presentation.nearestMilestone {
                    Button {
                        openTarget(milestone.target)
                    } label: {
                        PrismMetric(
                            "最近里程碑",
                            value: milestone.timing.displayText,
                            detail: "\(milestone.kind.title) · \(milestone.title)",
                            color: milestone.timing.isOverdue ? .red : .primary
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    PrismMetric(
                        "最近里程碑",
                        value: "—",
                        detail: "暂无待推进里程碑"
                    )
                }
                Divider().padding(.horizontal, 20)
                if let progress = presentation.actionProgress {
                    PrismMetric(
                        "行动计划进度",
                        value:
                            "\(progress.handledTaskCount)/\(progress.totalTaskCount)",
                        detail: actionProgressText(progress)
                    )
                } else {
                    PrismMetric(
                        "行动计划进度",
                        value: "—",
                        detail: "暂无当前计划"
                    )
                }
            }
        }
        .padding(.horizontal, PrismTheme.pagePadding)
        .padding(.top, 22)
        .padding(.bottom, 18)
    }

    private var riskCoverageText: String {
        let coverage = presentation.goalRiskCoverage
        var parts = ["已评估 \(coverage.assessedCount)/\(presentation.activeGoalCount)"]
        if coverage.needsPlanCount > 0 {
            parts.append("\(coverage.needsPlanCount) 个待规划")
        }
        if coverage.unavailableCount > 0 {
            parts.append("\(coverage.unavailableCount) 个暂不可判断")
        }
        return parts.joined(separator: " · ")
    }

    private func actionProgressText(
        _ progress: PlanActionProgressPresentation
    ) -> String {
        var text = "\(progress.currentPlanCount) 个当前计划 · 项目已处理"
        if progress.reconfirmationRequiredCount > 0 {
            text += " · \(progress.reconfirmationRequiredCount) 个需重新确认"
        }
        return text
    }

    private func applyPendingTarget() {
        guard let target = session.pendingTarget,
              target.section == .plans else { return }
        guard openTarget(target) else { return }
        _ = session.consumePendingTarget(for: .plans)
    }

    private func openPreviousMonthFinancialReview() {
        if let period =
            CashSafetyReviewPeriodResolver()
                .previousClosedMonth(
                    before: referenceDate,
                    timeZone: .current
                ) {
            session.drillDownToFinancialReview(
                period: period
            )
        } else {
            session.selectSection(.reminders)
        }
    }

    @discardableResult
    private func openTarget(_ target: WorkspaceTarget) -> Bool {
        switch target {
        case .cashSafety:
            session.selectPlansMode(.cash)
            return true
        case .longTermPlanning:
            session.selectPlansMode(.wealth)
            return true
        case let .cashOccurrence(id):
            guard let occurrence = snapshot
                .expectedCashOccurrenceHistory.occurrences.first(
                    where: { $0.id == id }
                ) else {
                return false
            }
            selectedCashEventID = occurrence.eventID
            showCashEvents = true
            return true
        case let .longTermScenario(id):
            session.selectPlansMode(.wealth)
            session.selectPlansItem(
                id: id,
                in: .wealth
            )
            return true
        case let .longTermProjection(id):
            guard let projection = snapshot
                .longTermWealthHistory.projections.first(
                    where: { $0.id == id }
                ) else {
                return false
            }
            session.selectPlansMode(.wealth)
            session.selectPlansItem(
                id: projection.scenarioVersionID,
                in: .wealth
            )
            return true
        default:
            break
        }
        let actionRows = ActionPlanPresenter().listRows(
            history: snapshot.actionPlanHistory,
            ledger: snapshot,
            referenceDate: referenceDate,
            timeZone: .current
        )
        guard let targetMode = target.plansMode,
              let resolution = PlansWorkspaceNavigator.resolve(
                target: target,
                currentQuery: session.plansQuery(for: targetMode),
                goalItems: PlansWorkspaceNavigator.goalItems(from: presentation),
                actionPlanItems: PlansWorkspaceNavigator.actionPlanItems(
                    rows: actionRows,
                    plans: snapshot.actionPlanHistory.plans
                )
              ) else { return false }
        session.selectPlansMode(resolution.mode)
        session.updatePlansQuery(resolution.query, for: resolution.mode)
        session.selectPlansItem(id: resolution.selectedID, in: resolution.mode)
        return true
    }

    private func targetBanner(_ context: WorkspaceReturnContext) -> some View {
        HStack(spacing: 10) {
            Label("已定位到计划工作区中的对应项目", systemImage: "scope")
                .font(.callout)
            Spacer(minLength: 8)
            Button {
                _ = session.returnToSource()
            } label: {
                Label("返回\(context.section.title)", systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background(.bar)
    }
}

private struct PlansSummaryCard: View {
    let title: String
    let value: String
    let detail: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.medium))
                .foregroundStyle(tint)
                .lineLimit(1)
            Text(value)
                .font(.title3.bold())
                .monospacedDigit()
                .lineLimit(1)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .topLeading)
        .padding(13)
        .analysisSurface()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private extension PlanMilestoneKind {
    var title: String {
        switch self {
        case .financialGoal: "目标日期"
        case .actionPlanReview: "计划复盘"
        case .actionPlanTarget: "计划目标日"
        }
    }

    var systemImage: String {
        switch self {
        case .financialGoal: "target"
        case .actionPlanReview: "clock.arrow.circlepath"
        case .actionPlanTarget: "calendar.badge.checkmark"
        }
    }
}
