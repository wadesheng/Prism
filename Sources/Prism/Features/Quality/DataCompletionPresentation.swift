import Foundation

enum DataCompletionDestination: Equatable, Sendable {
    case cashFlow
    case assetValuation(UUID)
    case assetDetails(UUID)
    case marketDataSettings
    case transactions(UUID)
    case goals
    case stressScenario
    case longTermPlanning
}

enum DataCompletionRequirement: String, Equatable, Sendable {
    case blocking
    case enhancement

    var title: String {
        switch self {
        case .blocking: "必填阻塞"
        case .enhancement: "选填增强"
        }
    }
}

struct DataCompletionItem: Identifiable, Equatable, Sendable {
    let id: String
    let status: FinancialActionStatus
    let requirement: DataCompletionRequirement
    let urgency: FinancialReminderSeverity
    let title: String
    let detail: String
    let missingFields: [String]
    let affectedResults: [String]
    let actionTitle: String
    let completionCondition: String
    let destination: DataCompletionDestination
}

struct DataCompletionPresenter: Sendable {
    func items(
        for ledger: LedgerSnapshot,
        referenceDate: Date,
        staleAfterDays: Int = 30,
        analysisEvidence: AnalysisEvidenceInput = .empty
    ) -> [DataCompletionItem] {
        var items = cashFlowItems(for: ledger)

        if let evaluator = try? DataQualityEvaluator(
            referenceDate: referenceDate,
            staleAfterDays: staleAfterDays
        ), let issues = try? evaluator.evaluate(
            portfolio: ledger.portfolio,
            reportingCurrency: ledger.reportingCurrency,
            exchangeRateBook: ledger.exchangeRateBook
        ) {
            items.append(contentsOf: valuationItems(
                from: issues,
                ledger: ledger,
                referenceDate: referenceDate
            ))
            items.append(contentsOf: exchangeRateItems(
                from: issues,
                ledger: ledger
            ))
            items.append(contentsOf: costBasisItems(
                from: issues,
                ledger: ledger
            ))
        }
        items.append(contentsOf: transactionHistoryItems(
            for: ledger
        ))
        items.append(contentsOf: optionalCapabilityItems(
            for: ledger,
            analysisEvidence: analysisEvidence
        ))

        return items.sorted(by: precedes)
    }

    private func cashFlowItems(
        for ledger: LedgerSnapshot
    ) -> [DataCompletionItem] {
        guard let cashFlow = ledger
            .analysisInputState.cashFlowProfile else {
            return [cashFlowItem(
                missingFields: [
                    "月收入",
                    "必要支出",
                    "月度偿债额（没有债务时填 0）",
                ]
            )]
        }
        var missingFields: [String] = []
        let income = cashFlow.stableMonthlyIncome.amount
            + cashFlow.variableMonthlyIncome.amount
        if income <= .zero {
            missingFields.append("月收入（至少一项大于 0）")
        }
        let necessaryExpenses =
            cashFlow.necessaryFixedMonthlyExpenses.amount
            + cashFlow.necessaryVariableMonthlyExpenses.amount
        if necessaryExpenses <= .zero {
            missingFields.append("必要支出（至少一项大于 0）")
        }
        if cashFlow.currency != ledger.reportingCurrency {
            missingFields.append(
                "现金流币种（需与报告币种 \(ledger.reportingCurrency.isoCode) 一致）"
            )
        }

        guard !missingFields.isEmpty else { return [] }
        return [cashFlowItem(missingFields: missingFields)]
    }

    private func cashFlowItem(
        missingFields: [String]
    ) -> DataCompletionItem {
        DataCompletionItem(
            id: "cashFlow",
            status: .needsData,
            requirement: .blocking,
            urgency: .critical,
            title: "补充月度现金流",
            detail:
                "当前无法安全判断现金储备能维持多久、每月偿债占收入多少，以及收入中能留下多少。",
            missingFields: missingFields,
            affectedResults: [
                "应急金月数",
                "偿债压力",
                "储蓄率",
            ],
            actionTitle: "补充现金流",
            completionCondition:
                "填写并保存月收入、必要支出和月度偿债额；没有债务时明确填写 0。保存后此事项会自动消失，相关指标会自动恢复。",
            destination: .cashFlow
        )
    }

