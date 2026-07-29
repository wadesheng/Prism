import Foundation

enum AnalysisSummaryDestination: Equatable, Sendable {
    case dataCompletion(DataCompletionItemID)
    case workspaceTarget(WorkspaceTarget)
    case longTermPlanning
}

struct AnalysisSummaryIssue:
    Identifiable,
    Equatable,
    Sendable
{
    let id: String
    let title: String
    let status: String
    let actualImpact: String
    let actionTitle: String
    let completionCondition: String
    let localEvidence: String
    let severity: FinancialReminderSeverity
    let destination: AnalysisSummaryDestination
}

struct AnalysisNextDecision: Equatable, Sendable {
    let title: String
    let detail: String
    let actionTitle: String
    let destination: AnalysisSummaryDestination
}

enum AnalysisSummaryState: Equatable, Sendable {
    case complete
    case maintenance
    case criticalAttention
    case incomplete
}

struct AnalysisSummaryPresentation:
    Equatable,
    Sendable
{
    let state: AnalysisSummaryState
    let conclusion: String
    let currency: Currency
    let referenceDate: Date
    let ledgerRevision: Int
    let issues: [AnalysisSummaryIssue]
    let nextDecision: AnalysisNextDecision?
}

struct AnalysisSummaryPresenter: Sendable {
    private struct Candidate {
        let issue: AnalysisSummaryIssue
        let priority: Int
    }

    func present(
        report: DeterministicAnalysisReport,
        ledger: LedgerSnapshot,
        dataCompletionItems: [DataCompletionItem],
        reminders: [FinancialReminder]
    ) -> AnalysisSummaryPresentation {
        let deduplicatedReminders =
            AttentionItemDeduplicator.reminders(
                reminders,
                dataCompletionItems:
                    dataCompletionItems
            )
        var candidates = dataCompletionItems.map {
            candidate(
                from: $0,
                ledgerRevision:
                    report.snapshot.ledgerRevision
            )
        }
        candidates.append(contentsOf: deduplicatedReminders.map {
            candidate(
                from: $0,
                ledger: ledger,
                ledgerRevision:
                    report.snapshot.ledgerRevision
            )
        })
        candidates.sort {
            if $0.priority != $1.priority {
                return $0.priority < $1.priority
            }
            return $0.issue.id < $1.issue.id
        }
        let issues = Array(
            candidates.prefix(3).map(\.issue)
        )
        let blockingCount = dataCompletionItems.count {
            $0.requirement == .blocking
        }
        let criticalCount = candidates.count {
            $0.issue.severity == .critical
        }
        let state = state(
            blockingCount: blockingCount,
            criticalCount: criticalCount,
            totalIssueCount: candidates.count
        )
        let conclusion = conclusion(
            ledger: ledger,
            referenceDate: report.snapshot.referenceDate,
            blockingCount: blockingCount,
            criticalCount: criticalCount,
            totalIssueCount: candidates.count
        )
        let nextDecision: AnalysisNextDecision? =
            candidates.isEmpty
            ? AnalysisNextDecision(
                title: "查看长期财富与退休覆盖",
                detail:
                    "当前没有需要优先处理的问题。下一项有价值的决策，是检查长期情景能否覆盖规划年限与退休目标。",
                actionTitle: "查看长期财富",
                destination: .longTermPlanning
            )
            : nil

        return AnalysisSummaryPresentation(
            state: state,
            conclusion: conclusion,
            currency: report.snapshot.reportingCurrency,
            referenceDate:
                report.snapshot.referenceDate,
            ledgerRevision:
                report.snapshot.ledgerRevision,
            issues: issues,
            nextDecision: nextDecision
        )
    }

    private func state(
        blockingCount: Int,
        criticalCount: Int,
        totalIssueCount: Int
    ) -> AnalysisSummaryState {
        if blockingCount > 0 {
            return .incomplete
        }
        if criticalCount > 0 {
            return .criticalAttention
        }
        if totalIssueCount > 0 {
            return .maintenance
        }
        return .complete
    }

