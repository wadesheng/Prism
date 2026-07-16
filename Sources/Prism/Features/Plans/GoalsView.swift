import SwiftUI

struct FinancialGoalsView: View {
    let store: AppStore
    let goals: [PlanGoalPresentation]
    let query: String
    @Binding var selection: UUID?

    @State private var showEditor = false
    private let formatter = MoneyFormatter()

    private var visibleGoals: [PlanGoalPresentation] {
        goals.filter { item in
            WorkspaceSearch.matches(
                query: query,
                fields: PlansWorkspaceNavigator.goalSearchFields(for: item)
            )
        }
    }

    private var visibleGoalIDs: [UUID] {
        visibleGoals.map(\.id)
    }

    var body: some View {
        Group {
            if goals.isEmpty {
                ContentUnavailableView {
                    Label("还没有财务目标", systemImage: "target")
                } description: {
                    Text("添加目标金额、日期、优先级和月度投入计划，计划页会据此生成本地确定性判断。")
                } actions: {
                    Button("添加财务目标") { showEditor = true }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleGoals.isEmpty {
                ContentUnavailableView(
                    "没有匹配的财务目标",
                    systemImage: "magnifyingglass",
                    description: Text("请尝试目标名称、类型、优先级或风险状态。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    goalList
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
        .onChange(of: visibleGoalIDs) { _, _ in repairSelection() }
        .sheet(isPresented: $showEditor) {
            AnalysisInputEditor(store: store, initialSection: .goals)
        }
    }

    private var goalList: some View {
        List(selection: $selection) {
            Section("财务目标") {
                ForEach(visibleGoals) { goal in
                    HStack(spacing: 10) {
                        Image(systemName: goal.assessment.systemImage)
                            .foregroundStyle(goal.assessment.color)
                            .frame(width: 17)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(goal.name)
                                .lineLimit(1)
                            Text(
                                "\(goal.priority.plansTitle)优先级 · " +
                                "已准备 \(goal.preparationProgress.formatted(.percent.precision(.fractionLength(0))))"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                    }
                    .tag(goal.id)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        "\(goal.name)，\(goal.assessment.title)，" +
                        "\(goal.priority.plansTitle)优先级，" +
                        "已准备 \(goal.preparationProgress.formatted(.percent))"
                    )
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder private var detailPane: some View {
        if let goal = selectedGoal {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    goalHeader(goal)
                    preparationCard(goal)

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 175), spacing: 12)],
                        spacing: 12
                    ) {
                        GoalFactCard(
                            title: "优先级",
                            value: goal.priority.plansTitle,
                            detail: "用于呈现，不改变引擎公式",
                            systemImage: "flag"
                        )
                        GoalFactCard(
                            title: "目标日期",
                            value: goal.targetDate.plansDisplayText,
                            detail: goal.targetTiming.displayText,
                            systemImage: "calendar"
                        )
                        GoalFactCard(
                            title: "目标类型",
                            value: goal.kind.displayName,
                            detail: "来自目标原始设置",
                            systemImage: "tag"
                        )
                        GoalFactCard(
                            title: "月度投入计划",
                            value: goal.hasFundingPlan ? "已设置" : "未设置",
                            detail: goal.hasFundingPlan ? "参与本地目标投影" : "可在目标管理中补充",
                            systemImage: "calendar.badge.plus"
                        )
                    }

                    assessmentCard(goal)
                    fundingFacts(goal)
                }
                .padding(22)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        } else {
            ContentUnavailableView("选择一个财务目标", systemImage: "sidebar.left")
        }
    }

    private func goalHeader(_ goal: PlanGoalPresentation) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(goal.name)
                    .font(.largeTitle.bold())
                Label(goal.assessment.title, systemImage: goal.assessment.systemImage)
                    .foregroundStyle(goal.assessment.color)
            }
            Spacer()
            Button {
                showEditor = true
            } label: {
                Label("管理目标", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private func preparationCard(_ goal: PlanGoalPresentation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("准备进度", systemImage: "chart.bar.fill")
                    .font(.headline)
                Spacer()
                Text(goal.preparationProgress.formatted(.percent.precision(.fractionLength(1))))
                    .font(.title3.bold())
                    .monospacedDigit()
            }
            ProgressView(value: goal.preparationProgress)
                .tint(goal.assessment.color)
                .accessibilityLabel("目标准备进度")
                .accessibilityValue(
                    goal.preparationProgress.formatted(.percent.precision(.fractionLength(1)))
                )
            HStack {
                LabeledContent("已准备", value: formatter.string(from: goal.preparedAmount))
                Spacer()
                LabeledContent("目标", value: formatter.string(from: goal.targetAmount))
            }
            .font(.callout)
        }
        .padding(16)
        .analysisSurface()
    }

    private func assessmentCard(_ goal: PlanGoalPresentation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("风险依据", systemImage: goal.assessment.systemImage)
                    .font(.headline)
                    .foregroundStyle(goal.assessment.color)
                Spacer()
                Text(goal.assessment.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(goal.assessment.color)
            }
            Text(goal.assessment.explanation)
            Divider()
            Text("判断来自本地目标投影引擎；不假设投资增长，也不把未设置计划或不可计算误报为零风险。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if goal.assessment == .needsPlan {
                Button("设置月度投入计划") { showEditor = true }
            }
        }
        .padding(16)
        .background(
            goal.assessment.color.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    private func fundingFacts(_ goal: PlanGoalPresentation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("资金准备事实", systemImage: "banknote")
                .font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 8) {
                GridRow {
                    Text("资金缺口").foregroundStyle(.secondary)
                    Text(goal.fundingGap.map(formatter.string) ?? "暂不可计算")
                        .monospacedDigit()
                }
                GridRow {
                    Text("建议月投入").foregroundStyle(.secondary)
                    Text(goal.suggestedMonthlyContribution.map(formatter.string) ?? "暂不可计算")
                        .monospacedDigit()
                }
            }
            .font(.callout)
            Text("建议月投入是无增长假设下的确定性金额，不代表任何具体证券交易。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    }

    private var selectedGoal: PlanGoalPresentation? {
        guard let selection else { return nil }
        return visibleGoals.first { $0.id == selection }
    }

    private func repairSelection() {
        guard let selection, visibleGoalIDs.contains(selection) else {
            self.selection = visibleGoalIDs.first
            return
        }
    }
}

private struct GoalFactCard: View {
    let title: String
    let value: String
    let detail: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .lineLimit(1)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
        .padding(14)
        .analysisSurface()
        .accessibilityElement(children: .combine)
    }
}

private extension PlanGoalAssessment {
    var systemImage: String {
        switch self {
        case .alreadyFunded, .onTrack: "checkmark.circle.fill"
        case .withinAcceptableDelay, .needsPlan, .unavailable:
            "exclamationmark.triangle.fill"
        case .offTrack, .stalled, .overdue: "exclamationmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .alreadyFunded, .onTrack: .green
        case .withinAcceptableDelay, .needsPlan, .unavailable: .orange
        case .offTrack, .stalled, .overdue: .red
        }
    }
}

private extension FinancialDate {
    var plansDisplayText: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}
