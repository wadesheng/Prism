import Foundation
import Observation

enum MarketQuoteAccess: Sendable {
    case configured
    case unlicensed
}

@MainActor
@Observable
final class MarketDataController {
    let store: AppStore
    private(set) var proposal: MarketRefreshProposal?
    private(set) var isRefreshing = false
    private(set) var lastErrorMessage: String?
    private(set) var lastRefreshAt: Date?

    @ObservationIgnored private var service: MarketRefreshService
    @ObservationIgnored private var quoteAccess: MarketQuoteAccess
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private let refreshInterval: TimeInterval
    @ObservationIgnored private let diagnosticsRecorder: LocalDiagnosticsRecordingHandler?
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?
    @ObservationIgnored private var activeOperationTask: Task<Void, Never>?
    @ObservationIgnored private var activeOperationID: UUID?
    @ObservationIgnored private var serviceToken = UUID()
    @ObservationIgnored private var refreshAllowed = true

    init(
        store: AppStore,
        service: MarketRefreshService,
        quoteAccess: MarketQuoteAccess = .configured,
        clock: any AppClock = SystemAppClock(),
        diagnosticsRecorder: LocalDiagnosticsRecordingHandler? = nil,
        refreshInterval: TimeInterval = TimeInterval(
            ProviderDescriptor.maximumTTLSeconds
        )
    ) {
        self.store = store
        self.service = service
        self.quoteAccess = quoteAccess
        self.clock = clock
        self.diagnosticsRecorder = diagnosticsRecorder
        self.refreshInterval = max(1, refreshInterval)
    }

    var presentation: MarketDataPresentation? {
        guard let snapshot = store.snapshot else { return nil }
        return MarketDataPresentation.make(
            snapshot: snapshot,
            proposal: proposal,
            now: clock.now()
        )
    }

    var nextRefreshDeadline: Date? {
        guard let proposal else { return nil }
        var deadlines = [proposal.generatedAt.addingTimeInterval(refreshInterval)]
        deadlines.append(contentsOf: proposal.valuationUpdates.map(\.freshThrough))
        deadlines.append(contentsOf: proposal.fxRateUpdates.map(\.freshThrough))
        deadlines.append(
            contentsOf: proposal.valuationUpdates.compactMap(\.licenseValidThrough)
        )
        deadlines.append(
            contentsOf: proposal.fxRateUpdates.compactMap(\.licenseValidThrough)
        )
        deadlines.append(
            contentsOf: proposal.staleQuoteFallbacks.compactMap(\.licenseValidThrough)
        )
        deadlines.append(
            contentsOf: proposal.staleFXFallbacks.compactMap(\.licenseValidThrough)
        )
        return deadlines.min()
    }

    func refreshIsDue(at date: Date) -> Bool {
        guard let proposal else { return true }
        guard proposalMatchesCurrentLedger(proposal) else { return true }
        return nextRefreshDeadline.map { date >= $0 } ?? true
    }

    @discardableResult
    func replaceService(
        _ service: MarketRefreshService,
        quoteAccess: MarketQuoteAccess,
        if shouldApply: @escaping @MainActor () -> Bool = { true }
    ) async -> Bool {
        await cancelAndAwaitActiveOperation(invalidateBeforeAwait: false)
        guard shouldApply() else { return false }
        self.service = service
        self.quoteAccess = quoteAccess
        proposal = nil
        lastRefreshAt = nil
        lastErrorMessage = nil
        return true
    }

    func reloadLedgerAndRefresh() async {
        await cancelAndAwaitActiveOperation()
        guard refreshAllowed else { return }
        await startOperation { [weak self] token in
            guard let self else { return }
            await self.performReloadAndRefresh(serviceToken: token)
        }
    }

    func refresh() async {
        guard refreshAllowed else { return }
        if let activeOperationTask {
            await activeOperationTask.value
            return
        }
        await startOperation { [weak self] token in
            guard let self else { return }
            await self.performRefresh(serviceToken: token)
        }
    }

