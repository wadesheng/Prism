import Foundation

@MainActor
struct CashSafetyForecastCommand {
    let store: AppStore

    func run(
        analysisDate: FinancialDate,
        reportingCurrency: Currency,
        timeZone: TimeZone = .current,
        at generatedAt: Date
    ) async -> Bool {
        await store.generateCashSafetyForecast(
            analysisDate: analysisDate,
            reportingCurrency: reportingCurrency,
            timeZone: timeZone,
            at: generatedAt
        )
    }
}
