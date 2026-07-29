import CoreGraphics
import Foundation

struct LongTermWealthChartAxisPresentation: Equatable, Sendable {
    static let annualTableYearColumnWidth:
        CGFloat = 112
    static let annualTableAmountColumnWidth:
        CGFloat = 100
    static let annualTableColumnSpacing:
        CGFloat = 8
    static let annualTableMinimumWidth =
        annualTableYearColumnWidth
        + annualTableAmountColumnWidth * 3
        + annualTableColumnSpacing * 4

    let yearToAge: [Int: Int]
    let currencyCode: String

    init(yearToAge: [Int: Int], currency: Currency) {
        self.yearToAge = yearToAge
        currencyCode = currency.isoCode
    }

    var yearDomain: ClosedRange<Int> {
        guard let first = yearToAge.keys.min(),
              let last = yearToAge.keys.max() else {
            return 0...1
        }
        return first == last ? (first - 1)...(last + 1) : first...last
    }

    var yearTicks: [Int] {
        guard let first = yearToAge.keys.min(),
              let last = yearToAge.keys.max() else {
            return []
        }
        guard first < last else { return [first] }
        let span = last - first
        let targetStep = max(1, Int(ceil(Double(span) / 6)))
        let step = [1, 2, 5, 10, 20, 50, 100]
            .first(where: { $0 >= targetStep }) ?? targetStep
        var ticks = Array(stride(from: first, through: last, by: step))
        if ticks.last != last {
            ticks.append(last)
        }
        return ticks
    }

    func longTermChartYearLabel(_ year: Int) -> String {
        guard let age = yearToAge[year] else { return String(year) }
        return "\(year)\n\(age)岁"
    }

    static func annualTableLabel(
        year: Int,
        age: Int
    ) -> String {
        "\(year) / \(age)岁"
    }

    func longTermChartAmountLabel(_ amount: Double) -> String {
        guard amount.isFinite else { return "—" }
        let magnitude = abs(amount)
        if magnitude >= 100_000_000 {
            return "\(decimalText(amount / 100_000_000))亿"
        }
        if magnitude >= 10_000 {
            return "\(decimalText(amount / 10_000))万"
        }
        return decimalText(amount)
    }

    var amountAxisNote: String {
        "纵轴：净资产（\(currencyCode)，金额按元/万/亿自动换算）"
    }

    static let timeAxisNote = "横轴：年份（年龄）；虚线标记退休年份"
    static let seriesNote =
        "名义净资产未扣除通胀；实际购买力已按情景通胀折算。曲线基于冻结假设推演，不代表市场预测或保证结果。"

    private func decimalText(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
