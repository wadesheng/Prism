import Foundation

@MainActor
struct CashSafetyForecastCommand {
    let store: AppStore

    func run(
        analysisDate: FinancialDate,
        reportingCurrency: Currency,
        at generatedAt: Date
    ) async -> Bool {
        await store.generateCashSafetyForecast(
            analysisDate: analysisDate,
            reportingCurrency: reportingCurrency,
            at: generatedAt
        )
    }
}
