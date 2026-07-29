import Foundation

public enum FinancialReminderKind: String, CaseIterable, Codable, Hashable, Sendable {
    case assetMaturity
    case insuranceRenewal
    case goalReview
    case emergencyFund
    case allocationBoundary
    case staleData
    case actionPlanReview
    case actionPlanReconfirmation
    case accountReview
    case liabilityReview
    case assetReview
    case cashOverallShortfall
    case cashAccountShortfall
    case expectedCashOccurrenceDue
    case cashForecastStale
    case longTermBaselineStale
    case longTermScenarioReview
    case longTermShortfall
    case longTermContributionGap
}

public enum FinancialReminderSeverity: String, CaseIterable, Codable, Hashable, Sendable {
    case critical
    case warning
    case info

    fileprivate var priority: Int {
        switch self {
        case .critical: 0
        case .warning: 1
        case .info: 2
        }
    }
}

public struct FinancialReminder: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let kind: FinancialReminderKind
    public let severity: FinancialReminderSeverity
    public let title: String
    public let detail: String
    public let entityID: UUID
    public let dueDate: FinancialDate?

    fileprivate init(
        discriminator: String,
        kind: FinancialReminderKind,
        severity: FinancialReminderSeverity,
        title: String,
        detail: String,
        entityID: UUID,
        dueDate: FinancialDate? = nil
    ) {
        id = "\(kind.rawValue):\(entityID.uuidString.lowercased()):\(discriminator)"
        self.kind = kind
        self.severity = severity
        self.title = title
        self.detail = detail
        self.entityID = entityID
        self.dueDate = dueDate
    }
}

public struct FinancialReminderEngine: Sendable {
    public static let maximumReminderCount = 500
    private static let portfolioEntityID = UUID(
        uuidString: "00000000-0000-0000-0000-000000000001"
    )!
    public let attentionWindowDays: Int
    public let staleAfterDays: Int
    public let emergencyFundMinimumMonths: Decimal

    public init(
        attentionWindowDays: Int = 30,
        staleAfterDays: Int = 30,
        emergencyFundMinimumMonths: Decimal = 3
    ) {
        self.attentionWindowDays = max(0, min(attentionWindowDays, 365))
        self.staleAfterDays = max(0, min(staleAfterDays, 3_650))
        self.emergencyFundMinimumMonths = emergencyFundMinimumMonths > .zero
            && !emergencyFundMinimumMonths.isNaN
            ? min(emergencyFundMinimumMonths, Decimal(120)) : Decimal(3)
    }

    public func evaluate(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        timeZone: TimeZone = .current
    ) -> [FinancialReminder] {
        var reminders: [FinancialReminder] = []
        for asset in ledger.portfolio.activeAssets {
            appendAttentionDate(
                asset.maturityDate,
                kind: .assetMaturity,
                title: "\(asset.name) 即将到期",
                noun: "到期日",
                entityID: asset.id,
                referenceDate: referenceDate,
                timeZone: timeZone,
                to: &reminders
            )
            appendAttentionDate(
                asset.renewalDate,
                kind: .insuranceRenewal,
                title: "\(asset.name) 需要续期复核",
                noun: "续期日",
                entityID: asset.id,
                referenceDate: referenceDate,
                timeZone: timeZone,
                to: &reminders
            )
        }

        for goal in ledger.analysisInputState.goals where !goal.isArchived {
            guard goal.preparedAmount.amount < goal.targetAmount.amount else { continue }
            if goal.kind == .emergencyFund {
                let ratio = (try? goal.progressRatio()) ?? .zero
                reminders.append(
                    FinancialReminder(
                        discriminator: "goal",
                        kind: .emergencyFund,
                        severity: ratio < Decimal(string: "0.5")! ? .critical : .warning,
                        title: "应急金目标需要复核",
                        detail: "当前已准备 \(goal.preparedAmount.amount) / \(goal.targetAmount.amount) \(goal.targetAmount.currency.rawValue.uppercased())。请检查应急安排与必要支出。",
                        entityID: goal.id,
                        dueDate: goal.targetDate
                    )
                )
                continue
            }
            guard
                  let days = try? goal.daysRemaining(
                      relativeTo: referenceDate,
                      timeZone: timeZone
                  ), days <= attentionWindowDays else { continue }
            reminders.append(
                FinancialReminder(
                    discriminator: "target",
                    kind: .goalReview,
                    severity: severity(daysUntil: days),
                    title: "复核目标：\(goal.name)",
                    detail: goalDetail(goal, days: days),
                    entityID: goal.id,
                    dueDate: goal.targetDate
                )
            )
        }

        appendActionPlanReminders(
            ledger: ledger,
            referenceDate: referenceDate,
            timeZone: timeZone,
            to: &reminders
        )
        appendReviewCadenceReminders(
            ledger: ledger,
            referenceDate: referenceDate,
            timeZone: timeZone,
            to: &reminders
        )
        appendCashSafetyReminders(
            ledger: ledger,
            referenceDate: referenceDate,
            timeZone: timeZone,
            to: &reminders
        )
        appendLongTermReminders(
            ledger: ledger,
            referenceDate: referenceDate,
            to: &reminders
        )

        if let evaluator = try? DataQualityEvaluator(
            referenceDate: referenceDate,
            staleAfterDays: staleAfterDays
        ), let issues = try? evaluator.evaluate(
                portfolio: ledger.portfolio,
                reportingCurrency: ledger.reportingCurrency,
                exchangeRateBook: ledger.exchangeRateBook
            ) {
            for issue in issues where issue.kind == .staleValuation {
                reminders.append(
                    FinancialReminder(
                        discriminator: issue.id,
                        kind: .staleData,
                        severity: issue.severity == .critical ? .critical : .warning,
                        title: issue.title,
                        detail: issue.detail,
                        entityID: issue.entityID
                    )
                )
            }
        }

        appendAnalysisReminders(
            ledger: ledger,
            referenceDate: referenceDate,
            to: &reminders
        )

        return Array(reminders.sorted(by: Self.precedes).prefix(Self.maximumReminderCount))
    }

