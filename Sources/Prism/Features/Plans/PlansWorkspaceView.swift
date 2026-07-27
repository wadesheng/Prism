import SwiftUI

struct PlansWorkspaceView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let diagnostics: LocalDiagnosticsController?
    let session: WorkspaceSession
    @State private var showCashEvents = false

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
                    )
                )
            }
        }
        .navigationTitle("计划")
        .onAppear { applyPendingTarget() }
        .onChange(of: session.pendingTarget) { _, _ in applyPendingTarget() }
        .onChange(of: snapshot.revision) { _, _ in applyPendingTarget() }
        .sheet(isPresented: $showCashEvents) {
            ExpectedCashEventsView(
                store: store,
                snapshot: snapshot
            )
        }
    }

    private var workspaceHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("计划工作区")
                        .font(.title2.bold())
                    Text("用本地目标投影与手动计划状态安排下一步。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Picker("计划工作区", selection: modeBinding) {
                    ForEach(PlansWorkspaceMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 420)
                Button {
                    showCashEvents = true
                } label: {
                    Label(
                        "现金事项",
                        systemImage:
                            "calendar.badge.plus"
                    )
                }
                .buttonStyle(.borderedProminent)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150, maximum: 320), spacing: 12)],
                spacing: 12
            ) {
                Button { session.selectPlansMode(.goals) } label: {
                    PlansSummaryCard(
                        title: "当前目标",
                        value: "\(presentation.activeGoalCount)",
                        detail: "未归档财务目标",
                        systemImage: "target",
                        tint: .blue
                    )
                }
                .buttonStyle(.plain)
                .help("打开财务目标")
                Button { session.selectPlansMode(.goals) } label: {
                    PlansSummaryCard(
                        title: "已识别风险",
                        value: "\(presentation.goalRiskCoverage.knownRiskCount)",
                        detail: riskCoverageText,
                        systemImage: "exclamationmark.triangle",
                        tint: presentation.goalRiskCoverage.knownRiskCount > 0 ? .orange : .green
                    )
                }
                .buttonStyle(.plain)
                .help("查看目标风险")
                if let milestone = presentation.nearestMilestone {
                    Button {
                        openTarget(milestone.target)
                    } label: {
                        PlansSummaryCard(
                            title: "最近里程碑",
                            value: milestone.timing.displayText,
                            detail: "\(milestone.kind.title) · \(milestone.title)",
                            systemImage: milestone.kind.systemImage,
                            tint: milestone.timing.isOverdue ? .red : .purple
                        )
                    }
                    .buttonStyle(.plain)
                    .help("打开 \(milestone.title)")
                } else {
                    PlansSummaryCard(
                        title: "最近里程碑",
                        value: "—",
                        detail: "暂无待推进里程碑",
                        systemImage: "calendar.badge.checkmark",
                        tint: .secondary
                    )
                }
                if let progress = presentation.actionProgress {
                    Button { session.selectPlansMode(.actions) } label: {
                        PlansSummaryCard(
                            title: "行动计划进度",
                            value: "\(progress.handledTaskCount)/\(progress.totalTaskCount)",
                            detail: actionProgressText(progress),
                            systemImage: "checklist",
                            tint: .indigo
                        )
                    }
                    .buttonStyle(.plain)
                    .help("打开行动计划")
                } else {
                    Button { session.selectPlansMode(.actions) } label: {
                        PlansSummaryCard(
                            title: "行动计划进度",
                            value: "—",
                            detail: "暂无当前计划，不显示虚构的 0%",
                            systemImage: "checklist",
                            tint: .secondary
                        )
                    }
                    .buttonStyle(.plain)
                    .help("打开行动计划")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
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

    @discardableResult
    private func openTarget(_ target: WorkspaceTarget) -> Bool {
        switch target {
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
