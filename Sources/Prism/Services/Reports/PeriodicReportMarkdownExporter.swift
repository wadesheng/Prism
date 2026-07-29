import Foundation

enum PeriodicReportMarkdownExportError: Error, Equatable, Sendable {
    case tooLarge
}

struct PeriodicReportMarkdownExporter: Sendable {
    static let maximumBytes = 1_024 * 1_024

    func export(_ report: PeriodicReport) throws -> Data {
        var lines: [String] = []
        let evidence =
            PeriodicReportEvidencePresentation(
                report: report
            )
        lines.append("# Prism \(kindTitle(report.kind))")
        lines.append("")
        lines.append("- 报告期间：\(date(report.period.start)) 至 \(date(report.period.end))")
        lines.append("- 生成时间：\(report.generatedAt.formatted(.iso8601))")
        lines.append("- 来源账本修订：\(report.sourceLedgerRevision)")
        lines.append("- 公式版本：`\(safe(report.formulaVersion))`")
        if let baselineID = report.monthEndBaselineID {
            lines.append(
                "- 月末财务基线：`\(baselineID.uuidString)`"
            )
        } else if report.kind == .monthly {
            lines.append("- 月末财务基线：不可用")
        }
        lines.append("- 状态：\(statusTitle(report.status))")
        lines.append("")
        lines.append("## 核心指标")
        lines.append("")
        lines.append("- 总资产：\(money(report.snapshot.totalAssets))")
        lines.append("- 总负债：\(money(report.snapshot.totalLiabilities))")
        lines.append("- 净资产：\(money(report.snapshot.netWorth))")
        lines.append("- 月度净现金流：\(money(report.snapshot.netCashFlow))")
        lines.append("- 应急资金覆盖：\(decimal(report.snapshot.emergencyFundMonths, suffix: " 个月"))")
        if let notice = evidence.cashSafetyNotice {
            lines.append("")
            lines.append("## 90 天现金安全")
            lines.append("")
            lines.append("> \(notice)")
        } else if let cash = evidence.cashSafetyFact {
            lines.append("")
            lines.append("## 90 天现金安全")
            lines.append("")
            lines.append(
                "- 最低余额区间：\(money(cash.minimumLowerBalance)) – \(money(cash.minimumUpperBalance))"
            )
            lines.append(
                "- 最低余额日期：\(date(cash.minimumBalanceDate))"
            )
            lines.append(
                "- 最早总体不足：\(cash.earliestShortfallDate.map(date) ?? "未识别")"
            )
            lines.append(
                "- 受影响账户：\(cash.affectedAccountCount)"
            )
            lines.append(
                "- 预测引用：`\(cash.forecastID.uuidString)` · 来源修订 \(cash.sourceLedgerRevision) · `\(safe(cash.formulaVersion))`"
            )
            lines.append("")
            lines.append(
                "> 逐账户不足只表示资金位置需要复核，不等同于总体破产，也不假设会执行账户间转账。"
            )
        }
        if let notice = evidence.longTermNotice {
            lines.append("")
            lines.append("## 长期财富覆盖")
            lines.append("")
            lines.append("> \(notice)")
        } else if let wealth = evidence.longTermFact {
            lines.append("")
            lines.append("## 长期财富覆盖")
            lines.append("")
            lines.append(
                "- 退休时名义净资产：\(money(wealth.retirementNominalNetWorth))"
            )
            lines.append(
                "- 退休时实际购买力：\(money(wealth.retirementRealNetWorth))"
            )
            lines.append(
                "- 最早资金不足：\(wealth.earliestShortfallYear.map(String.init) ?? "未识别")"
            )
            lines.append(
                "- 终点名义 / 实际余额：\(money(wealth.endingNominalNetWorth)) / \(money(wealth.endingRealNetWorth))"
            )
            lines.append(
                "- 变化来源：\(wealth.comparisonMode.map { $0 == .assumptionChange ? "假设变化" : "财务事实变化" } ?? "无兼容对照")"
            )
            lines.append(
                "- 投影引用：`\(wealth.projectionID.uuidString)` · 情景 `\(wealth.scenarioVersionID.uuidString)` · 基线 `\(wealth.baselineID.uuidString)` · `\(safe(wealth.formulaVersion))`"
            )
            lines.append("")
            lines.append(
                "> 本节冻结引用生成时已有长期投影，不重新计算，也不对差异作市场、执行或行为归因。"
            )
        }

        if let comparison = report.comparison {
            lines.append("")
            lines.append("## 与归档基线比较")
            lines.append("")
            lines.append("- 基线报告：`\(safe(comparison.baselineReportID))`")
            lines.append("- 净资产变化：\(money(comparison.netWorthChange))")
            lines.append("- 月度净现金流变化：\(money(comparison.netCashFlowChange))")
            for goal in comparison.goalPreparedChanges {
                lines.append("- 目标“\(safe(goal.name))”已准备金额变化：\(money(goal.change))")
            }
            for allocation in comparison.allocationWeightChanges {
                lines.append("- \(categoryTitle(allocation.category))占比变化：\(percent(allocation.change))")
            }
            lines.append("")
            lines.append("> 变化来自两份归档事实的差值。没有执行记录时，Prism 不会把变化归因于市场、现金流或用户操作。")
        }

        lines.append("")
        lines.append("## 目标")
        lines.append("")
        if report.snapshot.goals.isEmpty {
            lines.append("- 尚未记录目标。")
        } else {
            for goal in report.snapshot.goals {
                lines.append("- \(safe(goal.name))：\(money(goal.preparedAmount)) / \(money(goal.targetAmount))，目标日 \(date(goal.targetDate))")
            }
        }

        lines.append("")
        lines.append("## 资产配置")
        lines.append("")
        if report.snapshot.allocations.isEmpty {
            lines.append("- 当前证据不足，无法生成类别配置。")
        } else {
            for allocation in report.snapshot.allocations {
                lines.append("- \(categoryTitle(allocation.category))：\(percent(allocation.currentWeight))（\(allocationStatus(allocation.status))）")
            }
        }

        lines.append("")
        lines.append("## 数据质量")
        lines.append("")
        lines.append("- 严重：\(report.snapshot.dataQuality.criticalCount)")
        lines.append("- 警告：\(report.snapshot.dataQuality.warningCount)")
        lines.append("- 提示：\(report.snapshot.dataQuality.infoCount)")

        lines.append("")
        lines.append("## 数据缺口")
        lines.append("")
        if report.dataGaps.isEmpty {
            lines.append("- 无已识别缺口。")
        } else {
            lines.append(contentsOf: report.dataGaps.map { "- \(gapTitle($0))" })
        }
        lines.append("")
        lines.append("---")
        lines.append("本报告由 Prism 本地确定性引擎生成，仅用于个人财务复核，不代表交易建议，也不会自动执行任何交易。")
        lines.append("此 Markdown 文件未加密，可能包含敏感财务信息；请只保存到可信位置。")
        lines.append("")

        let data = Data(lines.joined(separator: "\n").utf8)
        guard data.count <= Self.maximumBytes else {
            throw PeriodicReportMarkdownExportError.tooLarge
        }
        return data
    }

