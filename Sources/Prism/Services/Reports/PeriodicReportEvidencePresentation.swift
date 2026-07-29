import Foundation

struct PeriodicReportEvidencePresentation:
    Equatable,
    Sendable
{
    static let incompleteCashSafetyNotice =
        "这份报告的现金预测证据不完整，因此不显示最低余额和资金不足结论；旧版本中曾保存的相关数值也会隐藏。补齐数据后请生成新报告，旧报告不会被改写。"
    static let incompleteLongTermNotice =
        "这份报告的长期投影证据不完整，因此不显示退休覆盖和资金不足结论；旧版本中曾保存的相关数值也会隐藏。补齐数据并重新投影后请生成新报告，旧报告不会被改写。"

    let cashSafetyFact: PeriodicCashSafetyFact?
    let longTermFact: PeriodicLongTermFact?
    let cashSafetyNotice: String?
    let longTermNotice: String?

    init(report: PeriodicReport) {
        let gaps = Set(report.intrinsicDataGaps)
        let cashSafetyIsIncomplete =
            gaps.contains(
                .cashSafetyForecastIncomplete
            )
        let longTermIsIncomplete =
            gaps.contains(
                .longTermProjectionIncomplete
            )

        cashSafetyFact =
            cashSafetyIsIncomplete
                ? nil
                : report.cashSafetyFact
        longTermFact =
            longTermIsIncomplete
                ? nil
                : report.longTermFact
        cashSafetyNotice =
            cashSafetyIsIncomplete
                ? Self.incompleteCashSafetyNotice
                : nil
        longTermNotice =
            longTermIsIncomplete
                ? Self.incompleteLongTermNotice
                : nil
    }
}
