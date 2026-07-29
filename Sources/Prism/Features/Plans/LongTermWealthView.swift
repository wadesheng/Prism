import Charts
import SwiftUI

struct LongTermProjectionBaselineSelector:
    Sendable
{
    func compatibleBaselines(
        in history: MonthEndBaselineHistory,
        for scenario: LongTermScenarioVersion
    ) -> [MonthEndFinancialBaseline] {
        completeBaselines(
            in: history,
            reportingCurrency:
                scenario.reportingCurrency
        ).filter {
            scenario.assumptions
                .retirementDate.isAfter(
                    $0.cutoff
                )
        }
    }

    func reconciledSelection(
        _ selectedID: UUID?,
        in history: MonthEndBaselineHistory,
        for scenario: LongTermScenarioVersion
    ) -> UUID? {
        let compatible = compatibleBaselines(
            in: history,
            for: scenario
        )
        if let selectedID,
           compatible.contains(
               where: {
                   $0.id == selectedID
               }
           ) {
            return selectedID
        }
        return compatible.first {
            $0.id == scenario.baselineID
        }?.id ?? compatible.first?.id
    }

    func completeBaselines(
        in history: MonthEndBaselineHistory,
        reportingCurrency: Currency? = nil
    ) -> [MonthEndFinancialBaseline] {
        history.baselines
            .filter {
                $0.status == .complete
                    && !history.isSuperseded(
                        $0.id
                    )
                    && (
                        reportingCurrency == nil
                            || $0.reportingCurrency
                                == reportingCurrency
                    )
            }
            .sorted {
                if $0.cutoff != $1.cutoff {
                    return $0.cutoff.utcStartDate
                        > $1.cutoff.utcStartDate
                }
                if $0.version != $1.version {
                    return $0.version > $1.version
                }
                if $0.createdAt != $1.createdAt {
                    return $0.createdAt
                        > $1.createdAt
                }
                return $0.id.uuidString
                    < $1.id.uuidString
            }
    }
}

