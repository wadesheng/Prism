import Foundation

enum DevelopmentAnalysisFixture {
    static let environmentKey = "PRISM_LOAD_COMPLETE_ANALYSIS_FIXTURE"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var didResetLedger = false
    nonisolated(unsafe) private static var didResetHistory = false

    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment[environmentKey] == "1"
    }

    @MainActor
    static func resetLedgerIfRequested(in store: AppStore) async {
        guard consumeLedgerReset(),
              let snapshot = try? PreviewData.completeAnalysisSnapshot() else { return }
        _ = await store.restoreLedger(from: snapshot)
    }

    static func consumeHistoryReset() -> Bool {
        guard isEnabled else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard !didResetHistory else { return false }
        didResetHistory = true
        return true
    }

    private static func consumeLedgerReset() -> Bool {
        guard isEnabled else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard !didResetLedger else { return false }
        didResetLedger = true
        return true
    }
}
