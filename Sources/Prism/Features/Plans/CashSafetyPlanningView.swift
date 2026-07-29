import SwiftUI

enum CashSafetyRecoveryDestination:
    Equatable,
    Hashable,
    Sendable
{
    case financialReview
    case assetValuation(UUID)
    case marketDataSettings
}

struct CashSafetyRecoveryPresenter:
    Sendable
{
    func destinations(
        for gaps: [CashSafetyForecastGap]
    ) -> [CashSafetyRecoveryDestination] {
        var needsFinancialReview = false
        var needsMarketData = false
        var assetIDs = Set<UUID>()

        for gap in gaps {
            switch gap {
            case .missingMonthEndBaseline,
                 .incompleteMonthEndBaseline,
                 .staleMonthEndBaseline:
                needsFinancialReview = true
            case let .missingCashValuation(assetID),
                 let .staleCashEvidence(assetID):
                assetIDs.insert(assetID)
            case .missingExchangeRate,
                 .missingEventExchangeRate:
                needsMarketData = true
            }
        }

        var destinations:
            [CashSafetyRecoveryDestination] = []
        if needsFinancialReview {
            destinations.append(.financialReview)
        }
        destinations.append(
            contentsOf: assetIDs
                .sorted {
                    $0.uuidString
                        < $1.uuidString
                }
                .map {
                    .assetValuation($0)
                }
        )
        if needsMarketData {
            destinations.append(
                .marketDataSettings
            )
        }
        return destinations
    }
}

struct CashSafetyReviewPeriodResolver:
    Sendable
{
    func previousClosedMonth(
        before referenceDate: Date,
        timeZone: TimeZone
    ) -> FinancialReviewPeriod? {
        var calendar =
            Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let currentMonth =
                calendar.dateInterval(
                    of: .month,
                    for: referenceDate
                ),
              let previousMonthEnd =
                calendar.date(
                    byAdding: .day,
                    value: -1,
                    to: currentMonth.start
                ),
              let previousMonth =
                calendar.dateInterval(
                    of: .month,
                    for: previousMonthEnd
                ),
              let start =
                FinancialDate.businessDate(
                    from: previousMonth.start,
                    timeZone: timeZone
                ),
              let end =
                FinancialDate.businessDate(
                    from: previousMonthEnd,
                    timeZone: timeZone
                ) else {
            return nil
        }
        return try? FinancialReviewPeriod(
            start: start,
            end: end
        )
    }
}

struct CashSafetyPlanningView: View {
    let store: AppStore
    let snapshot: LedgerSnapshot
    let referenceDate: Date
    let openCashEvents: () -> Void
    let openFinancialReview: () -> Void
    let openAssetValuation: (UUID) -> Void