    private func kindTitle(_ kind: PeriodicReportKind) -> String {
        switch kind {
        case .monthly: "月报"
        case .quarterly: "季报"
        case .annual: "年度回顾"
        }
    }

    private func statusTitle(_ status: PeriodicReportStatus) -> String {
        switch status {
        case .complete: "完整"
        case .partial: "部分可用"
        case .supplementRequired: "需要补充数据"
        }
    }

    private func money(_ value: Money?) -> String {
        guard let value else { return "不可用" }
        return "\(NSDecimalNumber(decimal: value.amount).stringValue) \(value.currency.rawValue.uppercased())"
    }

    private func money(_ value: Money) -> String { money(Optional(value)) }

    private func decimal(_ value: Decimal?, suffix: String = "") -> String {
        guard let value else { return "不可用" }
        return NSDecimalNumber(decimal: value).stringValue + suffix
    }

    private func percent(_ value: Decimal) -> String {
        var value = value
        var hundred = Decimal(100)
        var result = Decimal()
        _ = NSDecimalMultiply(&result, &value, &hundred, .bankers)
        return NSDecimalNumber(decimal: result).stringValue + "%"
    }

    private func date(_ value: FinancialDate) -> String {
        String(format: "%04d-%02d-%02d", value.year, value.month, value.day)
    }

    private func safe(_ value: String) -> String {
        value.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
    }

    private func categoryTitle(_ category: AssetCategory) -> String {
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

    private func allocationStatus(_ status: AllocationRangeStatus) -> String {
        switch status {
        case .belowMinimum: "低于区间"
        case .withinRange: "区间内"
        case .aboveMaximum: "高于区间"
        }
    }

    private func gapTitle(_ gap: PeriodicReportDataGap) -> String {
        switch gap {
        case .baselineMissing: "缺少同类归档基线，无法计算期间变化。"
        case .netWorthUnavailable: "估值或汇率不完整，净资产不可用。"
        case .cashFlowMissing: "缺少可用现金流资料。"
        case .emergencyFundUnavailable: "应急资金覆盖不可用。"
        case .allocationUnavailable: "缺少配置策略、估值或汇率，类别配置不可用。"
        case .riskProfileMissing: "缺少风险画像。"
        case .staleData: "部分估值已过期。"
        case .criticalDataQuality: "存在严重数据质量问题。"
        case .changeAttributionUnavailable: "没有足够证据区分市场、现金流与用户操作影响。"
        case .planExecutionEvidenceMissing: "没有手工计划执行记录，无法评估执行效果。"
        case .monthEndBaselineMissing:
            "缺少兼容的月末财务基线，月末事实不可比较。"
        case .monthEndBaselineIncomplete:
            "月末财务基线覆盖不足，结果仅反映已覆盖事实。"
        case .cashSafetyForecastMissing:
            "已有现金事项，但缺少兼容的 90 天现金安全预测。"
        case .cashSafetyForecastIncomplete:
            "现金安全预测存在基线、估值或汇率缺口。"
        case .longTermProjectionMissing:
            "主要长期情景缺少兼容投影。"
        case .longTermProjectionIncomplete:
            "长期投影存在基线或换算证据缺口。"
        }
    }
}