struct LongTermWealthView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let query: String
    @Binding var selection: UUID?
    let openDataCompletion: () -> Void
    let openFinancialReview: () -> Void

    @State private var editorParent:
        LongTermScenarioVersion?
    @State private var showEditor = false
    @State private var maximumContribution = "100000"
    @State private var projectionBaselineID: UUID?
    @State private var comparisonMode:
        LongTermComparisonMode = .assumptionChange
    @State private var comparisonProjectionID: UUID?
    @State private var pendingDeletion:
        LongTermDeletion?
    @State private var operationMessage: String?
    @State private var visibleScenarioLimit = 50
    @State private var showsRiskAssessment = false
    private let formatter = MoneyFormatter()
    private let scenarioPageSize = 50

    private var filteredScenarios:
        [LongTermScenarioVersion]
    {
        snapshot.longTermWealthHistory.scenarios
            .filter { scenario in
                WorkspaceSearch.matches(
                    query: query,
                    fields: [
                        scenario.name,
                        scenario.kind.displayName,
                        "版本 \(scenario.version)",
                        scenario.id.uuidString,
                        scenario.baselineID.uuidString,
                        scenario.baselineStatus.displayName,
                        scenario.createdAt.formatted(),
                        snapshot.longTermWealthHistory
                            .archivedFamilyIDs.contains(
                                scenario.familyID
                            ) ? "已归档" : "活跃",
                    ]
                )
            }
            .sorted {
                if $0.createdAt != $1.createdAt {
                    return $0.createdAt > $1.createdAt
                }
                return $0.id.uuidString
                    < $1.id.uuidString
            }
    }

    private var visibleScenarios:
        [LongTermScenarioVersion]
    {
        Array(
            filteredScenarios.prefix(
                visibleScenarioLimit
            )
        )
    }

    private var selectedScenario:
        LongTermScenarioVersion?
    {
        filteredScenarios.first {
            $0.id == selection
        }
    }

    private var hasCompleteBaseline: Bool {
        !LongTermProjectionBaselineSelector()
            .completeBaselines(
                in:
                    snapshot
                    .monthEndBaselineHistory
            ).isEmpty
    }

    var body: some View {
        HSplitView {
            scenarioList
                .frame(minWidth: 250, idealWidth: 290)
            detail
                .frame(minWidth: 520)
        }
        .onAppear(perform: repairSelection)
        .onChange(of: query) { _, _ in
            visibleScenarioLimit = scenarioPageSize
            repairSelection()
        }
        .onChange(of: snapshot.revision) { _, _ in
            repairSelection()
        }
        .onChange(of: selection) { _, _ in
            ensureSelectionVisible()
            projectionBaselineID =
                selectedScenario.flatMap(
                    defaultProjectionBaselineID
                )
            comparisonProjectionID = nil
        }
        .sheet(isPresented: $showEditor) {
            LongTermScenarioEditor(
                store: store,
                snapshot: snapshot,
                parent: editorParent
            )
        }
        .sheet(
            isPresented: $showsRiskAssessment
        ) {
            RiskProfileAssessmentView {
                profile in
                let saved = await store
                    .setRiskProfileVersion(
                        profile
                    )
                return saved
                    ? nil
                    : store.lastError?
                        .userFacingDescription
            }
        }
        .confirmationDialog(
            "确认彻底删除？",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: {
                    if !$0 { pendingDeletion = nil }
                }
            ),
            titleVisibility: .visible
        ) {
            if let pendingDeletion {
                Button(
                    pendingDeletion.buttonTitle,
                    role: .destructive
                ) {
                    performDeletion(pendingDeletion)
                }
            }
            Button("取消", role: .cancel) {
                pendingDeletion = nil
            }
        } message: {
            Text(
                "只有未被报告引用且不会造成版本断链的数据才能删除；否则操作会 fail closed。"
            )
        }
    }

    private var scenarioList: some View {
        VStack(spacing: 0) {
            HStack {
                Text("情景版本")
                    .font(.headline)
                Spacer()
                Button(
                    snapshot.analysisInputState
                        .riskProfileVersion == nil
                        ? "建立风险画像"
                        : "更新风险画像"
                ) {
                    showsRiskAssessment = true
                }
                Button {
                    editorParent = nil
                    showEditor = true
                } label: {
                    Label(
                        "新建",
                        systemImage: "plus"
                    )
                }
                .disabled(
                    !hasCompleteBaseline
                )
            }
            .padding(12)
            Divider()
            if visibleScenarios.isEmpty {
                ContentUnavailableView(
                    query.isEmpty ? "尚无长期情景" : "没有匹配情景",
                    systemImage: "chart.line.uptrend.xyaxis",
                    description: Text(
                        !hasCompleteBaseline
                            ? "先完成财务复核并冻结完整月末基线，再创建长期情景。"
                            : "创建情景时需逐项确认长期假设。"
                    )
                )
                if query.isEmpty,
                   !hasCompleteBaseline {
                    Button(
                        "开始或继续上月财务复核",
                        action:
                            openFinancialReview
                    )
                    .buttonStyle(
                        .borderedProminent
                    )
                    .padding(.bottom, 12)
                }
            } else {
                List(
                    visibleScenarios,
                    selection: $selection
                ) { scenario in
                    VStack(
                        alignment: .leading,
                        spacing: 5
                    ) {
                        HStack {
                            Text(scenario.name)
                                .font(.headline)
                                .lineLimit(1)
                            Spacer()
                            Text("v\(scenario.version)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Text(
                            "\(scenario.kind.displayName) · 基线 \(financialDateText(scenario.baselineCutoff))"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        if snapshot.longTermWealthHistory
                            .archivedFamilyIDs.contains(
                                scenario.familyID
                            ) {
                            Label(
                                "已归档",
                                systemImage: "archivebox"
                            )
                            .font(.caption)
                            .foregroundStyle(.orange)
                        }
                    }
                    .tag(scenario.id)
                }
                .listStyle(.sidebar)
                if visibleScenarios.count
                    < filteredScenarios.count {
                    Button {
                        visibleScenarioLimit = min(
                            filteredScenarios.count,
                            visibleScenarioLimit
                                + scenarioPageSize
                        )
                    } label: {
                        Text(
                            "加载更多（\(visibleScenarios.count)/\(filteredScenarios.count)）"
                        )
                            .frame(
                                maxWidth: .infinity
                            )
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let scenario = selectedScenario {
            scenarioDetail(scenario)
        } else {
            ContentUnavailableView(
                "选择一个情景版本",
                systemImage:
                    "chart.line.uptrend.xyaxis"
            )
        }
    }

    private func scenarioDetail(
        _ scenario: LongTermScenarioVersion
    ) -> some View {
        let projections = snapshot
            .longTermWealthHistory.projections.filter {
                $0.scenarioVersionID == scenario.id
            }.sorted { $0.generatedAt > $1.generatedAt }
        let latest = projections.first
        let coverage:
            LongTermFundingCoverage? =
            latest.flatMap {
                projection
                -> LongTermFundingCoverage?
                in
            guard !projection
                    .hasBlockingEvidenceGaps else {
                return nil
            }
            return snapshot.longTermWealthHistory
                .fundingCoverage.last {
                    $0.projectionID == projection.id
                }
            }
        let archived = snapshot.longTermWealthHistory
            .archivedFamilyIDs.contains(
                scenario.familyID
            )
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(scenario.name)
                            .font(.title2.bold())
                        Text(
                            "\(scenario.kind.displayName) · 冻结版本 v\(scenario.version)"
                        )
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !archived {
                        Button(
                            snapshot.longTermWealthHistory
                                .primaryScenarioVersionID
                                == scenario.id
                                ? "当前主要情景"
                                : "设为主要情景"
                        ) {
                            Task {
                                let ok = await store
                                    .selectPrimaryLongTermScenario(
                                        scenario.id
                                    )
                                operationMessage = ok
                                    ? "已设为 Dashboard 主要情景。"
                                    : "主要情景选择失败。"
                            }
                        }
                        .disabled(
                            snapshot.longTermWealthHistory
                                .primaryScenarioVersionID
                                == scenario.id
                        )
                        Button("创建新版本") {
                            editorParent = scenario
                            showEditor = true
                        }
                        Button("归档情景族") {
                            Task {
                                let ok = await store
                                    .archiveLongTermScenarioFamily(
                                        scenario.familyID
                                    )
                                operationMessage = ok
                                    ? "情景族已归档；历史结果仍可读取。"
                                    : "归档失败，请检查账本状态。"
                            }
                        }
                        Button(
                            "删除此版本",
                            role: .destructive
                        ) {
                            pendingDeletion =
                                .scenario(scenario.id)
                        }
                    }
                }

                GroupBox("来源与版本") {
                    LabeledContent(
                        "月末基线",
                        value:
                            "\(financialDateText(scenario.baselineCutoff)) · \(scenario.baselineStatus.displayName)"
                    )
                    LabeledContent(
                        "来源修订",
                        value:
                            "\(scenario.sourceLedgerRevision)"
                    )
                    LabeledContent(
                        "风险画像",
                        value:
                            riskProfileReferenceLabel(
                                scenario
                            )
                    )
                    LabeledContent(
                        "父版本",
                        value: scenario.parentVersionID?
                            .uuidString ?? "首个版本"
                    )
                    LabeledContent(
                        "结构化变化",
                        value: scenario.changedFields.isEmpty
                            ? "首版 / 无变化"
                            : scenario.changedFields.map(
                                \.displayName
                            ).joined(separator: "、")
                    )
                }

                assumptionGrid(scenario)

                GroupBox("生成与资金覆盖") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Picker(
                                "投影基线",
                                selection:
                                    $projectionBaselineID
                            ) {
                                ForEach(
                                    compatibleBaselines(
                                        for: scenario
                                    )
                                ) { baseline in
                                    Text(
                                        financialDateText(
                                            baseline.cutoff
                                        )
                                    )
                                    .tag(Optional(baseline.id))
                                }
                            }
                            .frame(width: 180)
                            Button("生成确定性投影") {
                                Task {
                                    let ok = await store
                                        .generateLongTermProjection(
                                            scenarioVersionID:
                                                scenario.id,
                                            baselineID:
                                                projectionBaselineID
                                        )
                                    operationMessage = ok
                                        ? "投影已生成并冻结。"
                                        : store.lastError?
                                            .userFacingDescription
                                            ?? "投影失败，请检查基线与假设。"
                                }
                            }
                            .disabled(
                                archived
                                    || projectionBaselineID
                                        == nil
                            )
                            TextField(
                                "月投入求解上限",
                                text: $maximumContribution
                            )
                            .frame(width: 160)
                            Button("求解所需月投入") {
                                solve(scenario)
                            }
                            .disabled(
                                archived
                                    || projectionBaselineID
                                        == nil
                                    || Decimal(
                                        string:
                                            maximumContribution
                                    ) == nil
                            )
                        }
                        if compatibleBaselines(
                            for: scenario
                        ).isEmpty {
                            Label(
                                "没有与该情景兼容的完整月末基线。请先完成财务复核并冻结完整基线。",
                                systemImage:
                                    "exclamationmark.triangle"
                            )
                            .foregroundStyle(.orange)
                            Button(
                                "开始或继续上月财务复核",
                                action:
                                    openFinancialReview
                            )
                            .buttonStyle(.bordered)
                        }
                        Text(
                            "求解目标：规划终点实际余额不低于 0；使用 Decimal 二分法和 0.01 \(scenario.reportingCurrency.isoCode) 收敛区间。"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        if let operationMessage {
                            Text(operationMessage)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if let latest {
                    if latest
                        .hasBlockingEvidenceGaps {
                        incompleteProjectionNotice(
                            latest
                        )
                    } else {
                        projectionSummary(
                            latest,
                            coverage: coverage
                        )
                        projectionChart(
                            latest,
                            scenario: scenario
                        )
                        comparisonSection(
                            current: latest,
                            scenario: scenario
                        )
                        annualTable(latest)
                    }
                    Button(
                        "删除最新投影",
                        role: .destructive
                    ) {
                        pendingDeletion =
                            .projection(latest.id)
                    }
                } else {
                    ContentUnavailableView(
                        "尚无投影结果",
                        systemImage: "chart.xyaxis.line",
                        description: Text(
                            "冻结情景后手动生成；系统不会自动外推短期现金流。"
                        )
                    )
                    .frame(minHeight: 150)
                }
            }
            .padding(20)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func incompleteProjectionNotice(
        _ projection: LongTermProjectionResult
    ) -> some View {
        GroupBox("最新投影") {
            VStack(
                alignment: .leading,
                spacing: 10
            ) {
                Label(
                    "关键证据不完整，暂不判断",
                    systemImage:
                        "exclamationmark.triangle"
                )
                .font(.headline)
                .foregroundStyle(.orange)
                Text(
                    "该投影缺少完整月末基线或换算汇率。缺失金额不会按 0 处理，因此退休金额、终点余额、最早不足年份、资金覆盖、曲线和逐年表均暂不作为可用结论。"
                )
                .foregroundStyle(.secondary)
                LabeledContent(
                    "待补证据",
                    value:
                        projection.gaps.map(
                            \.displayName
                        ).joined(separator: "、")
                )
                HStack {
                    Button("前往数据补全") {
                        openDataCompletion()
                    }
                    .buttonStyle(
                        .borderedProminent
                    )
                    Button(
                        "开始或继续上月财务复核",
                        action:
                            openFinancialReview
                    )
                    .buttonStyle(.bordered)
                    Text(
                        "补齐事实并冻结完整基线后，在上方选择新基线重新生成投影。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func assumptionGrid(
        _ scenario: LongTermScenarioVersion
    ) -> some View {
        let value = scenario.assumptions
        return GroupBox("已冻结假设（只读）") {
            Grid(
                alignment: .leading,
                horizontalSpacing: 20,
                verticalSpacing: 8
            ) {
                assumptionRow(
                    "当前 / 终点年龄",
                    "\(value.currentAge) / \(value.endAge)"
                )
                assumptionRow(
                    "退休日期",
                    financialDateText(
                        value.retirementDate
                    )
                )
                assumptionRow(
                    "退休前月投入",
                    formatter.string(
                        from: value.monthlyContribution
                    )
                )
                assumptionRow(
                    "退休后月支出",
                    formatter.string(
                        from:
                            value.retirementMonthlySpending
                    )
                )
                assumptionRow(
                    "养老金 / 长期月收入",
                    formatter.string(
                        from: value.monthlyPensionIncome
                    )
                )
                assumptionRow(
                    "年通胀",
                    percent(value.annualInflationRate)
                )
                assumptionRow(
                    "配置演化",
                    value.allocationEvolution.displayName
                )
                assumptionRow(
                    "纳入目标",
                    value.goals.isEmpty
                        ? "无"
                        : value.goals.map(\.name)
                            .joined(separator: "、")
                )
                assumptionRow(
                    "类别名义收益",
                    value.categoryReturns.map {
                        "\($0.category.displayName) \(percent($0.annualNominalRate))"
                    }.joined(separator: " · ")
                )
            }
        }
    }

    private func projectionSummary(
        _ projection: LongTermProjectionResult,
        coverage: LongTermFundingCoverage?
    ) -> some View {
        GroupBox("最新投影") {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(
                    columns: [
                        GridItem(
                            .adaptive(minimum: 180)
                        )
                    ],
                    spacing: 10
                ) {
                    metric(
                        "退休时名义净资产",
                        projection
                            .retirementNominalNetWorth
                    )
                    metric(
                        "退休时实际净资产",
                        projection.retirementRealNetWorth
                    )
                    metric(
                        "终点名义余额",
                        projection.endingNominalNetWorth
                    )
                    metric(
                        "终点实际余额",
                        projection.endingRealNetWorth
                    )
                }
                LabeledContent(
                    "最早不足年份",
                    value: projection
                        .earliestShortfallYear.map(String.init)
                        ?? "未出现"
                )
                LabeledContent(
                    "数据完整性",
                    value: projection.gaps.isEmpty
                        ? "完整"
                        : projection.gaps.map(
                            \.displayName
                        ).joined(separator: "、")
                )
                if let coverage {
                    LabeledContent(
                        "资金覆盖",
                        value:
                            fundingCoverageText(coverage)
                    )
                }
                Text(
                    "公式 \(projection.formulaVersion)。名义值按类别收益、明示现金流和配置策略逐年计算；实际值再除以累计通胀。无 Monte Carlo、税务结论、证券建议或保证。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func projectionChart(
        _ projection: LongTermProjectionResult,
        scenario: LongTermScenarioVersion
    ) -> some View {
        let axes =
            LongTermWealthChartAxisPresentation(
                yearToAge: Dictionary(
                    uniqueKeysWithValues:
                        projection.annual.map {
                            (
                                $0.calendarYear,
                                $0.age
                            )
                        }
                ),
                currency:
                    scenario.reportingCurrency
            )
        return GroupBox("财富与退休覆盖曲线") {
            VStack(alignment: .leading, spacing: 8) {
                Chart {
                    ForEach(
                        projection.annual,
                        id: \.calendarYear
                    ) { point in
                        LineMark(
                            x: .value(
                                "年份",
                                point.calendarYear
                            ),
                            y: .value(
                                "名义净资产",
                                NSDecimalNumber(
                                    decimal:
                                        point
                                            .nominalNetWorth
                                            .amount
                                ).doubleValue
                            )
                        )
                        .foregroundStyle(
                            by: .value(
                                "口径",
                                "名义"
                            )
                        )
                        LineMark(
                            x: .value(
                                "年份",
                                point.calendarYear
                            ),
                            y: .value(
                                "实际净资产",
                                NSDecimalNumber(
                                    decimal:
                                        point.realNetWorth
                                            .amount
                                ).doubleValue
                            )
                        )
                        .foregroundStyle(
                            by: .value(
                                "口径",
                                "实际购买力"
                            )
                        )
                    }
                    RuleMark(
                        x: .value(
                            "退休年份",
                            scenario.assumptions
                                .retirementDate.year
                        )
                    )
                    .foregroundStyle(.secondary)
                    .lineStyle(
                        StrokeStyle(
                            lineWidth: 1,
                            dash: [5, 4]
                        )
                    )
                }
                .frame(height: 260)
                .chartLegend(position: .bottom)
                .chartXScale(domain: axes.yearDomain)
                .chartXAxis {
                    AxisMarks(
                        values: axes.yearTicks
                    ) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let year =
                                value.as(Int.self) {
                                Text(
                                    axes
                                        .longTermChartYearLabel(
                                            year
                                        )
                                )
                                .multilineTextAlignment(
                                    .center
                                )
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(
                        position: .leading
                    ) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel {
                            if let amount =
                                value.as(Double.self) {
                                Text(
                                    axes
                                        .longTermChartAmountLabel(
                                            amount
                                        )
                                )
                            }
                        }
                    }
                }
                .accessibilityLabel(
                    "长期财富与退休覆盖曲线"
                )
                .accessibilityValue(
                    "\(LongTermWealthChartAxisPresentation.timeAxisNote)。\(axes.amountAxisNote)。\(LongTermWealthChartAxisPresentation.seriesNote)"
                )
                Text(
                    "\(LongTermWealthChartAxisPresentation.timeAxisNote)。\(axes.amountAxisNote)。\(LongTermWealthChartAxisPresentation.seriesNote)"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func annualTable(
        _ projection: LongTermProjectionResult
    ) -> some View {
        GroupBox("逐年结果") {
            VStack(spacing: 0) {
                HStack(
                    spacing:
                        LongTermWealthChartAxisPresentation
                        .annualTableColumnSpacing
                ) {
                    Text("年份 / 年龄")
                        .frame(
                            width:
                                LongTermWealthChartAxisPresentation
                                .annualTableYearColumnWidth,
                            alignment: .leading
                        )
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("名义净资产")
                        .frame(
                            width:
                                LongTermWealthChartAxisPresentation
                                .annualTableAmountColumnWidth,
                            alignment: .trailing
                        )
                    Text("实际净资产")
                        .frame(
                            width:
                                LongTermWealthChartAxisPresentation
                                .annualTableAmountColumnWidth,
                            alignment: .trailing
                        )
                    Text("现金流")
                        .frame(
                            width:
                                LongTermWealthChartAxisPresentation
                                .annualTableAmountColumnWidth,
                            alignment: .trailing
                        )
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                Divider()
                ForEach(
                    projection.annual,
                    id: \.calendarYear
                ) { point in
                    HStack(
                        spacing:
                            LongTermWealthChartAxisPresentation
                            .annualTableColumnSpacing
                    ) {
                        HStack(spacing: 4) {
                            Text(
                                verbatim:
                                    LongTermWealthChartAxisPresentation
                                    .annualTableLabel(
                                        year:
                                            point.calendarYear,
                                        age: point.age
                                    )
                            )
                            .lineLimit(1)
                            if point.simulatedRebalance {
                                Image(
                                    systemName:
                                        "arrow.triangle.2.circlepath"
                                )
                                .help("本年模拟再平衡")
                            }
                        }
                        .frame(
                            width:
                                LongTermWealthChartAxisPresentation
                                .annualTableYearColumnWidth,
                            alignment: .leading
                        )
                        Spacer(minLength: 0)
                        Text(
                            formatter.string(
                                from: point.nominalNetWorth
                            )
                        )
                        .frame(
                            width:
                                LongTermWealthChartAxisPresentation
                                .annualTableAmountColumnWidth,
                            alignment: .trailing
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                        Text(
                            formatter.string(
                                from: point.realNetWorth
                            )
                        )
                        .frame(
                            width:
                                LongTermWealthChartAxisPresentation
                                .annualTableAmountColumnWidth,
                            alignment: .trailing
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                        Text(
                            formatter.string(
                                from: netCash(point)
                            )
                        )
                        .frame(
                            width:
                                LongTermWealthChartAxisPresentation
                                .annualTableAmountColumnWidth,
                            alignment: .trailing
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                    }
                    .font(.callout.monospacedDigit())
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }

    @ViewBuilder
    private func comparisonSection(
        current: LongTermProjectionResult,
        scenario: LongTermScenarioVersion
    ) -> some View {
        let candidates = comparisonCandidates(
            current: current,
            scenario: scenario,
            mode: comparisonMode
        )
        GroupBox("版本与变化来源比较") {
            VStack(alignment: .leading, spacing: 10) {
                Picker(
                    "比较模式",
                    selection: $comparisonMode
                ) {
                    Text("固定财务基线 · 假设变化")
                        .tag(
                            LongTermComparisonMode
                                .assumptionChange
                        )
                    Text("固定情景版本 · 财务事实变化")
                        .tag(
                            LongTermComparisonMode
                                .financialFactChange
                        )
                }
                .pickerStyle(.segmented)
                Picker(
                    "对照投影",
                    selection:
                        $comparisonProjectionID
                ) {
                    Text("请选择").tag(Optional<UUID>.none)
                    ForEach(candidates) { projection in
                        Text(
                            comparisonCandidateText(
                                projection
                            )
                        )
                        .tag(Optional(projection.id))
                    }
                }
                if let comparisonProjectionID,
                   let other = candidates.first(
                       where: {
                           $0.id
                               == comparisonProjectionID
                       }
                   ),
                   let comparison = try?
                       LongTermProjectionComparisonService()
                        .compare(
                            left: other,
                            right: current,
                            mode: comparisonMode,
                            history:
                                snapshot
                                    .longTermWealthHistory,
                            baselines:
                                snapshot
                                    .monthEndBaselineHistory
                        ) {
                    LabeledContent(
                        "变化来源",
                        value: comparison.mode
                            == .assumptionChange
                            ? "假设变化"
                            : "财务事实变化"
                    )
                    LabeledContent(
                        "结构化输入变化",
                        value: comparison
                            .changedAssumptions.isEmpty
                            ? "无（固定情景）"
                            : comparison
                                .changedAssumptions.map(
                                    \.displayName
                                )
                                .joined(separator: "、")
                    )
                    LabeledContent(
                        "退休时名义 / 实际差异",
                        value:
                            "\(formatter.string(from: comparison.retirementNominalDifference)) / \(formatter.string(from: comparison.retirementRealDifference))"
                    )
                    LabeledContent(
                        "终点名义 / 实际差异",
                        value:
                            "\(formatter.string(from: comparison.endingNominalDifference)) / \(formatter.string(from: comparison.endingRealDifference))"
                    )
                    LabeledContent(
                        "最早不足变化",
                        value:
                            "\(comparison.leftShortfallYear.map(String.init) ?? "无") → \(comparison.rightShortfallYear.map(String.init) ?? "无")"
                    )
                    LabeledContent(
                        "数据完整性变化",
                        value: gapDeltaText(comparison)
                    )
                } else if candidates.isEmpty {
                    Text(
                        comparisonMode == .assumptionChange
                            ? "需要同一月末基线下的另一个情景版本投影。"
                            : "需要同一冻结情景在另一个兼容月末基线上的投影。"
                    )
                    .foregroundStyle(.secondary)
                }
                Text(
                    "比较只陈述输入与结果差值，不对市场、计划执行或用户行为归因。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .onChange(of: comparisonMode) { _, _ in
            comparisonProjectionID = nil
        }
    }

    private func compatibleBaselines(
        for scenario: LongTermScenarioVersion
    ) -> [MonthEndFinancialBaseline] {
        LongTermProjectionBaselineSelector()
            .compatibleBaselines(
                in:
                    snapshot
                    .monthEndBaselineHistory,
                for: scenario
            )
    }

    private func defaultProjectionBaselineID(
        for scenario: LongTermScenarioVersion
    ) -> UUID? {
        LongTermProjectionBaselineSelector()
            .reconciledSelection(
                nil,
                in:
                    snapshot
                    .monthEndBaselineHistory,
                for: scenario
            )
    }

    private func comparisonCandidates(
        current: LongTermProjectionResult,
        scenario: LongTermScenarioVersion,
        mode: LongTermComparisonMode
    ) -> [LongTermProjectionResult] {
        let scenariosByID = Dictionary(
            uniqueKeysWithValues:
                snapshot.longTermWealthHistory.scenarios
                    .map { ($0.id, $0) }
        )
        return snapshot.longTermWealthHistory
            .projections.filter { candidate in
                guard candidate.id != current.id else {
                    return false
                }
                switch mode {
                case .assumptionChange:
                    return candidate.baselineID
                        == current.baselineID
                        && scenariosByID[
                            candidate
                                .scenarioVersionID
                        ]?.familyID == scenario.familyID
                        && candidate.scenarioVersionID
                            != current
                                .scenarioVersionID
                case .financialFactChange:
                    return candidate
                        .scenarioVersionID
                            == current.scenarioVersionID
                        && candidate.baselineID
                            != current.baselineID
                }
            }.sorted { $0.generatedAt > $1.generatedAt }
    }

    private func comparisonCandidateText(
        _ projection: LongTermProjectionResult
    ) -> String {
        let scenario = snapshot.longTermWealthHistory
            .scenarios.first {
                $0.id == projection.scenarioVersionID
            }
        return "\(scenario?.name ?? "历史情景") v\(scenario?.version ?? 0) · \(financialDateText(projection.baselineCutoff)) · \(projection.generatedAt.formatted(date: .abbreviated, time: .shortened))"
    }

    private func gapDeltaText(
        _ comparison: LongTermProjectionComparison
    ) -> String {
        let added = comparison.addedGaps
            .map(\.displayName)
            .joined(separator: "、")
        let removed = comparison.removedGaps
            .map(\.displayName)
            .joined(separator: "、")
        return "+ \(added.isEmpty ? "无" : added) / − \(removed.isEmpty ? "无" : removed)"
    }

    private func metric(
        _ title: String,
        _ value: Money
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(formatter.string(from: value))
                .font(.headline.monospacedDigit())
        }
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .padding(10)
        .background(
            .quaternary.opacity(0.4),
            in: RoundedRectangle(cornerRadius: 10)
        )
    }

    private func assumptionRow(
        _ label: String,
        _ value: String
    ) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
            Text(value)
                .textSelection(.enabled)
        }
    }

    private func solve(
        _ scenario: LongTermScenarioVersion
    ) {
        guard let amount = Decimal(
            string: maximumContribution
        ),
        let maximum = try? Money(
            amount,
            currency: scenario.reportingCurrency
        ),
        let tolerance = try? Money(
            0.01,
            currency: scenario.reportingCurrency
        ) else {
            operationMessage = "请输入有效的非负月投入上限。"
            return
        }
        Task {
            let ok = await store
                .solveLongTermFundingCoverage(
                    scenarioVersionID: scenario.id,
                    baselineID:
                        projectionBaselineID,
                    maximumMonthlyContribution:
                        maximum,
                    tolerance: tolerance
                )
            operationMessage = ok
                ? "资金覆盖求解已保存。"
                : store.lastError?
                    .userFacingDescription
                    ?? "求解失败或证据不足。"
        }
    }

    private func performDeletion(
        _ deletion: LongTermDeletion
    ) {
        pendingDeletion = nil
        Task {
            let ok: Bool
            switch deletion {
            case .scenario(let id):
                ok = await store
                    .deleteLongTermScenario(id)
            case .projection(let id):
                ok = await store
                    .deleteLongTermProjection(id)
            }
            operationMessage = ok
                ? "数据已彻底删除。"
                : "删除被拒绝：仍有报告、投影、子版本或主要情景引用。"
        }
    }

    private func repairSelection() {
        let ids = Set(filteredScenarios.map(\.id))
        if let selection, ids.contains(selection) {
            ensureSelectionVisible()
            projectionBaselineID =
                filteredScenarios.first {
                    $0.id == selection
                }.flatMap { scenario in
                    LongTermProjectionBaselineSelector()
                        .reconciledSelection(
                            projectionBaselineID,
                            in:
                                snapshot
                                .monthEndBaselineHistory,
                            for: scenario
                        )
                }
            return
        }
        selection = filteredScenarios.first?.id
        projectionBaselineID =
            filteredScenarios.first.flatMap(
                defaultProjectionBaselineID
            )
    }

    private func ensureSelectionVisible() {
        guard let selection,
              let index = filteredScenarios
                .firstIndex(where: {
                    $0.id == selection
                }),
              index >= visibleScenarioLimit else {
            return
        }
        visibleScenarioLimit = min(
            filteredScenarios.count,
            ((index / scenarioPageSize) + 1)
                * scenarioPageSize
        )
    }

    private func netCash(
        _ point: LongTermAnnualProjection
    ) -> Money {
        let amount = point.annualContribution.amount
            + point.annualPensionIncome.amount
            - point.annualRetirementSpending.amount
            - point.annualGoalSpending.amount
        return try! Money(
            amount,
            currency: point.nominalNetWorth.currency
        )
    }

    private func fundingCoverageText(
        _ coverage: LongTermFundingCoverage
    ) -> String {
        switch coverage.status {
        case .alreadySatisfied:
            return "当前计划已覆盖终点"
        case .solved:
            guard let lower =
                    coverage.requiredMonthlyLowerBound,
                  let upper =
                    coverage.requiredMonthlyUpperBound else {
                return "区间不可用"
            }
            return "\(formatter.string(from: lower)) – \(formatter.string(from: upper)) / 月"
        case .unreachable:
            return "给定上限内无解"
        case .nonMonotonic:
            return "结果非单调，未发布区间"
        case .incompleteEvidence:
            return "关键基线证据不完整"
        }
    }

    private func percent(_ value: Decimal) -> String {
        "\(NSDecimalNumber(decimal: value * 100).stringValue)%"
    }

    private func riskProfileReferenceLabel(
        _ scenario: LongTermScenarioVersion
    ) -> String {
        guard let riskProfileVersionID =
                scenario.riskProfileVersionID else {
            return "创建时未引用"
        }
        guard let profile =
                snapshot.analysisInputState
                .riskProfileVersion,
              profile.id == riskProfileVersionID else {
            return "历史版本 \(riskProfileVersionID.uuidString)"
        }
        return "版本 \(profile.id.uuidString) · \(profile.effectiveAt.formatted(date: .abbreviated, time: .omitted))"
    }
}

private enum LongTermDeletion {
    case scenario(UUID)
    case projection(UUID)

    var buttonTitle: String {
        switch self {
        case .scenario: "删除情景版本"
        case .projection: "删除投影及其求解结果"
        }
    }
}

private struct LongTermScenarioEditor: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let parent: LongTermScenarioVersion?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var kind: LongTermScenarioKind
    @State private var baselineID: UUID?
    @State private var currentAge: Int
    @State private var endAge: Int
    @State private var retirementDate: Date
    @State private var monthlyContribution: String
    @State private var contributionGrowth: String
    @State private var retirementSpending: String
    @State private var spendingGrowth: String
    @State private var pensionIncome: String
    @State private var pensionGrowth: String
    @State private var inflation: String
    @State private var returnInputs:
        [AssetCategory: String]
    @State private var allocationKind:
        LongTermAllocationEvolutionKind
    @State private var rebalanceInterval: Int
    @State private var selectedGoalIDs: Set<UUID>
    @State private var errorText: String?
    @State private var saving = false

    init(
        store: AppStore,
        snapshot: LedgerSnapshot,
        parent: LongTermScenarioVersion?
    ) {
        self.store = store
        self.snapshot = snapshot
        self.parent = parent
        let value = parent?.assumptions
        _name = State(
            initialValue: parent?.name ?? ""
        )
        _kind = State(
            initialValue: parent?.kind ?? .baseline
        )
        let completeBaselines =
            LongTermProjectionBaselineSelector()
                .completeBaselines(
                    in:
                        snapshot
                        .monthEndBaselineHistory,
                    reportingCurrency:
                        parent?
                        .reportingCurrency
                )
        let parentBaselineID =
            parent.flatMap { parent in
                completeBaselines.first {
                    $0.id == parent.baselineID
                }?.id
            }
        _baselineID = State(
            initialValue: parentBaselineID
                ?? completeBaselines
                    .first?.id
        )
        _currentAge = State(
            initialValue: value?.currentAge ?? 40
        )
        _endAge = State(
            initialValue: value?.endAge ?? 90
        )
        _retirementDate = State(
            initialValue: value?.retirementDate.utcStartDate
                ?? Calendar.current.date(
                    byAdding: .year,
                    value: 20,
                    to: Date()
                )!
        )
        _monthlyContribution = State(
            initialValue: value.map {
                Self.decimal(
                    $0.monthlyContribution.amount
                )
            } ?? "0"
        )
        _contributionGrowth = State(
            initialValue: value.map {
                Self.percentInput(
                    $0.contributionAnnualGrowthRate
                )
            } ?? "0"
        )
        _retirementSpending = State(
            initialValue: value.map {
                Self.decimal(
                    $0.retirementMonthlySpending.amount
                )
            } ?? "0"
        )
        _spendingGrowth = State(
            initialValue: value.map {
                Self.percentInput(
                    $0.spendingAnnualGrowthRate
                )
            } ?? "0"
        )
        _pensionIncome = State(
            initialValue: value.map {
                Self.decimal(
                    $0.monthlyPensionIncome.amount
                )
            } ?? "0"
        )
        _pensionGrowth = State(
            initialValue: value.map {
                Self.percentInput(
                    $0.pensionAnnualGrowthRate
                )
            } ?? "0"
        )
        _inflation = State(
            initialValue: value.map {
                Self.percentInput(
                    $0.annualInflationRate
                )
            } ?? ""
        )
        _returnInputs = State(
            initialValue: Dictionary(
                uniqueKeysWithValues:
                    value?.categoryReturns.map {
                        (
                            $0.category,
                            Self.percentInput(
                                $0.annualNominalRate
                            )
                        )
                    } ?? []
            )
        )
        _allocationKind = State(
            initialValue: value?
                .allocationEvolution.kind
                ?? .naturalDrift
        )
        _rebalanceInterval = State(
            initialValue: value?
                .allocationEvolution
                .rebalanceIntervalYears ?? 1
        )
        _selectedGoalIDs = State(
            initialValue: Set(
                value?.goals.map(\.goalID) ?? []
            )
        )
    }

    private var baseline:
        MonthEndFinancialBaseline?
    {
        snapshot.monthEndBaselineHistory.baselines
            .first { $0.id == baselineID }
    }

    private var completeBaselines:
        [MonthEndFinancialBaseline]
    {
        LongTermProjectionBaselineSelector()
            .completeBaselines(
                in:
                    snapshot
                    .monthEndBaselineHistory,
                reportingCurrency:
                    parent?
                    .reportingCurrency
            )
    }

    private var categories: [AssetCategory] {
        guard let baseline else { return [] }
        return Array(
            Set(baseline.assets.map {
                $0.asset.category
            })
        ).sorted { $0.rawValue < $1.rawValue }
    }

    private var eligibleGoals: [FinancialGoal] {
        snapshot.analysisInputState.goals.filter {
            !$0.isArchived
                && $0.kind != .retirement
                && $0.targetAmount.currency
                    == baseline?.reportingCurrency
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("版本与来源") {
                    TextField("情景名称", text: $name)
                    Picker("情景类型", selection: $kind) {
                        ForEach(
                            LongTermScenarioKind.allCases,
                            id: \.self
                        ) {
                            Text($0.displayName).tag($0)
                        }
                    }
                    Picker(
                        "月末财务基线",
                        selection: $baselineID
                    ) {
                        ForEach(
                            completeBaselines
                        ) { item in
                            Text(
                                "\(financialDateText(item.cutoff)) · \(item.status.displayName)"
                            )
                            .tag(Optional(item.id))
                        }
                    }
                    if let baseline {
                        Text(
                            "覆盖 \(NSDecimalNumber(decimal: baseline.coverage.coverageRatio * 100).stringValue)% · 完整。长期投影只接受已完成复核并冻结的完整基线。"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                Section("时间边界") {
                    Stepper(
                        "当前年龄 \(currentAge)",
                        value: $currentAge,
                        in: 18...100
                    )
                    DatePicker(
                        "退休日期",
                        selection: $retirementDate,
                        displayedComponents: .date
                    )
                    Stepper(
                        "规划终点年龄 \(endAge)",
                        value: $endAge,
                        in: 19...120
                    )
                }
                Section("明示现金流") {
                    input(
                        "退休前月度投入",
                        text: $monthlyContribution
                    )
                    input(
                        "投入年增长率（%）",
                        text: $contributionGrowth
                    )
                    input(
                        "退休后月度支出",
                        text: $retirementSpending
                    )
                    input(
                        "支出年变化率（%）",
                        text: $spendingGrowth
                    )
                    input(
                        "养老金 / 长期月收入",
                        text: $pensionIncome
                    )
                    input(
                        "收入年变化率（%）",
                        text: $pensionGrowth
                    )
                    input(
                        "独立年通胀率（%）",
                        text: $inflation
                    )
                    Text(
                        "短期 CashFlow Profile、90 天现金预测和历史收益仅作参考，不会自动填入这里。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Section("按资产类别的未来名义收益") {
                    ForEach(categories, id: \.self) {
                        category in
                        TextField(
                            "\(category.displayName)（%）",
                            text: Binding(
                                get: {
                                    returnInputs[
                                        category,
                                        default: ""
                                    ]
                                },
                                set: {
                                    returnInputs[category] = $0
                                }
                            )
                        )
                    }
                    Text(
                        "每个基线资产类别都必须由你明确填写；Prism 不提供隐藏默认、历史收益外推或市场预测。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Section("配置演化") {
                    Picker(
                        "策略",
                        selection: $allocationKind
                    ) {
                        Text("自然漂移")
                            .tag(
                                LongTermAllocationEvolutionKind
                                    .naturalDrift
                            )
                        Text("按现有策略定期模拟再平衡")
                            .tag(
                                LongTermAllocationEvolutionKind
                                    .periodicRebalancing
                            )
                    }
                    if allocationKind
                        == .periodicRebalancing {
                        if snapshot.analysisInputState
                            .allocationPolicy == nil {
                            Label(
                                "缺少兼容 Allocation Policy；请改用自然漂移或先在分析输入中补充策略。",
                                systemImage:
                                    "exclamationmark.triangle"
                            )
                            .foregroundStyle(.orange)
                        } else {
                            Stepper(
                                "每 \(rebalanceInterval) 年模拟一次",
                                value: $rebalanceInterval,
                                in: 1...10
                            )
                        }
                    }
                    Text(
                        "该选择只影响模拟，不修改真实配置策略、资产、交易或行动计划。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Section("逐项纳入 Financial Goal") {
                    if eligibleGoals.isEmpty {
                        Text("没有可纳入的活跃非退休目标。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(eligibleGoals, id: \.id) {
                        goal in
                        Toggle(
                            "\(goal.name) · 未准备缺口",
                            isOn: Binding(
                                get: {
                                    selectedGoalIDs.contains(
                                        goal.id
                                    )
                                },
                                set: { selected in
                                    if selected {
                                        selectedGoalIDs.insert(
                                            goal.id
                                        )
                                    } else {
                                        selectedGoalIDs.remove(
                                            goal.id
                                        )
                                    }
                                }
                            )
                        )
                    }
                    Text(
                        "退休目标只定义边界，不会作为第二笔支出；已选目标以冻结的未准备缺口一次性进入。"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if let errorText {
                    Section {
                        Label(
                            errorText,
                            systemImage:
                                "exclamationmark.triangle"
                        )
                        .foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(
                parent == nil
                    ? "创建长期情景"
                    : "从 v\(parent!.version) 创建新版本"
            )
            .toolbar {
                ToolbarItem(
                    placement: .cancellationAction
                ) {
                    Button("取消", action: dismiss.callAsFunction)
                }
                ToolbarItem(
                    placement: .confirmationAction
                ) {
                    Button("确认并冻结") {
                        save()
                    }
                    .disabled(saving)
                }
            }
        }
        .frame(minWidth: 680, minHeight: 720)
        .onChange(of: baselineID) { _, _ in
            let allowed = Set(categories)
            returnInputs = returnInputs.filter {
                allowed.contains($0.key)
            }
            selectedGoalIDs = selectedGoalIDs
                .intersection(
                    Set(eligibleGoals.map(\.id))
                )
        }
    }

    private func input(
        _ title: String,
        text: Binding<String>
    ) -> some View {
        TextField(title, text: text)
    }

    private func save() {
        do {
            guard let baseline else {
                throw LongTermWealthError
                    .invalidBaseline
            }
            let currency = baseline.reportingCurrency
            let assumptions = try
                LongTermScenarioAssumptions(
                    currentAge: currentAge,
                    retirementDate:
                        financialDate(
                            retirementDate
                        ),
                    endAge: endAge,
                    monthlyContribution: money(
                        monthlyContribution,
                        currency: currency
                    ),
                    contributionAnnualGrowthRate:
                        rate(contributionGrowth),
                    retirementMonthlySpending: money(
                        retirementSpending,
                        currency: currency
                    ),
                    spendingAnnualGrowthRate:
                        rate(spendingGrowth),
                    monthlyPensionIncome: money(
                        pensionIncome,
                        currency: currency
                    ),
                    pensionAnnualGrowthRate:
                        rate(pensionGrowth),
                    categoryReturns:
                        try categories.map {
                            category in
                            guard let input =
                                    returnInputs[category],
                                  !input.isEmpty else {
                                throw LongTermWealthError
                                    .invalidReturns
                            }
                            return try
                                LongTermCategoryReturn(
                                    category: category,
                                    annualNominalRate:
                                        rate(input)
                                )
                        },
                    annualInflationRate:
                        rate(inflation),
                    allocationEvolution:
                        try allocation(),
                    goals: try eligibleGoals
                        .filter {
                            selectedGoalIDs.contains($0.id)
                        }.map {
                            try LongTermGoalAssumption(
                                goal: $0,
                                fundingMode: .lumpSum
                            )
                        }
                )
            let changed = changedFields(
                assumptions: assumptions,
                baselineID: baseline.id
            )
            saving = true
            Task {
                let ok = await store.freezeLongTermScenario(
                    name: name,
                    kind: kind,
                    baselineID: baseline.id,
                    assumptions: assumptions,
                    parentVersionID: parent?.id,
                    changedFields: changed
                )
                saving = false
                if ok {
                    dismiss()
                } else {
                    errorText =
                        store.lastError?
                        .userFacingDescription
                        ?? "冻结失败；请检查来源基线、日期、类别收益和版本关系。"
                }
            }
        } catch {
            errorText =
                "输入无效：金额须非负，百分比和年龄须在允许范围，退休日期必须晚于基线，且每个类别收益都需明确填写。"
        }
    }

    private func allocation()
        throws -> LongTermAllocationEvolution
    {
        switch allocationKind {
        case .naturalDrift:
            return try LongTermAllocationEvolution(
                kind: .naturalDrift
            )
        case .periodicRebalancing:
            guard let policy = snapshot
                .analysisInputState.allocationPolicy else {
                throw LongTermWealthError
                    .invalidAllocationStrategy
            }
            return try LongTermAllocationEvolution(
                kind: .periodicRebalancing,
                allocationPolicy: policy,
                rebalanceIntervalYears:
                    rebalanceInterval
            )
        }
    }

    private func changedFields(
        assumptions: LongTermScenarioAssumptions,
        baselineID: UUID
    ) -> [LongTermScenarioChangeField] {
        guard let parent else { return [] }
        var fields: [LongTermScenarioChangeField] = []
        if parent.name != normalizedLedgerName(name) {
            fields.append(.name)
        }
        if parent.baselineID != baselineID {
            fields.append(.baseline)
        }
        let old = parent.assumptions
        if old.currentAge != assumptions.currentAge
            || old.endAge != assumptions.endAge
            || old.retirementDate
                != assumptions.retirementDate {
            fields.append(.retirementBoundary)
        }
        if old.monthlyContribution
                != assumptions.monthlyContribution
            || old.contributionAnnualGrowthRate
                != assumptions
                    .contributionAnnualGrowthRate {
            fields.append(.contribution)
        }
        if old.retirementMonthlySpending
                != assumptions.retirementMonthlySpending
            || old.spendingAnnualGrowthRate
                != assumptions.spendingAnnualGrowthRate {
            fields.append(.retirementSpending)
        }
        if old.monthlyPensionIncome
                != assumptions.monthlyPensionIncome
            || old.pensionAnnualGrowthRate
                != assumptions.pensionAnnualGrowthRate {
            fields.append(.pensionIncome)
        }
        if old.categoryReturns
            != assumptions.categoryReturns {
            fields.append(.categoryReturns)
        }
        if old.annualInflationRate
            != assumptions.annualInflationRate {
            fields.append(.inflation)
        }
        if old.allocationEvolution
            != assumptions.allocationEvolution {
            fields.append(.allocationEvolution)
        }
        if old.goals != assumptions.goals {
            fields.append(.goals)
        }
        return fields
    }

    private func money(
        _ input: String,
        currency: Currency
    ) throws -> Money {
        guard let value = Decimal(string: input) else {
            throw LongTermWealthError.invalidMoney
        }
        return try Money(value, currency: currency)
    }

    private func rate(_ input: String) throws -> Decimal {
        guard let value = Decimal(string: input),
              !value.isNaN else {
            throw LongTermWealthError.invalidRate
        }
        return value / 100
    }

    private func financialDate(
        _ date: Date
    ) throws -> FinancialDate {
        let components = Calendar.current
            .dateComponents(
                [.year, .month, .day],
                from: date
            )
        guard let year = components.year,
              let month = components.month,
              let day = components.day else {
            throw LongTermWealthError.invalidDate
        }
        return try FinancialDate(
            year: year,
            month: month,
            day: day
        )
    }

    private static func decimal(
        _ value: Decimal
    ) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    private static func percentInput(
        _ value: Decimal
    ) -> String {
        decimal(value * 100)
    }
}

private func financialDateText(
    _ value: FinancialDate
) -> String {
    String(
        format: "%04d-%02d-%02d",
        value.year,
        value.month,
        value.day
    )
}

private extension LongTermScenarioKind {
    var displayName: String {
        switch self {
        case .conservative: "保守"
        case .baseline: "基准"
        case .optimistic: "积极"
        }
    }
}

private extension MonthEndBaselineStatus {
    var displayName: String {
        switch self {
        case .complete: "完整"
        case .incomplete: "不完整"
        }
    }
}

private extension LongTermAllocationEvolution {
    var displayName: String {
        switch kind {
        case .naturalDrift:
            "自然漂移"
        case .periodicRebalancing:
            "每 \(rebalanceIntervalYears ?? 0) 年模拟再平衡"
        }
    }
}

private extension LongTermScenarioChangeField {
    var displayName: String {
        switch self {
        case .name: "名称"
        case .baseline: "财务基线"
        case .retirementBoundary: "退休边界"
        case .contribution: "持续投入"
        case .retirementSpending: "退休支出"
        case .pensionIncome: "养老金 / 长期收入"
        case .categoryReturns: "类别收益"
        case .inflation: "通胀"
        case .allocationEvolution: "配置演化"
        case .goals: "财务目标"
        }
    }
}

private extension LongTermProjectionGap {
    var displayName: String {
        switch self {
        case .baselineIncomplete: "基线覆盖不完整"
        case .baselineStale: "基线已过期"
        case .unconvertedBaselineFacts:
            "存在未换算事实"
        case .staticLiabilityAssumption:
            "负债按静态余额处理"
        }
    }
}