    @State private var isGenerating = false
    private let moneyFormatter =
        MoneyFormatter()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(
                        alignment: .leading,
                        spacing: 5
                    ) {
                        Text("未来 90 天现金安全")
                            .font(
                                .title2.weight(
                                    .semibold
                                )
                            )
                        Text(
                            "在计划工作区统一维护现金事项、生成预测并处理逐账户资金缺口。"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(
                        "管理现金事项",
                        action: openCashEvents
                    )
                    Button {
                        generateForecast()
                    } label: {
                        if isGenerating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label(
                                forecastActionTitle,
                                systemImage:
                                    "arrow.clockwise"
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        isGenerating
                            || forecastNeedsEvidence
                    )
                }

                switch forecastAvailability {
                case .current(let forecast):
                    forecastContent(forecast)
                case .incomplete(let forecast):
                    incompleteForecastContent(
                        forecast
                    )
                case .stale:
                    staleForecastContent
                case .missing:
                    ContentUnavailableView(
                        "尚未生成现金安全预测",
                        systemImage:
                            "calendar.badge.exclamationmark",
                        description: Text(
                            "先记录未来 90 天的一次性或周期现金事项，再基于当前可用现金生成确定性区间。"
                        )
                    )
                    .frame(
                        maxWidth: .infinity,
                        minHeight: 260
                    )
                    .analysisSurface()
                }
            }
            .padding(24)
            .frame(
                maxWidth: 980,
                alignment: .leading
            )
            .frame(maxWidth: .infinity)
        }
    }

    private var forecastAvailability:
        CashSafetyForecastAvailability {
        CashSafetyForecastSelector()
            .availability(
                in: snapshot,
                referenceDate: referenceDate
            )
    }

    private var forecastActionTitle: String {
        switch forecastAvailability {
        case .stale:
            return "重新计算预测"
        case .incomplete:
            return "请先补齐证据"
        case .current, .missing:
            return "生成预测"
        }
    }

    private var forecastNeedsEvidence: Bool {
        if case .incomplete =
            forecastAvailability {
            return true
        }
        return false
    }

    private func incompleteForecastContent(
        _ forecast: CashSafetyForecast
    ) -> some View {
        VStack(
            alignment: .leading,
            spacing: 16
        ) {
            ContentUnavailableView {
                Label(
                    "预测证据不完整",
                    systemImage:
                        "exclamationmark.triangle"
                )
            } description: {
                Text(
                    "有 \(forecast.gaps.count) 项现金估值、汇率或月末基线证据缺口。缺失的流入、流出或余额不会按 0 处理，因此暂不显示最低余额、资金不足日期或“未见不足”结论。请按下方入口补齐；数据更新后再重新计算。"
                )
            } actions: {
                ForEach(
                    CashSafetyRecoveryPresenter()
                        .destinations(
                            for: forecast.gaps
                        ),
                    id: \.self
                ) { destination in
                    recoveryControl(destination)
                }
            }
            .frame(
                maxWidth: .infinity,
                minHeight: 220
            )
            .analysisSurface()
            gapBlock(forecast)
        }
    }

    @ViewBuilder
    private func recoveryControl(
        _ destination:
            CashSafetyRecoveryDestination
    ) -> some View {
        switch destination {
        case .financialReview:
            Button("开始或继续上月财务复核") {
                openFinancialReview()
            }
            .buttonStyle(.borderedProminent)
        case let .assetValuation(assetID):
            Button(
                "更新“\(assetName(assetID))”估值"
            ) {
                openAssetValuation(assetID)
            }
            .buttonStyle(.borderedProminent)
        case .marketDataSettings:
            SettingsLink {
                Text("补充所需汇率")
            }
            .buttonStyle(.borderedProminent)
            .simultaneousGesture(
                TapGesture().onEnded {
                    SettingsNavigationRouter
                        .request(.marketData)
                }
            )
        }
    }

    private var staleForecastContent: some View {
        ContentUnavailableView {
            Label(
                "预测已过期",
                systemImage:
                    "exclamationmark.arrow.triangle.2.circlepath"
            )
        } description: {
            Text(
                "现金事项、报告币种、账本版本或预测日期已经变化。旧预测不再作为当前现金安全结论。"
            )
        } actions: {
            Button("重新计算现金预测") {
                generateForecast()
            }
            .buttonStyle(.borderedProminent)
            .disabled(isGenerating)
        }
        .frame(
            maxWidth: .infinity,
            minHeight: 260
        )
        .analysisSurface()
    }

    private func forecastContent(
        _ forecast: CashSafetyForecast
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(
                columns: [
                    GridItem(
                        .adaptive(minimum: 190),
                        spacing: 10
                    ),
                ],
                spacing: 10
            ) {
                metric(
                    title: "90 天最低余额",
                    value: cashRange(
                        lower:
                            forecast.minimumLowerBalance,
                        upper:
                            forecast.minimumUpperBalance
                    ),
                    detail: financialDateText(
                        forecast.minimumBalanceDate
                    )
                )
                metric(
                    title: "最早资金缺口",
                    value: forecast
                        .earliestShortfallDate
                        .map(financialDateText)
                        ?? "区间下界未低于 0",
                    detail:
                        "恰好为 0 不判定为资金缺口"
                )
                metric(
                    title: "证据",
                    value:
                        "\(forecast.eventVersionIDs.count) 个事项版本",
                    detail: baselineEvidenceText(
                        forecast.baselineID
                    )
                )
                metric(
                    title: "输入版本",
                    value:
                        "账本修订 \(forecast.sourceLedgerRevision)",
                    detail:
                        "\(financialDateText(forecast.analysisDate)) · 90 天"
                )
            }
            formulaBlock(forecast)
            unassignedBlock(forecast)
            accountForecasts(forecast)
            gapBlock(forecast)
        }
    }

    private func formulaBlock(
        _ forecast: CashSafetyForecast
    ) -> some View {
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
        .padding(16)
        .analysisSurface()
    }

    @ViewBuilder
    private func unassignedBlock(
        _ forecast: CashSafetyForecast
    ) -> some View {
        if forecast.unassignedOccurrenceCount > 0 {
            Label(
                "\(forecast.unassignedOccurrenceCount) 个未关联账户的事项，净影响区间 \(cashRange(lower: forecast.unassignedNetLowerAmount, upper: forecast.unassignedNetUpperAmount))；系统不会任意分派。",
                systemImage:
                    "tray.and.arrow.down"
            )
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func accountForecasts(
        _ forecast: CashSafetyForecast
    ) -> some View {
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
                ) { accountForecast in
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
                                    "不足 \(financialDateText($0))"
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
                    "逐账户不足只表示资金位置需要处理，不等同于总体资金不足，也不会触发自动转账。"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(16)
            .analysisSurface()
        }
    }

    @ViewBuilder
    private func gapBlock(
        _ forecast: CashSafetyForecast
    ) -> some View {
        if !forecast.gaps.isEmpty {
            VStack(
                alignment: .leading,
                spacing: 7
            ) {
                Text("数据缺口")
                    .font(.headline)
                ForEach(
                    Array(
                        forecast.gaps.enumerated()
                    ),
                    id: \.offset
                ) { _, gap in
                    Label(
                        gapText(gap),
                        systemImage:
                            "exclamationmark.triangle"
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                }
            }
            .padding(16)
            .analysisSurface()
        }
    }

    private func metric(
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
        .analysisSurface()
    }

    private func generateForecast() {
        guard let date =
                FinancialDate.businessDate(
                    from: referenceDate,
                    timeZone: .current
                ) else {
            return
        }
        isGenerating = true
        Task { @MainActor in
            _ = await CashSafetyForecastCommand(
                store: store
            ).run(
                analysisDate: date,
                reportingCurrency:
                    snapshot.reportingCurrency,
                timeZone: .current,
                at: referenceDate
            )
            isGenerating = false
        }
    }

    private func cashRange(
        lower: Money,
        upper: Money
    ) -> String {
        if lower == upper {
            return moneyFormatter.string(
                from: lower
            )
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

    private func gapText(
        _ gap: CashSafetyForecastGap
    ) -> String {
        switch gap {
        case .missingMonthEndBaseline:
            "缺少最近月末财务基线"
        case .incompleteMonthEndBaseline:
            "最近月末基线不完整"
        case .staleMonthEndBaseline:
            "最近月末基线已超过 45 天"
        case let .missingCashValuation(assetID):
            "现金资产“\(assetName(assetID))”缺少估值"
        case let .staleCashEvidence(assetID):
            "现金资产“\(assetName(assetID))”的证据已超过 45 天"
        case let .missingExchangeRate(
            assetID,
            currency
        ):
            "无法将现金资产“\(assetName(assetID))”的 \(currency.isoCode) 金额换算为报告币种"
        case let .missingEventExchangeRate(
            eventVersionID,
            currency
        ):
            "无法将现金事项“\(eventName(eventVersionID))”的 \(currency.isoCode) 金额换算为报告币种"
        }
    }

    private func assetName(
        _ assetID: UUID
    ) -> String {
        snapshot.portfolio.assets.first {
            $0.id == assetID
        }?.name ?? "相关资产"
    }

    private func eventName(
        _ eventVersionID: UUID
    ) -> String {
        snapshot.expectedCashEventHistory
            .versions.first {
                $0.id == eventVersionID
            }?.name ?? "相关事项"
    }

    private func baselineEvidenceText(
        _ baselineID: UUID?
    ) -> String {
        guard let baselineID else {
            return "缺少可用月末基线"
        }
        guard let baseline =
                snapshot.monthEndBaselineHistory
                    .baselines.first(
                        where: {
                            $0.id == baselineID
                        }
                    ) else {
            return "引用的历史月末基线"
        }
        return "月末基线 \(financialDateText(baseline.cutoff))"
    }
}