    func startScheduling() {
        refreshAllowed = true
        guard scheduleTask == nil else { return }
        scheduleTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshIfNeeded()
                guard !Task.isCancelled,
                      let delay = self?.secondsUntilNextRefresh() else { return }
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
            }
        }
    }

    func stopScheduling() async {
        refreshAllowed = false
        scheduleTask?.cancel()
        scheduleTask = nil
        await cancelAndAwaitActiveOperation()
    }

    private func startOperation(
        _ operation: @escaping @MainActor @Sendable (UUID) async -> Void
    ) async {
        let operationID = UUID()
        let token = serviceToken
        activeOperationID = operationID
        isRefreshing = true
        let task = Task {
            await operation(token)
        }
        activeOperationTask = task
        await task.value
        finishOperation(ifCurrent: operationID)
    }

    private func performReloadAndRefresh(serviceToken token: UUID) async {
        await store.load()
        do {
            try Task.checkCancellation()
            guard token == serviceToken else { return }
        } catch {
            return
        }
        guard case .loaded = store.loadState, store.snapshot != nil else {
            lastErrorMessage = store.lastError?.userFacingDescription
                ?? "本地账本尚未载入。"
            await diagnosticsRecorder?(
                .marketDataRefreshed,
                .failed,
                .validationFailed
            )
            return
        }
        await performRefresh(serviceToken: token)
    }

    private func performRefresh(serviceToken token: UUID) async {
        guard token == serviceToken,
              !Task.isCancelled,
              let snapshot = store.snapshot else {
            if token == serviceToken, store.snapshot == nil {
                lastErrorMessage = "本地账本尚未载入。"
                await diagnosticsRecorder?(
                    .marketDataRefreshed,
                    .failed,
                    .validationFailed
                )
            }
            return
        }
        let activeService = service
        let activeQuoteAccess = quoteAccess
        do {
            var refreshed = try await activeService.refresh(
                snapshot: snapshot,
                now: clock.now()
            )
            try Task.checkCancellation()
            guard token == serviceToken else { return }
            if activeQuoteAccess == .unlicensed,
               snapshot.portfolio.activeAssets.contains(where: {
                   $0.instrumentIdentifier != nil
               }),
               !refreshed.issues.contains(.quoteProvider(.licenseNotPermitted)) {
                refreshed = MarketRefreshProposal(
                    ledgerRevision: refreshed.ledgerRevision,
                    generatedAt: refreshed.generatedAt,
                    valuationUpdates: refreshed.valuationUpdates,
                    fxRateUpdates: refreshed.fxRateUpdates,
                    stockNameUpdates:
                        refreshed.stockNameUpdates,
                    issues: refreshed.issues + [
                        .quoteProvider(.licenseNotPermitted)
                    ],
                    staleQuoteFallbacks: refreshed.staleQuoteFallbacks,
                    staleFXFallbacks: refreshed.staleFXFallbacks
                )
            }
            try Task.checkCancellation()
            guard token == serviceToken else { return }
            if !refreshed.valuationUpdates.isEmpty
                || !refreshed.fxRateUpdates.isEmpty
                || !refreshed.stockNameUpdates.isEmpty {
                guard await store.applyMarketData(refreshed) else {
                    guard token == serviceToken else { return }
                    lastErrorMessage = store.lastError?.userFacingDescription
                        ?? "行情已获取，但未能安全写入本地账本。"
                    await diagnosticsRecorder?(
                        .marketDataRefreshed,
                        .failed,
                        .storageUnavailable
                    )
                    return
                }
            }
            try Task.checkCancellation()
            guard token == serviceToken else { return }
            proposal = refreshed
            lastRefreshAt = refreshed.generatedAt
            lastErrorMessage = nil
            await diagnosticsRecorder?(
                .marketDataRefreshed,
                .succeeded,
                nil
            )
        } catch is CancellationError {
            return
        } catch {
            guard token == serviceToken else { return }
            lastErrorMessage = "行情刷新失败，现有账本数据未被更改。"
            await diagnosticsRecorder?(
                .marketDataRefreshed,
                .failed,
                .providerUnavailable
            )
        }
    }

    private func refreshIfNeeded() async {
        if refreshIsDue(at: clock.now()) {
            await refresh()
        }
    }

    private func secondsUntilNextRefresh() -> TimeInterval {
        guard let deadline = nextRefreshDeadline else {
            return max(60, min(300, refreshInterval))
        }
        return max(1, deadline.timeIntervalSince(clock.now()))
    }

    private func proposalMatchesCurrentLedger(
        _ proposal: MarketRefreshProposal
    ) -> Bool {
        guard let revision = store.snapshot?.revision else { return false }
        let containsAppliedUpdates = !proposal.valuationUpdates.isEmpty
            || !proposal.fxRateUpdates.isEmpty
            || !proposal.stockNameUpdates.isEmpty
        if containsAppliedUpdates {
            guard proposal.ledgerRevision < Int.max else { return false }
            return revision == proposal.ledgerRevision + 1
        }
        return revision == proposal.ledgerRevision
    }

    private func cancelAndAwaitActiveOperation(
        invalidateBeforeAwait: Bool = true
    ) async {
        if invalidateBeforeAwait {
            serviceToken = UUID()
        }
        guard let task = activeOperationTask else {
            if !invalidateBeforeAwait {
                serviceToken = UUID()
            }
            return
        }
        let operationID = activeOperationID
        task.cancel()
        await task.value
        if !invalidateBeforeAwait {
            serviceToken = UUID()
        }
        if let operationID {
            finishOperation(ifCurrent: operationID)
        }
    }

    private func finishOperation(ifCurrent operationID: UUID) {
        guard activeOperationID == operationID else { return }
        activeOperationID = nil
        activeOperationTask = nil
        isRefreshing = false
    }
}