    private func valuationItems(
        from issues: [DataQualityIssue],
        ledger: LedgerSnapshot,
        referenceDate: Date
    ) -> [DataCompletionItem] {
        issues.compactMap { issue in
            guard issue.kind == .missingValuation
                    || issue.kind == .staleValuation,
                  issue.entityType == .asset,
                  let asset = ledger.portfolio.assets.first(
                    where: { $0.id == issue.entityID }
                  ) else {
                return nil
            }
            let isStale = issue.kind == .staleValuation
            let futureValuation = ledger.portfolio.valuations
                .filter {
                    $0.assetID == asset.id
                        && $0.asOf > referenceDate
                }
                .sorted {
                    if $0.asOf != $1.asOf {
                        return $0.asOf < $1.asOf
                    }
                    return $0.id.uuidString < $1.id.uuidString
                }
                .first
            let title: String
            let detail: String
            let missingFields: [String]
            if isStale {
                title = "更新“\(asset.name)”估值"
                detail =
                    "当前估值已超过 30 天。现有汇总仍保留该历史值，但时间新鲜度不足，更新后分析会使用新证据。"
                missingFields = ["当前价值、估值日期和来源"]
            } else if let futureValuation {
                title = "“\(asset.name)”估值日期不可验证"
                detail =
                    "已有估值日期 \(futureValuation.asOf.formatted(date: .abbreviated, time: .omitted)) 晚于分析日，不能作为当前事实；该资产不会按 0 计入汇总。"
                missingFields = ["不晚于分析日的价值、日期和来源"]
            } else {
                title = "补充“\(asset.name)”当前估值"
                detail =
                    "没有可用估值，无法把该资产纳入总资产、净资产和配置计算；Prism 不会把缺失金额当作 0。"
                missingFields = ["当前价值、估值日期和来源"]
            }
            return DataCompletionItem(
                id: issue.id,
                status: isStale ? .pendingUpdate : .needsData,
                requirement: isStale ? .enhancement : .blocking,
                urgency: isStale ? .warning : .critical,
                title: title,
                detail: detail,
                missingFields: missingFields,
                affectedResults: [
                    "总资产",
                    "净资产",
                    "资产配置",
                    "财务健康与压力分析",
                ],
                actionTitle: isStale ? "更新估值" : "补充估值",
                completionCondition:
                    "保存一条币种匹配、日期不晚于分析日且来源明确的有效估值后，此事项会自动消失。",
                destination: .assetValuation(asset.id)
            )
        }
    }

    private func exchangeRateItems(
        from issues: [DataQualityIssue],
        ledger: LedgerSnapshot
    ) -> [DataCompletionItem] {
        var affectedNames: [Currency: Set<String>] = [:]
        for issue in issues
        where issue.kind == .missingExchangeRate {
            switch issue.entityType {
            case .asset:
                guard let asset = ledger.portfolio.assets.first(
                    where: { $0.id == issue.entityID }
                ) else { continue }
                affectedNames[asset.currency, default: []]
                    .insert(asset.name)
            case .liability:
                guard let liability = ledger.portfolio.liabilities
                    .first(where: { $0.id == issue.entityID })
                else { continue }
                affectedNames[
                    liability.balance.currency,
                    default: []
                ].insert(liability.name)
            case .valuation, .portfolio:
                continue
            }
        }

        return affectedNames.keys.sorted {
            $0.isoCode < $1.isoCode
        }.map { source in
            let destination = ledger.reportingCurrency
            let pair = "\(source.isoCode)/\(destination.isoCode)"
            let names = affectedNames[source, default: []]
                .sorted().joined(separator: "、")
            return DataCompletionItem(
                id:
                    "exchangeRate:\(source.isoCode):\(destination.isoCode)",
                status: .needsData,
                requirement: .blocking,
                urgency: .critical,
                title: "补充 \(pair) 参考汇率",
                detail:
                    "\(names) 使用 \(source.isoCode) 计价，但缺少换算到 \(destination.isoCode) 的可验证汇率；这些金额不会按 0 计入汇总。",
                missingFields: ["\(pair) 可验证参考汇率"],
                affectedResults: [
                    "总资产",
                    "总负债",
                    "净资产",
                    "资产配置与分析",
                ],
                actionTitle: "打开行情设置",
                completionCondition:
                    "行情刷新获得可用的直接或反向参考汇率后，此事项会自动消失，相关金额会重新纳入汇总。",
                destination: .marketDataSettings
            )
        }
    }

    private func costBasisItems(
        from issues: [DataQualityIssue],
        ledger: LedgerSnapshot
    ) -> [DataCompletionItem] {
        issues.compactMap { issue in
            guard issue.kind == .missingCost,
                  issue.entityType == .asset,
                  let asset = ledger.portfolio.assets.first(
                    where: { $0.id == issue.entityID }
                  ) else {
                return nil
            }
            return DataCompletionItem(
                id: issue.id,
                status: .needsData,
                requirement: .enhancement,
                urgency: .info,
                title: "补充“\(asset.name)”成本基础",
                detail:
                    "当前估值和净资产仍可使用；缺少成本基础时，只是不显示可靠的未实现盈亏。",
                missingFields: ["持仓总成本及币种"],
                affectedResults: ["未实现盈亏"],
                actionTitle: "补充成本基础",
                completionCondition:
                    "在资产编辑器保存与资产币种一致的成本基础后，此事项会自动消失。",
                destination: .assetDetails(asset.id)
            )
        }
    }

