import SwiftUI

struct FinancialGoalsView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let query: String

    @State private var showEditor = false
    @State private var goals: [GoalAnalysisPresentation] = []
    @State private var errorText: String?
    @State private var isLoading = true
    private let formatter = MoneyFormatter()

    private var visibleGoals: [GoalAnalysisPresentation] {
        let sourceByID = Dictionary(
            uniqueKeysWithValues: snapshot.analysisInputState.goals.map { ($0.id, $0) }
        )
        return goals.filter { item in
            WorkspaceSearch.matches(
                query: query,
                fields: GoalWorkspaceSearch.fields(
                    item: item,
                    source: sourceByID[item.id]
                )
            )
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("财务目标")
                            .font(.largeTitle.bold())
                        Text("目标缺口和建议月投入来自本地确定性引擎。")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        showEditor = true
                    } label: {
                        Label("管理目标", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderedProminent)
                }

                if isLoading {
                    ProgressView("正在分析目标…")
                        .frame(maxWidth: .infinity, minHeight: 280)
                } else if let errorText {
                    ContentUnavailableView(
                        "无法生成目标分析",
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorText)
                    )
                    .frame(minHeight: 280)
                } else if goals.isEmpty {
                    ContentUnavailableView(
                        "还没有财务目标",
                        systemImage: "target",
                        description: Text("添加目标金额、日期、优先级和月度投入计划。")
                    )
                    .frame(minHeight: 280)
                } else if visibleGoals.isEmpty {
                    ContentUnavailableView(
                        "没有匹配的财务目标",
                        systemImage: "magnifyingglass",
                        description: Text("请尝试其他关键词。")
                    )
                    .frame(minHeight: 280)
                } else {
                    ForEach(visibleGoals) { goal in
                        goalCard(goal)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 920, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("计划")
        .sheet(isPresented: $showEditor) {
            AnalysisInputEditor(store: store, initialSection: .goals)
        }
        .task(id: GoalViewTaskID(revision: snapshot.revision, date: referenceDate)) {
            isLoading = true
            let ledger = snapshot
            let date = referenceDate
            let activeGoalIDs = Set(
                ledger.analysisInputState.goals.lazy.filter { !$0.isArchived }.map(\.id)
            )
            let result = await Task.detached(priority: .userInitiated) {
                do {
                    let report = try AnalysisPipeline().run(
                        ledger: ledger,
                        referenceDate: date,
                        staleAfterDays: 30,
                        evidence: .empty
                    )
                    return GoalViewComputation.success(
                        AnalysisPresenter().present(report).goals.filter {
                            activeGoalIDs.contains($0.id)
                        }
                    )
                } catch {
                    return GoalViewComputation.failure
                }
            }.value
            guard !Task.isCancelled else { return }
            switch result {
            case let .success(items):
                goals = items
                errorText = nil
                isLoading = false
            case .failure:
                goals = []
                errorText = "当前账本不满足安全计算条件。"
                isLoading = false
            }
        }
    }

    private func goalCard(_ item: GoalAnalysisPresentation) -> some View {
        let source = snapshot.analysisInputState.goals.first { $0.id == item.id }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.title3.weight(.semibold))
                    if let source {
                        Label(
                            GoalWorkspaceSearch.kindLabel(for: source),
                            systemImage: "tag"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Text("目标日期 \(item.targetDate.displayText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Label(item.statusTitle, systemImage: item.severity.symbolName)
                    .foregroundStyle(item.severity.color)
            }
            if let source {
                let progress = min((try? source.progressRatio()) ?? .zero, Decimal(1))
                ProgressView(value: NSDecimalNumber(decimal: progress).doubleValue)
                    .tint(item.severity.color)
                    .accessibilityLabel("目标进度")
                    .accessibilityValue(
                        progress.formatted(.percent.precision(.fractionLength(1)))
                    )
                HStack {
                    LabeledContent(
                        "已准备",
                        value: formatter.string(from: source.preparedAmount)
                    )
                    Spacer()
                    LabeledContent(
                        "目标",
                        value: formatter.string(from: source.targetAmount)
                    )
                }
                .font(.callout)
            }
            HStack(spacing: 24) {
                if let gap = item.fundingGap {
                    LabeledContent("资金缺口", value: formatter.string(from: gap))
                }
                if let contribution = item.suggestedMonthlyContribution {
                    LabeledContent(
                        "建议月投入",
                        value: formatter.string(from: contribution)
                    )
                }
            }
            .font(.callout)
            Text(item.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .analysisSurface()
    }
}

enum GoalWorkspaceSearch {
    static func kindLabel(for goal: FinancialGoal) -> String {
        goal.kind.displayName
    }

    static func fields(
        item: GoalAnalysisPresentation,
        source: FinancialGoal?
    ) -> [String] {
        [
            item.name,
            source.map(kindLabel),
            item.statusTitle,
            item.explanation,
        ].compactMap { $0 }
    }
}

private struct GoalViewTaskID: Hashable {
    let revision: Int
    let date: Date
}

private enum GoalViewComputation: Sendable {
    case success([GoalAnalysisPresentation])
    case failure
}

private extension FinancialDate {
    var displayText: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}