    private func appendCashSafetyReminders(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        timeZone: TimeZone,
        to reminders: inout [FinancialReminder]
    ) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let components =
                BusinessDateValidator.supportedComponents(
                    for: referenceDate,
                    calendar: calendar
                ),
              let today = try? FinancialDate(
                  year: components.year,
                  month: components.month,
                  day: components.day
              ) else {
            return
        }
        for occurrence in ledger
            .expectedCashOccurrenceHistory.occurrences
        where ledger.expectedCashOccurrenceHistory
            .status(for: occurrence, on: today)
                == .dueConfirmation {
            reminders.append(
                FinancialReminder(
                    discriminator: "due",
                    kind: .expectedCashOccurrenceDue,
                    severity: .warning,
                    title: "现金事项到期待确认",
                    detail:
                        "计划日期为 \(format(occurrence.scheduledDate))；请确认已发生、跳过或改期。Prism 不会自动记为已发生，也不会修改现金余额。",
                    entityID: occurrence.id,
                    dueDate:
                        occurrence.scheduledDate
                )
            )
        }
        let availability =
            CashSafetyForecastSelector()
                .availability(
                    in: ledger,
                    analysisDate: today
                )
        let forecast: CashSafetyForecast
        switch availability {
        case .current(let value):
            forecast = value
        case .incomplete(let value):
            reminders.append(
                FinancialReminder(
                    discriminator:
                        value.id.uuidString,
                    kind: .cashForecastStale,
                    severity: .warning,
                    title:
                        "现金安全预测数据不完整",
                    detail:
                        "有 \(value.gaps.count) 项现金估值、汇率或基线证据缺口；缺失金额不会按 0 处理，因此暂不显示总体或逐账户安全结论。请在现金安全中补齐数据后重新计算。",
                    entityID: value.id
                )
            )
            return
        case .stale:
            reminders.append(
                FinancialReminder(
                    discriminator: "stale-input",
                    kind: .cashForecastStale,
                    severity: .warning,
                    title: "现金安全预测已过期",
                    detail:
                        "现金事项、报告币种、账本版本或预测日期已经变化。请重新计算；旧预测只保留为历史事实，不再生成总体或逐账户不足提醒。",
                    entityID:
                        Self.portfolioEntityID
                )
            )
            return
        case .missing:
            if !ledger.expectedCashEventHistory
                .latest.isEmpty {
                reminders.append(
                    FinancialReminder(
                        discriminator: "missing",
                        kind: .cashForecastStale,
                        severity: .warning,
                        title: "现金安全预测待生成",
                        detail:
                            "已有明确现金事项，但没有兼容的 90 天预测。请在现金安全中生成；Prism 不会猜测未来现金流。",
                        entityID:
                            Self.portfolioEntityID
                    )
                )
            }
            return
        }
        if let date =
            forecast.earliestShortfallDate {
            reminders.append(
                FinancialReminder(
                    discriminator: "overall",
                    kind: .cashOverallShortfall,
                    severity: .critical,
                    title: "未来 90 天总体现金可能不足",
                    detail:
                        "保守区间最早在 \(format(date)) 低于 0；请复核明确事项与可访问现金。此事实不假设转账或融资。",
                    entityID: forecast.id,
                    dueDate: date
                )
            )
        }
        for account in forecast.accountForecasts
        where account.isComplete {
            guard let date =
                    account.earliestShortfallDate else {
                continue
            }
            let name = ledger.accounts.first {
                $0.id == account.accountID
            }?.name ?? "历史账户"
            reminders.append(
                FinancialReminder(
                    discriminator:
                        forecast.id.uuidString,
                    kind: .cashAccountShortfall,
                    severity: .warning,
                    title: "账户资金位置需要复核：\(name)",
                    detail:
                        "该账户保守余额最早在 \(format(date)) 低于 0；总体现金可能仍充足，Prism 不会自动创建转账。",
                    entityID: account.accountID,
                    dueDate: date
                )
            )
        }
    }

    private func appendLongTermReminders(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        to reminders: inout [FinancialReminder]
    ) {
        guard let primaryID = ledger
                .longTermWealthHistory
                .primaryScenarioVersionID,
              let scenario = ledger
                .longTermWealthHistory.scenarios.first(
                    where: { $0.id == primaryID }
              ) else {
            return
        }
        if referenceDate.timeIntervalSince(
            scenario.baselineCutoff.utcStartDate
        ) > 93 * 86_400 {
            reminders.append(
                FinancialReminder(
                    discriminator: "baseline",
                    kind: .longTermBaselineStale,
                    severity: .warning,
                    title: "长期情景来源基线已过期",
                    detail:
                        "主要情景仍引用 \(format(scenario.baselineCutoff)) 月末事实；请在兼容的新基线上重算并明确比较为“财务事实变化”。",
                    entityID: scenario.id
                )
            )
        }
        if referenceDate.timeIntervalSince(
            scenario.createdAt
        ) > 365 * 86_400 {
            reminders.append(
                FinancialReminder(
                    discriminator: "assumptions",
                    kind: .longTermScenarioReview,
                    severity: .info,
                    title: "长期情景假设需要更新",
                    detail:
                        "主要情景的冻结假设已超过一年；如需修改，请复制成新版本，旧版本与投影不会被覆盖。",
                    entityID: scenario.id
                )
            )
        }
        guard let projection = ledger
            .longTermWealthHistory.projections.reversed()
            .first(where: {
                $0.scenarioVersionID == scenario.id
            }),
            !projection.gaps.contains(
                .baselineIncomplete
            ),
            !projection.gaps.contains(
                .unconvertedBaselineFacts
            ) else {
            return
        }
        if let year = projection.earliestShortfallYear {
            reminders.append(
                FinancialReminder(
                    discriminator:
                        projection.id.uuidString,
                    kind: .longTermShortfall,
                    severity: .warning,
                    title: "长期情景出现资金不足",
                    detail:
                        "当前确定性假设最早在 \(year) 年出现负余额；请复核假设、事实和投入方案。该结果不是概率或保证。",
                    entityID: scenario.id
                )
            )
        }
        if let coverage = ledger
            .longTermWealthHistory.fundingCoverage.last(
                where: {
                    $0.projectionID == projection.id
                }
            ),
            coverage.status == .solved,
            let gap = coverage.additionalMonthlyUpperBound,
            gap.amount > .zero {
            reminders.append(
                FinancialReminder(
                    discriminator:
                        coverage.id.uuidString,
                    kind: .longTermContributionGap,
                    severity: .warning,
                    title: "长期月投入存在缺口",
                    detail:
                        "在已确认假设下，月投入上界仍需增加 \(gap.amount) \(gap.currency.rawValue.uppercased()) 才达到终点非负实际余额；请自行复核，不会自动创建交易。",
                    entityID: scenario.id
                )
            )
        }
    }

    private func appendReviewCadenceReminders(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        timeZone: TimeZone,
        to reminders: inout [FinancialReminder]
    ) {
        let facts = ReviewCadenceEvaluator().dueReviews(
            ledger: ledger,
            referenceDate: referenceDate,
            timeZone: timeZone
        )
        for fact in facts {
            let kind: FinancialReminderKind
            let noun: String
            switch fact.subjectKind {
            case .account:
                kind = .accountReview
                noun = "账户"
            case .liability:
                kind = .liabilityReview
                noun = "负债"
            case .unassignedAsset:
                kind = .assetReview
                noun = "未归属资产"
            }
            let evidence: String
            switch fact.reason {
            case .missingEvidence:
                evidence = "尚无有效复核记录"
            case .partialReconciliation:
                evidence = "最近一次对账仍有未解决项"
            case .cadenceElapsed:
                if let evidenceDate = fact.evidenceDate {
                    evidence = "最近有效复核为 \(format(evidenceDate))"
                } else {
                    evidence = "复核周期已到"
                }
            }
            reminders.append(FinancialReminder(
                discriminator: "cadence",
                kind: kind,
                severity: fact.reason == .cadenceElapsed ? .critical : .warning,
                title: "复核\(noun)：\(fact.subjectName)",
                detail: "\(evidence)，\(fact.cadence.displayName)复核日为 \(format(fact.dueDate))。此提醒仅由本地账本事实派生；Prism 不会自动同步、交易或写入服务商。",
                entityID: fact.subjectID,
                dueDate: fact.dueDate
            ))
        }
    }

    private func appendActionPlanReminders(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        timeZone: TimeZone,
        to reminders: inout [FinancialReminder]
    ) {
        for plan in ledger.actionPlanHistory.plans
        where plan.archivedAt == nil && !plan.isComplete {
            let policyChanged = ledger.analysisInputState.allocationPolicy?.id
                != plan.allocationPolicyID
            let currencyChanged = ledger.reportingCurrency != plan.reportingCurrency
            if policyChanged || currencyChanged {
                let reason: String
                switch (policyChanged, currencyChanged) {
                case (true, true):
                    reason = "报告币种与配置策略均已变化"
                case (true, false):
                    reason = "配置策略已变化"
                case (false, true):
                    reason = "报告币种已变化"
                case (false, false):
                    continue
                }
                reminders.append(FinancialReminder(
                    discriminator: "compatibility",
                    kind: .actionPlanReconfirmation,
                    severity: .warning,
                    title: "行动计划需要重新确认",
                    detail: "\(reason)，原计划的比较基础已不兼容。请重新分析并明确确认；Prism 不会自动执行交易。",
                    entityID: plan.id
                ))
                continue
            }
            appendAttentionDate(
                plan.reviewDate,
                kind: .actionPlanReview,
                title: "复盘行动计划：\(plan.title)",
                noun: "复盘日",
                entityID: plan.id,
                referenceDate: referenceDate,
                timeZone: timeZone,
                to: &reminders
            )
        }
    }

    private func appendAnalysisReminders(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        to reminders: inout [FinancialReminder]
    ) {
        guard let report = try? AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: referenceDate,
            staleAfterDays: staleAfterDays,
            evidence: .empty
        ) else { return }

        if !reminders.contains(where: { $0.kind == .emergencyFund }),
           case let .available(health) = report.portfolioAnalysis.financialHealth,
           let metric = health.metrics.first(where: { $0.id == .emergencyFundMonths }),
           case let .available(months) = metric.value,
           months < emergencyFundMinimumMonths {
            reminders.append(
                FinancialReminder(
                    discriminator: "coverage",
                    kind: .emergencyFund,
                    severity: months < Decimal(1) ? .critical : .warning,
                    title: "应急资金覆盖需要复核",
                    detail: "当前高流动性资产约覆盖 \(decimal(months)) 个月必要支出，低于 \(decimal(emergencyFundMinimumMonths)) 个月复核线。请检查现金流与应急安排。",
                    entityID: Self.portfolioEntityID
                )
            )
        }

        guard let policy = ledger.analysisInputState.allocationPolicy,
              case let .available(rebalancing) = report.portfolioAnalysis.rebalancing,
              case let .available(metrics) = rebalancing.outcome else { return }
        for category in metrics.categories where category.status != .withinRange {
            let direction = category.status == .belowMinimum ? "低于下限" : "高于上限"
            reminders.append(
                FinancialReminder(
                    discriminator: category.category.rawValue,
                    kind: .allocationBoundary,
                    severity: .warning,
                    title: "\(categoryName(category.category))配置越界",
                    detail: "当前占比 \(percent(category.currentWeight))，\(direction)（范围 \(percent(category.minimumWeight))–\(percent(category.maximumWeight))）。请复核配置；Prism 不会提出或执行具体证券交易。",
                    entityID: policy.id
                )
            )
        }
    }

    private func appendAttentionDate(
        _ date: FinancialDate?,
        kind: FinancialReminderKind,
        title: String,
        noun: String,
        entityID: UUID,
        referenceDate: Date,
        timeZone: TimeZone,
        to reminders: inout [FinancialReminder]
    ) {
        guard let date,
              let days = days(until: date, from: referenceDate, timeZone: timeZone),
              days <= attentionWindowDays else { return }
        let timing: String
        if days < 0 { timing = "已逾期 \(-days) 天" }
        else if days == 0 { timing = "就是今天" }
        else { timing = "还有 \(days) 天" }
        reminders.append(
            FinancialReminder(
                discriminator: noun,
                kind: kind,
                severity: severity(daysUntil: days),
                title: title,
                detail: "\(noun)为 \(format(date))，\(timing)。请复核安排；Prism 不会自动执行交易或续期。",
                entityID: entityID,
                dueDate: date
            )
        )
    }

    private func days(
        until financialDate: FinancialDate,
        from referenceDate: Date,
        timeZone: TimeZone
    ) -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let reference = BusinessDateValidator.supportedComponents(
            for: referenceDate,
            calendar: calendar
        ), let referenceDay = BusinessDateValidator.startOfDay(
            year: reference.year,
            month: reference.month,
            day: reference.day,
            calendar: calendar
        ), let targetDay = BusinessDateValidator.startOfDay(
            year: financialDate.year,
            month: financialDate.month,
            day: financialDate.day,
            calendar: calendar
        ) else { return nil }
        return calendar.dateComponents([.day], from: referenceDay, to: targetDay).day
    }

    private func severity(daysUntil days: Int) -> FinancialReminderSeverity {
        if days <= 0 { return .critical }
        if days <= 7 { return .warning }
        return .info
    }

    private func goalDetail(_ goal: FinancialGoal, days: Int) -> String {
        let timing = days < 0 ? "已超过目标日 \(-days) 天" : "距目标日还有 \(days) 天"
        return "\(timing)，当前已准备 \(goal.preparedAmount.amount) / \(goal.targetAmount.amount) \(goal.targetAmount.currency.rawValue.uppercased())。请复核计划，不代表交易建议。"
    }

    private func format(_ date: FinancialDate) -> String {
        String(format: "%04d-%02d-%02d", date.year, date.month, date.day)
    }

    private func decimal(_ value: Decimal) -> String {
        let number = NSDecimalNumber(decimal: value)
        return number.rounding(accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .bankers,
            scale: 1,
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false
        )).stringValue
    }

    private func percent(_ value: Decimal) -> String {
        var lhs = value
        var hundred = Decimal(100)
        var result = Decimal()
        _ = NSDecimalMultiply(&result, &lhs, &hundred, .bankers)
        return "\(decimal(result))%"
    }

    private func categoryName(_ category: AssetCategory) -> String {
        switch category {
        case .cash: "现金"
        case .deposit: "存款"
        case .stock: "股票"
        case .fund: "基金"
        case .wealthManagement: "理财"
        case .bond: "债券"
        case .realEstate: "房产"
        case .insuranceCashValue: "保险现金价值"
        case .pension: "养老金"
        case .other: "其他资产"
        }
    }

    private static func precedes(_ lhs: FinancialReminder, _ rhs: FinancialReminder) -> Bool {
        if lhs.severity.priority != rhs.severity.priority {
            return lhs.severity.priority < rhs.severity.priority
        }
        switch (lhs.dueDate, rhs.dueDate) {
        case let (.some(left), .some(right)) where left != right:
            if left.year != right.year { return left.year < right.year }
            if left.month != right.month { return left.month < right.month }
            return left.day < right.day
        case (.some, .none): return true
        case (.none, .some): return false
        default: break
        }
        if lhs.kind.rawValue != rhs.kind.rawValue {
            return lhs.kind.rawValue < rhs.kind.rawValue
        }
        return lhs.id < rhs.id
    }
}