    private func candidate(
        from item: DataCompletionItem,
        ledgerRevision: Int
    ) -> Candidate {
        let unavailable = item.affectedResults
            .joined(separator: "、")
        let issue = AnalysisSummaryIssue(
            id: "data:\(item.id)",
            title: item.title,
            status:
                "\(item.requirement.title) · \(item.status.title)",
            actualImpact:
                "\(unavailable) 暂不可用或可信度受限；缺失金额不会被解释为 0。\(item.detail)",
            actionTitle: item.actionTitle,
            completionCondition:
                item.completionCondition,
            localEvidence:
                "本地账本修订 \(ledgerRevision)：仍缺 \(item.missingFields.joined(separator: "、"))。",
            severity: item.urgency,
            destination: .dataCompletion(
                DataCompletionItemID(item.id)
            )
        )
        return Candidate(
            issue: issue,
            priority:
                severityPriority(item.urgency) * 10
                + (
                    item.requirement == .blocking
                        ? 0 : 2
                )
        )
    }

    private func candidate(
        from reminder: FinancialReminder,
        ledger: LedgerSnapshot,
        ledgerRevision: Int
    ) -> Candidate {
        let actionStatus =
            FinancialActionStatus.status(
                for: reminder.kind
            )
        let dueEvidence = reminder.dueDate.map {
            "，规则日期 \(dateText($0))"
        } ?? ""
        let issue = AnalysisSummaryIssue(
            id: "reminder:\(reminder.id)",
            title: reminder.title,
            status: actionStatus.title,
            actualImpact: reminder.detail,
            actionTitle: actionTitle(
                for: actionStatus
            ),
            completionCondition:
                completionCondition(
                    for: actionStatus
                ),
            localEvidence:
                "本地确定性规则基于账本修订 \(ledgerRevision) 触发\(dueEvidence)。",
            severity: reminder.severity,
            destination: .workspaceTarget(
                FinancialReminderNavigation
                    .target(
                        for: reminder,
                        ledger: ledger
                    )
            )
        )
        return Candidate(
            issue: issue,
            priority:
                severityPriority(
                    reminder.severity
                ) * 10 + 1
        )
    }

    private func conclusion(
        ledger: LedgerSnapshot,
        referenceDate: Date,
        blockingCount: Int,
        criticalCount: Int,
        totalIssueCount: Int
    ) -> String {
        let netWorth = DashboardPresenter()
            .present(
                ledger,
                referenceDate: referenceDate
            ).netWorth
        switch netWorth {
        case let .available(value):
            let amount = MoneyFormatter().string(
                from: value
            )
            if blockingCount > 0 {
                return "当前可确认净资产为 \(amount)，但有 \(blockingCount) 项关键数据未完整；缺失部分不按 0 处理，只保留可可靠计算的结论。"
            }
            if criticalCount > 0 {
                return "当前净资产为 \(amount)，有 \(criticalCount) 项需要优先处理的本地事实。"
            }
            if totalIssueCount > 0 {
                return "当前净资产为 \(amount)，核心结论可用；另有 \(totalIssueCount) 项增强或维护事项可按计划处理。"
            }
            return "当前净资产为 \(amount)，核心数据和本地结论可用，暂无需优先处理的问题。"
        case .unavailable:
            return "当前净资产暂不可用；缺失的估值或汇率不会按 0 处理，其他有独立证据的本地结论仍会保留。"
        }
    }

    private func severityPriority(
        _ severity: FinancialReminderSeverity
    ) -> Int {
        switch severity {
        case .critical: 0
        case .warning: 1
        case .info: 2
        }
    }

    private func actionTitle(
        for status: FinancialActionStatus
    ) -> String {
        switch status {
        case .pendingUpdate: "更新事实"
        case .needsData: "补充数据"
        case .pendingConfirmation: "确认状态"
        case .needsAttention: "查看影响"
        case .pendingDecision: "作出决定"
        case .recalculationRecommended:
            "重新测算"
        }
    }

    private func completionCondition(
        for status: FinancialActionStatus
    ) -> String {
        "\(status.guidance)满足对应本地规则后，该事项会自动消失。"
    }

    private func dateText(
        _ date: FinancialDate
    ) -> String {
        String(
            format: "%04d-%02d-%02d",
            date.year,
            date.month,
            date.day
        )
    }
}
