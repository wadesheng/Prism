import Charts
import SwiftUI

struct AnalysisView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let query: String
    let diagnostics: LocalDiagnosticsController?
    let advisorController: AdvisorAnalysisController?
    let advisorFailureMessage: String?
    let isPreparingAdvisor: Bool
    let retryAdvisor: () async -> Void

    @State private var evidence = AnalysisEvidenceInput.empty
    @State private var evidenceRevision = 0
    @State private var report: DeterministicAnalysisReport?
    @State private var errorText: String?
    @State private var showInputEditor = false
    @State private var showStressEditor = false
    @State private var showActionPlanConfirmation = false
    @State private var advisorProposal: ActionPlanProposal?
    @State private var isGeneratingCashForecast = false

    private let moneyFormatter = MoneyFormatter()

    var body: some View {
        Group {
            if let report {
                reportContent(report)
            } else if let errorText {
                ContentUnavailableView(
                    "无法生成分析",
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorText)
                )
            } else {
                ProgressView("正在生成本地分析…")
            }
        }
        .navigationTitle("分析")
        .toolbar {
            ToolbarItem {
                Button {
                    showInputEditor = true
                } label: {
                    Label("编辑分析输入", systemImage: "slider.horizontal.3")
                }
                .help("编辑现金流、交易记录和类别配置区间")
            }
        }
        .sheet(isPresented: $showInputEditor) {
            AnalysisInputEditor(store: store, initialSection: .cashFlow)
        }
        .sheet(isPresented: $showStressEditor) {
            StressScenarioEditor(
                snapshot: snapshot,
                referenceDate: referenceDate
            ) { input in
                applyStressInput(input)
                showStressEditor = false
            }
        }
        .sheet(isPresented: $showActionPlanConfirmation) {
            if let proposal = advisorProposal ?? actionPlanProposal {
                ActionPlanConfirmationView(
                    store: store,
                    proposal: proposal,
                    referenceDate: proposal.generatedAt,
                    diagnostics: diagnostics
                )
            } else {
                ContentUnavailableView(
                    "提案已失效",
                    systemImage: "arrow.clockwise",
                    description: Text("账本已变化，请关闭后重新生成分析。")
                )
                .frame(minWidth: 520, minHeight: 360)
            }
        }
        .onChange(of: showActionPlanConfirmation) { _, isPresented in
            if !isPresented { advisorProposal = nil }
        }
        .task(
            id: AnalysisViewTaskID(
                revision: snapshot.revision,
                referenceDate: referenceDate,
                evidenceRevision: evidenceRevision
            )
        ) {
            await recompute()
        }
        .onChange(of: snapshot.revision) { _, _ in
            clearExternalEvidence()
        }
        .onChange(of: referenceDate) { _, _ in
            clearExternalEvidence()
        }
    }

    private func reportContent(_ report: DeterministicAnalysisReport) -> some View {
        let presentation = AnalysisPresenter().present(report)
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(report: report, presentation: presentation)
                AdvisorAnalysisCard(
                    controller: advisorController,
                    initializationFailureMessage: advisorFailureMessage,
                    isPreparing: isPreparingAdvisor,
                    ledgerSnapshot: snapshot,
                    historySearchText: query,
                    retryInitialization: retryAdvisor,
                    openDeterministicProposal: { proposal in
                        advisorProposal = proposal
                        showActionPlanConfirmation = true
                    }
                )

                Text("财务健康")
                    .font(.title3.weight(.semibold))
                if presentation.healthMetrics.isEmpty {
                    unavailableBlock(
                        "财务健康暂不可用",
                        detail: "请先在分析输入中完善现金流。"
                    )
                } else {
                    VStack(spacing: 0) {
                        ForEach(
                            Array(presentation.healthMetrics.enumerated()),
                            id: \.element.id
                        ) { index, metric in
                            HealthMetricView(metric: metric)
                            if index
                                < presentation.healthMetrics.count - 1 {
                                Divider()
                            }
                        }
                    }
                    .background(
                        Color(nsColor: .controlBackgroundColor).opacity(0.35),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(.quaternary, lineWidth: 1)
                    }
                }

                ReturnsAndRiskView(presentation: presentation.returnsAndRisk)
                profitLossSection(presentation.profitLoss)
                allocationSection(presentation)
                StressScenarioView(presentation: presentation.stress) {
                    showStressEditor = true
                }
                cashSafetySection
                longTermWealthSection
                completenessSection(presentation.completeness)
            }
            .padding(24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func header(
        report: DeterministicAnalysisReport,
        presentation: AnalysisPresentation
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            PrismPageHeader(
                "分析",
                subtitle:
                    "分析期间与结论共同显示，所有判断都可追溯到本地证据。"
            ) {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(report.snapshot.reportingCurrency.isoCode)
                        .font(.headline.monospaced())
                    Text(report.formulaVersion)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                Image(
                    systemName: presentation.status.severity.symbolName
                )
                .font(.title2)
                .foregroundStyle(presentation.status.severity.color)
                VStack(alignment: .leading, spacing: 5) {
                    Text(presentation.status.title)
                        .font(.title2.weight(.semibold))
                    Text(presentation.status.detail)
                        .foregroundStyle(.secondary)
                    Text(
                        "账本修订 \(report.snapshot.ledgerRevision) · "
                            + "分析日 \(report.snapshot.referenceDate.formatted(date: .abbreviated, time: .shortened))"
                    )
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                }
                Spacer()
            }
        }
    }

    private func profitLossSection(
        _ values: [ProfitLossAnalysisPresentation]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("逐资产盈亏", systemImage: "plusminus.circle")
                .font(.title3.weight(.semibold))
            if values.isEmpty {
                unavailableBlock(
                    "盈亏暂不可用",
                    detail: "补充成本基础或完整交易历史后可计算。"
                )
            } else {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
                    GridRow {
                        Text("资产").foregroundStyle(.secondary)
                        Text("已实现").foregroundStyle(.secondary)
                        Text("未实现").foregroundStyle(.secondary)
                        Text("合计").foregroundStyle(.secondary)
                    }
                    Divider().gridCellColumns(4)
                    ForEach(values) { item in
                        GridRow {
                            Text(item.assetName).lineLimit(1)
                            metricText(item.realized)
                            metricText(item.unrealized)
                            metricText(item.total)
                        }
                    }
                }
                .font(.callout)
            }
        }
        .padding(18)
        .analysisSurface()
    }

    private func allocationSection(_ presentation: AnalysisPresentation) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("集中度与配置偏差", systemImage: "chart.pie")
                    .font(.title3.weight(.semibold))
                Spacer()
                if actionPlanProposal != nil {
                    Button {
                        showActionPlanConfirmation = true
                    } label: {
                        Label("创建行动计划", systemImage: "checklist")
                    }
                    .buttonStyle(.borderedProminent)
                    .help("根据当前类别配置偏差创建手动复核计划")
                }
            }
            if presentation.concentration.isEmpty {
                unavailableBlock("集中度暂不可用", detail: "请先补齐当前估值与换算汇率。")
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 28) {
                        allocationChart(presentation.concentration)
                            .frame(width: 260)
                        allocationInsights(presentation)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        allocationChart(presentation.concentration)
                        allocationInsights(presentation)
                    }
                }
            }
        }
        .padding(18)
        .analysisSurface()
    }

    private var actionPlanProposal: ActionPlanProposal? {
        guard let proposal = try? ActionPlanProposalBuilder(timeZone: .current).build(
            ledger: snapshot,
            referenceDate: referenceDate
        ), !snapshot.actionPlanHistory.plans.contains(where: {
            $0.proposalFingerprint == proposal.fingerprint
        }) else { return nil }
        return proposal
    }

    private func completenessSection(
        _ groups: [AnalysisCompletenessPresentation]
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("数据完整性", systemImage: "checkmark.shield")
                .font(.title3.weight(.semibold))
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 310), spacing: 12)],
                alignment: .leading,
                spacing: 12
            ) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text(group.title)
                                .font(.headline)
                            Spacer()
                            Label(
                                group.isComplete ? "已完整" : "缺少 \(group.missingItems.count) 项",
                                systemImage: group.isComplete
                                    ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(group.isComplete ? .green : .orange)
                        }
                        Text(group.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(group.missingItems) { gap in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "circle.dashed")
                                    .foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(gap.title).font(.callout.weight(.medium))
                                    Text(gap.explanation)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                    .padding(13)
                    .background(
                        .quaternary.opacity(0.45),
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                }
            }
        }
        .padding(18)
        .analysisSurface()
    }

    private func unavailableBlock(_ title: String, detail: String) -> some View {
        ContentUnavailableView(
            title,
            systemImage: "chart.bar.xaxis.ascending.badge.clock",
            description: Text(detail)
        )
        .frame(maxWidth: .infinity, minHeight: 120)
    }

    private var cashSafetySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(
                    "未来 90 天现金安全",
                    systemImage: "chart.line.uptrend.xyaxis"
                )
                .font(.title3.weight(.semibold))
                Spacer()
                Button {
                    generateCashForecast()
                } label: {
                    if isGeneratingCashForecast {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label(
                            "生成预测",
                            systemImage: "arrow.clockwise"
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isGeneratingCashForecast)
            }
            if let forecast = snapshot
                .cashSafetyForecastHistory.forecasts.last {
                LazyVGrid(
                    columns: [
                        GridItem(
                            .adaptive(minimum: 190),
                            spacing: 10
                        )
                    ],
                    spacing: 10
                ) {
                    cashForecastMetric(
                        title: "90 天最低余额",
                        value: cashRange(
                            lower:
                                forecast.minimumLowerBalance,
                            upper:
                                forecast.minimumUpperBalance
                        ),
                        detail:
                            financialDateText(
                                forecast.minimumBalanceDate
                            )
                    )
                    cashForecastMetric(
                        title: "最早资金缺口",
                        value: forecast
                            .earliestShortfallDate.map(
                                financialDateText
                            ) ?? "区间下界未低于 0",
                        detail:
                            "恰好为 0 不判定为资金缺口"
                    )
                    cashForecastMetric(
                        title: "证据",
                        value:
                            "\(forecast.eventVersionIDs.count) 个事项版本",
                        detail: forecast.baselineID.map {
                            "月末基线 \($0.uuidString.prefix(8))"
                        } ?? "缺少可用月末基线"
                    )
                    cashForecastMetric(
                        title: "输入版本",
                        value:
                            "账本修订 \(forecast.sourceLedgerRevision)",
                        detail:
                            "\(financialDateText(forecast.analysisDate)) · 90 天"
                    )
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text("公式与边界")
                        .font(.headline)
                    Text(
                        "可立即使用的高流动现金 + 明示流入 − 明示流出。保守下界采用最小流入与最大流出，上界采用最大流入与最小流出。"
                    )
                    Text(
                        "不推断工资、日常消费、市场收益或重复事项；不创建交易、转账或自动调仓。"
                    )
                    .foregroundStyle(.secondary)
                    Text(forecast.formulaVersion)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
                if forecast.unassignedOccurrenceCount > 0 {
                    Label(
                        "\(forecast.unassignedOccurrenceCount) 个未关联账户的事项，净影响区间 \(cashRange(lower: forecast.unassignedNetLowerAmount, upper: forecast.unassignedNetUpperAmount))；系统不会任意分派。",
                        systemImage:
                            "tray.and.arrow.down"
                    )
                    .foregroundStyle(.secondary)
                }
                if !forecast.accountForecasts.isEmpty {
                    VStack(
                        alignment: .leading,
                        spacing: 8
                    ) {
                        Text("逐账户资金位置")
                            .font(.headline)
                        ForEach(
                            forecast.accountForecasts,
                            id:
                                \AccountCashSafetyForecast
                                    .accountID
                        ) {
                            (
                                accountForecast:
                                    AccountCashSafetyForecast
                            ) in
                            HStack {
                                Text(
                                    snapshot.accounts.first {
                                        $0.id
                                            == accountForecast
                                                .accountID
                                    }?.name ?? "历史账户"
                                )
                                Spacer()
                                Text(
                                    cashRange(
                                        lower:
                                            accountForecast
                                                .minimumLowerBalance,
                                        upper:
                                            accountForecast
                                                .minimumUpperBalance
                                    )
                                )
                                .monospacedDigit()
                                Text(
                                    accountForecast
                                        .earliestShortfallDate
                                        .map {
                                            "不足 \($0.year)-\($0.month)-\($0.day)"
                                        } ?? "未见不足"
                                )
                                .foregroundStyle(
                                    accountForecast
                                        .earliestShortfallDate
                                        == nil
                                        ? Color.secondary
                                        : Color.orange
                                )
                            }
                            .font(.callout)
                        }
                        Text(
                            "逐账户不足只表示资金位置需要复核，不等同于总体资金不足，也不会触发自动转账。"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                if !forecast.gaps.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("数据缺口")
                            .font(.headline)
                        ForEach(
                            Array(
                                forecast.gaps.enumerated()
                            ),
                            id: \.offset
                        ) { _, gap in
                            Label(
                                cashForecastGapText(gap),
                                systemImage:
                                    "exclamationmark.triangle"
                            )
                            .font(.callout)
                            .foregroundStyle(.orange)
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "尚未生成现金安全预测",
                    systemImage:
                        "calendar.badge.exclamationmark",
                    description: Text(
                        "先在“计划”记录未来 90 天的一次性或周期现金事项，再基于当前可用现金生成确定性区间。"
                    )
                )
                .frame(
                    maxWidth: .infinity,
                    minHeight: 130
                )
            }
        }
        .padding(18)
        .analysisSurface()
    }

    private func cashForecastMetric(
        title: String,
        value: String,
        detail: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .monospacedDigit()
            Text(detail)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(
            maxWidth: .infinity,
            minHeight: 72,
            alignment: .topLeading
        )
        .padding(12)
        .background(
            .quaternary.opacity(0.45),
            in: RoundedRectangle(cornerRadius: 10)
        )
    }

    private func generateCashForecast() {
        let calendar =
            BusinessDateValidator.utcGregorianCalendar()
        guard let components =
                BusinessDateValidator.supportedComponents(
                    for: referenceDate,
                    calendar: calendar
                ),
              let date = try? FinancialDate(
                  year: components.year,
                  month: components.month,
                  day: components.day
              ) else {
            return
        }
        isGeneratingCashForecast = true
        Task { @MainActor in
            _ = await CashSafetyForecastCommand(
                store: store
            ).run(
                analysisDate: date,
                reportingCurrency:
                    snapshot.reportingCurrency,
                at: referenceDate
            )
            isGeneratingCashForecast = false
        }
    }

    private func cashRange(
        lower: Money,
        upper: Money
    ) -> String {
        if lower == upper {
            return moneyFormatter.string(from: lower)
        }
        return "\(moneyFormatter.string(from: lower)) – \(moneyFormatter.string(from: upper))"
    }

    private func financialDateText(
        _ date: FinancialDate
    ) -> String {
        String(
            format: "%04d-%02d-%02d",
            date.year,
            date.month,
            date.day
        )
    }

    private func cashForecastGapText(
        _ gap: CashSafetyForecastGap
    ) -> String {
        switch gap {
        case .missingMonthEndBaseline:
            "缺少最近月末财务基线"
        case .incompleteMonthEndBaseline:
            "最近月末基线不完整"
        case .staleMonthEndBaseline:
            "最近月末基线已超过 45 天"
        case .missingCashValuation(let assetID):
            "现金资产 \(assetID.uuidString.prefix(8)) 缺少估值"
        case .staleCashEvidence(let assetID):
            "现金资产 \(assetID.uuidString.prefix(8)) 的证据已超过 45 天"
        case .missingExchangeRate(_, let currency):
            "无法将可用现金 \(currency.rawValue) 换算为报告币种"
        case .missingEventExchangeRate(_, let currency):
            "无法将现金事项 \(currency.rawValue) 换算为报告币种"
        }
    }

    private var longTermWealthSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(
                "长期财富与退休覆盖",
                systemImage: "chart.xyaxis.line"
            )
            .font(.title3.weight(.semibold))
            if let projection = snapshot
                .longTermWealthHistory.projections.last,
               let scenario = snapshot
                .longTermWealthHistory.scenarios.first(
                    where: {
                        $0.id
                            == projection.scenarioVersionID
                    }
               ) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            "\(scenario.name) · v\(scenario.version)"
                        )
                        .font(.headline)
                        Text(
                            "来源月末基线 \(financialDateText(projection.baselineCutoff)) · \(projection.baselineStatus == .complete ? "完整" : "不完整")"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(projection.formulaVersion)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                }
                LazyVGrid(
                    columns: [
                        GridItem(
                            .adaptive(minimum: 190),
                            spacing: 10
                        )
                    ],
                    spacing: 10
                ) {
                    cashForecastMetric(
                        title: "退休时名义净资产",
                        value: moneyFormatter.string(
                            from: projection
                                .retirementNominalNetWorth
                        ),
                        detail: "未扣除未建模税费"
                    )
                    cashForecastMetric(
                        title: "退休时实际购买力",
                        value: moneyFormatter.string(
                            from: projection
                                .retirementRealNetWorth
                        ),
                        detail: "按用户明示通胀折算"
                    )
                    cashForecastMetric(
                        title: "最早资金不足",
                        value: projection
                            .earliestShortfallYear
                            .map(String.init)
                            ?? "未出现",
                        detail: "终点年龄 \(scenario.assumptions.endAge)"
                    )
                    cashForecastMetric(
                        title: "终点实际余额",
                        value: moneyFormatter.string(
                            from: projection
                                .endingRealNetWorth
                        ),
                        detail:
                            "名义 \(moneyFormatter.string(from: projection.endingNominalNetWorth))"
                    )
                }
                Chart(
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
                                decimal: point
                                    .nominalNetWorth.amount
                            ).doubleValue
                        )
                    )
                    .foregroundStyle(by: .value(
                        "口径",
                        "名义"
                    ))
                    LineMark(
                        x: .value(
                            "年份",
                            point.calendarYear
                        ),
                        y: .value(
                            "实际净资产",
                            NSDecimalNumber(
                                decimal:
                                    point.realNetWorth.amount
                            ).doubleValue
                        )
                    )
                    .foregroundStyle(by: .value(
                        "口径",
                        "实际购买力"
                    ))
                }
                .frame(height: 250)
                .chartLegend(position: .bottom)
                VStack(alignment: .leading, spacing: 8) {
                    Text("逐年现金流与类别构成")
                        .font(.headline)
                    ForEach(
                        projection.annual,
                        id: \.calendarYear
                    ) { point in
                        HStack(alignment: .firstTextBaseline) {
                            Text(
                                "\(point.calendarYear) · \(point.age) 岁"
                            )
                            .frame(width: 105, alignment: .leading)
                            Text(
                                "投入 \(moneyFormatter.string(from: point.annualContribution))"
                            )
                            Text(
                                "收入 \(moneyFormatter.string(from: point.annualPensionIncome))"
                            )
                            Text(
                                "支出 \(moneyFormatter.string(from: point.annualRetirementSpending))"
                            )
                            Text(
                                "目标 \(moneyFormatter.string(from: point.annualGoalSpending))"
                            )
                            Spacer()
                            if point.simulatedRebalance {
                                Label(
                                    "模拟再平衡",
                                    systemImage:
                                        "arrow.triangle.2.circlepath"
                                )
                            }
                        }
                        .font(.caption)
                        Text(
                            point.categoryBalances
                                .sorted {
                                    $0.key.rawValue
                                        < $1.key.rawValue
                                }.map {
                                    "\($0.key.displayName) \(moneyFormatter.string(from: $0.value))"
                                }.joined(separator: " · ")
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 7) {
                    Text("全部冻结假设与限制")
                        .font(.headline)
                    Text(
                        "当前 \(scenario.assumptions.currentAge) 岁；\(financialDateText(scenario.assumptions.retirementDate)) 退休；规划到 \(scenario.assumptions.endAge) 岁。月投入 \(moneyFormatter.string(from: scenario.assumptions.monthlyContribution))，退休月支出 \(moneyFormatter.string(from: scenario.assumptions.retirementMonthlySpending))，养老金/长期月收入 \(moneyFormatter.string(from: scenario.assumptions.monthlyPensionIncome))。"
                    )
                    Text(
                        "类别名义收益：\(longTermReturnText(scenario))；通胀 \(NSDecimalNumber(decimal: scenario.assumptions.annualInflationRate * 100).stringValue)%；配置策略 \(scenario.assumptions.allocationEvolution.kind == .naturalDrift ? "自然漂移" : "定期模拟再平衡")。"
                    )
                    Text(
                        "Data Completeness：\(longTermGapText(projection))。结果不包含 Monte Carlo 成功率、财务自由分数、税务结果、保证性结论或证券建议。"
                    )
                    .foregroundStyle(.secondary)
                }
                .font(.callout)
            } else {
                ContentUnavailableView(
                    "尚无长期财富投影",
                    systemImage: "chart.xyaxis.line",
                    description: Text(
                        "前往“计划 → 长期财富”，选择月末基线并逐项确认长期假设。"
                    )
                )
                .frame(
                    maxWidth: .infinity,
                    minHeight: 130
                )
            }
        }
        .padding(18)
        .analysisSurface()
    }

    private func longTermReturnText(
        _ scenario: LongTermScenarioVersion
    ) -> String {
        scenario.assumptions.categoryReturns.map {
            "\($0.category.displayName) \(NSDecimalNumber(decimal: $0.annualNominalRate * 100).stringValue)%"
        }.joined(separator: " · ")
    }

    private func longTermGapText(
        _ projection: LongTermProjectionResult
    ) -> String {
        projection.gaps.isEmpty
            ? "完整"
            : projection.gaps.map(\.rawValue)
                .joined(separator: "、")
    }

    private func metricText(_ display: AnalysisMetricDisplay) -> some View {
        Text(display.text)
            .monospacedDigit()
            .foregroundStyle(display.isAvailable ? .primary : .secondary)
            .lineLimit(2)
    }

    private func concentrationColor(for category: AssetCategory) -> Color {
        let palette: [Color] = [.blue, .mint, .orange, .purple, .pink, .cyan, .green, .indigo]
        let index = category.rawValue.utf8.reduce(0) { ($0 + Int($1)) % palette.count }
        return palette[index]
    }

    private func concentrationAccessibility(
        _ points: [AssetAllocationPointPresentation]
    ) -> String {
        points.map {
            "\($0.label) \($0.value.formatted(.percent.precision(.fractionLength(1))))"
        }.joined(separator: "，")
    }

    private func allocationChart(
        _ points: [AssetAllocationPointPresentation]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Chart(points) { point in
                SectorMark(
                    angle: .value("占比", point.value),
                    innerRadius: .ratio(0.62),
                    angularInset: 1.5
                )
                .foregroundStyle(concentrationColor(for: point.category))
            }
            .chartLegend(.hidden)
            .frame(height: 190)
            .accessibilityLabel("资产类别集中度环形图")
            .accessibilityValue(concentrationAccessibility(points))

            ForEach(points) { point in
                HStack(spacing: 7) {
                    Circle()
                        .fill(concentrationColor(for: point.category))
                        .frame(width: 7, height: 7)
                    Text(point.label)
                    Spacer(minLength: 6)
                    Text(point.value, format: .percent.precision(.fractionLength(1)))
                        .monospacedDigit()
                }
                .font(.caption)
            }
        }
    }

    private func allocationInsights(_ presentation: AnalysisPresentation) -> some View {
        let largest = presentation.concentration.first
        let topThree = presentation.concentration.prefix(3).reduce(Decimal.zero) {
            $0 + $1.value
        }
        let deviations = presentation.rebalancing.filter { $0.severity != .neutral }
        return VStack(alignment: .leading, spacing: 14) {
            Text("配置结论")
                .font(.headline)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 170), spacing: 10)],
                spacing: 10
            ) {
                insightMetric(
                    title: "最大类别",
                    value: largest.map {
                        "\($0.label) · \($0.value.formatted(.percent.precision(.fractionLength(1))))"
                    } ?? "不可用"
                )
                insightMetric(
                    title: "前三类合计",
                    value: topThree.formatted(.percent.precision(.fractionLength(1)))
                )
                insightMetric(
                    title: "目标区间",
                    value: presentation.rebalancing.isEmpty
                        ? "尚未设置" : "已覆盖 \(presentation.rebalancing.count) 类"
                )
            }

            if presentation.rebalancing.isEmpty {
                Label(
                    "尚未设置类别目标区间；当前只陈述资产类别分布，不判断配置偏差。",
                    systemImage: "info.circle"
                )
                .foregroundStyle(.secondary)
            } else if deviations.isEmpty {
                Label("当前配置均在目标区间内。", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Label(
                    "有 \(deviations.count) 个类别偏离目标区间，请逐项复核。",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
            }

            if !presentation.rebalancing.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(presentation.rebalancing) { item in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(item.severity.color)
                                .frame(width: 7, height: 7)
                            Text(item.title)
                                .frame(width: 72, alignment: .leading)
                            Text(item.currentWeight, format: .percent.precision(.fractionLength(1)))
                                .monospacedDigit()
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.tertiary)
                            Text(item.targetWeight, format: .percent.precision(.fractionLength(1)))
                                .monospacedDigit()
                            Spacer()
                            Text(moneyFormatter.string(from: item.adjustmentToTarget))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func insightMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
    }

    @MainActor
    private func recompute() async {
        if evidence == .empty,
           DevelopmentAnalysisFixture.isEnabled,
           let completeEvidence = try? PreviewData.completeAnalysisEvidence(
               snapshot: snapshot,
               referenceDate: referenceDate
           ) {
            evidence = completeEvidence
            evidenceRevision += 1
            return
        }
        advisorController?.updateLocalAnalysisEvidence(
            evidence,
            ledgerRevision: snapshot.revision,
            referenceDate: referenceDate
        )
        let ledger = snapshot
        let date = referenceDate
        let currentEvidence = evidence
        let result = await Task.detached(priority: .userInitiated) {
            do {
                return AnalysisComputationResult.success(
                    try AnalysisPipeline().run(
                        ledger: ledger,
                        referenceDate: date,
                        staleAfterDays: 30,
                        evidence: currentEvidence
                    )
                )
            } catch {
                return AnalysisComputationResult.failure
            }
        }.value
        guard !Task.isCancelled else { return }
        switch result {
        case let .success(value):
            report = value
            errorText = nil
        case .failure:
            report = nil
            errorText = "当前账本或分析证据不满足安全计算条件。"
        }
    }

    private func applyStressInput(_ input: StressTestInput) {
        do {
            evidence = try AnalysisEvidenceInput(
                timeWeightedPeriods: evidence.timeWeightedPeriods,
                moneyWeightedCashFlows: evidence.moneyWeightedCashFlows,
                volatility: evidence.volatility,
                drawdown: evidence.drawdown,
                riskContribution: evidence.riskContribution,
                stressTest: input
            )
            evidenceRevision += 1
        } catch {
            errorText = "压力情景无法绑定到当前分析快照。"
        }
    }

    private func clearExternalEvidence() {
        guard evidence != .empty else { return }
        evidence = .empty
        evidenceRevision += 1
    }
}

private struct AnalysisViewTaskID: Hashable {
    let revision: Int
    let referenceDate: Date
    let evidenceRevision: Int
}

private enum AnalysisComputationResult: Sendable {
    case success(DeterministicAnalysisReport)
    case failure
}