    private func transactionHistoryItems(
        for ledger: LedgerSnapshot
    ) -> [DataCompletionItem] {
        let completeIDs = Set(
            ledger.analysisInputState
                .completeTransactionHistoryAssetIDs
        )
        return ledger.portfolio.activeAssets.compactMap { asset in
            guard asset.category != .cash,
                  !completeIDs.contains(asset.id) else {
                return nil
            }
            return DataCompletionItem(
                id:
                    "transactionHistory:asset:\(asset.id.uuidString.lowercased())",
                status: .needsData,
                requirement: .enhancement,
                urgency: .info,
                title: "确认“\(asset.name)”交易历史",
                detail:
                    "当前估值和净资产仍可使用；交易历史未从持有起点完整覆盖时，已实现盈亏、收益期间和风险深度会受限。",
                missingFields: [
                    "从持有起点开始的买入、卖出与费用记录",
                    "交易历史完整性确认",
                ],
                affectedResults: [
                    "已实现盈亏",
                    "收益期间可信度",
                    "风险分析深度",
                ],
                actionTitle: "补充交易历史",
                completionCondition:
                    "录入完整交易并明确确认“历史已完整录入”后，此事项会自动消失。",
                destination: .transactions(asset.id)
            )
        }
    }

    private func optionalCapabilityItems(
        for ledger: LedgerSnapshot,
        analysisEvidence: AnalysisEvidenceInput
    ) -> [DataCompletionItem] {
        var items: [DataCompletionItem] = []
        if ledger.analysisInputState.goals.isEmpty {
            items.append(DataCompletionItem(
                id: "goals",
                status: .pendingDecision,
                requirement: .enhancement,
                urgency: .info,
                title: "按需添加财务目标",
                detail:
                    "财务健康、净资产和配置分析仍可使用；只有目标资金缺口与月投入建议尚未启用。",
                missingFields: ["目标金额、日期、优先级与已准备金额"],
                affectedResults: ["目标资金缺口", "建议月投入"],
                actionTitle: "添加财务目标",
                completionCondition:
                    "保存至少一个有效财务目标后，此事项会自动消失。",
                destination: .goals
            ))
        }
        if analysisEvidence.stressTest == nil {
            items.append(DataCompletionItem(
                id: "stressScenario",
                status: .pendingDecision,
                requirement: .enhancement,
                urgency: .info,
                title: "按需配置压力情景",
                detail:
                    "当前财务健康和资产分析仍可使用；只有市场与现金流冲击下的增强分析尚未生成。",
                missingFields: ["冲击幅度、持续时间和可选即时支出"],
                affectedResults: ["压力测试与承压后指标"],
                actionTitle: "配置压力情景",
                completionCondition:
                    "保存并应用一个与当前账本兼容的压力情景后，此事项会自动消失。",
                destination: .stressScenario
            ))
        }
        if ledger.longTermWealthHistory.scenarios.isEmpty {
            items.append(DataCompletionItem(
                id: "longTermPlanning",
                status: .pendingDecision,
                requirement: .enhancement,
                urgency: .info,
                title: "按需建立长期财富情景",
                detail:
                    "当前资产、财务健康与短期分析仍可使用；只有长期财富和退休覆盖曲线尚未启用。",
                missingFields: ["基线、规划年限、收益与通胀假设"],
                affectedResults: ["长期财富曲线", "退休覆盖与投入缺口"],
                actionTitle: "建立长期情景",
                completionCondition:
                    "保存至少一个有效长期情景后，此事项会自动消失。",
                destination: .longTermPlanning
            ))
        }
        return items
    }

    private func precedes(
        _ lhs: DataCompletionItem,
        _ rhs: DataCompletionItem
    ) -> Bool {
        let leftPriority = urgencyPriority(lhs.urgency)
        let rightPriority = urgencyPriority(rhs.urgency)
        if leftPriority != rightPriority {
            return leftPriority < rightPriority
        }
        return lhs.id < rhs.id
    }

    private func urgencyPriority(
        _ urgency: FinancialReminderSeverity
    ) -> Int {
        switch urgency {
        case .critical: 0
        case .warning: 1
        case .info: 2
        }
    }
}
