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
