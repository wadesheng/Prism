import Foundation
import Observation

public enum IntelligenceAvailability: String, Equatable, Sendable {
    case available
    case partial
    case stale
    case unavailable
    case unlicensed
}

@MainActor
@Observable
final class HoldingsIntelligenceController {
    private struct ReadOperation {
        let eventID: NewsEventTargetID
        let task: Task<IntelligenceState?, Error>
    }

    let store: AppStore
    private(set) var isRefreshing = false
    private(set) var lastErrorMessage: String?
    private(set) var lastRefreshAt: Date?
    private(set) var readNewsEventIDs: Set<NewsEventTargetID> = []

    var snapshot: NewsSnapshot? {
        guard let storedSnapshot,
              storedSnapshot.ledgerRevision == store.snapshot?.revision else { return nil }
        return storedSnapshot
    }

    var latestBrief: DailyBrief? {
        guard let snapshot, let storedBrief,
              storedBrief.ledgerRevision == snapshot.ledgerRevision,
              storedBrief.newsSnapshotRevision == snapshot.revision else { return nil }
        return storedBrief
    }

    var status: IntelligenceAvailability {
        if storedSnapshot != nil, snapshot == nil { return .stale }
        return storedStatus
    }

    @ObservationIgnored private var service: any HoldingsIntelligenceManaging
    @ObservationIgnored private let serviceFactory: @Sendable ([NewsSourceDescriptor])
        -> any HoldingsIntelligenceManaging
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private let timeZone: @Sendable () -> TimeZone
    @ObservationIgnored private let refreshInterval: TimeInterval
    @ObservationIgnored private let diagnosticsRecorder: LocalDiagnosticsRecordingHandler?
    private var storedSnapshot: NewsSnapshot?
    private var storedBrief: DailyBrief?
    private var storedStatus: IntelligenceAvailability = .unavailable
    @ObservationIgnored private var scheduleTask: Task<Void, Never>?
    @ObservationIgnored private var activeOperationTask: Task<Void, Never>?
    @ObservationIgnored private var activeOperationID: UUID?
    @ObservationIgnored private var readOperations: [UUID: ReadOperation] = [:]
    @ObservationIgnored private var serviceToken = UUID()
    @ObservationIgnored private var refreshAllowed = true
    private var storedStateRevision: Int?
    private var persistedReadNewsEventIDs: Set<NewsEventTargetID> = []

    init(
        store: AppStore,
        service: any HoldingsIntelligenceManaging,
        serviceFactory: @escaping @Sendable ([NewsSourceDescriptor])
            -> any HoldingsIntelligenceManaging,
        clock: any AppClock = SystemAppClock(),
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        diagnosticsRecorder: LocalDiagnosticsRecordingHandler? = nil,
        refreshInterval: TimeInterval = 21_600
    ) {
        self.store = store
        self.service = service
        self.serviceFactory = serviceFactory
        self.clock = clock
        self.timeZone = timeZone
        self.diagnosticsRecorder = diagnosticsRecorder
        self.refreshInterval = max(60, refreshInterval)
    }

    func restore() async throws {
        guard let state = try await service.loadState() else { return }
        publish(state)
        lastErrorMessage = nil
    }

    func markRead(_ id: NewsEventTargetID) async {
        guard refreshAllowed,
              storedSnapshot?.items.contains(where: { $0.id == id.rawValue }) == true,
              !readNewsEventIDs.contains(id) else { return }
        let operationID = UUID()
        let activeService = service
        let task = Task {
            try await activeService.markRead(newsItemID: id.rawValue)
        }
        readOperations[operationID] = ReadOperation(eventID: id, task: task)
        readNewsEventIDs.insert(id)
        let result = await task.result
        readOperations[operationID] = nil
        switch result {
        case .success(let state?):
            publish(state)
        case .success(nil):
            break
        case .failure:
            lastErrorMessage = "已读状态未能保存；资讯内容未受影响。"
        }
        reconcileReadEventIDs()
    }

    func refresh() async {
        await refresh(force: true)
    }

    func replaceSources(_ sources: [NewsSourceDescriptor]) async {
        serviceToken = UUID()
        await cancelAndAwaitActiveOperation(invalidate: false)
        await drainReadOperations()
        service = serviceFactory(sources)
        storedSnapshot = nil
        storedBrief = nil
        storedStatus = .unavailable
        lastRefreshAt = nil
        lastErrorMessage = nil
    }

    func startScheduling() {
        refreshAllowed = true
        guard scheduleTask == nil else { return }
        scheduleTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh(force: false)
                do {
                    guard let interval = self?.refreshInterval else { return }
                    try await Task.sleep(for: .seconds(interval))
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
        serviceToken = UUID()
        await cancelAndAwaitActiveOperation(invalidate: false)
        await drainReadOperations()
    }

    private func refresh(force: Bool) async {
        guard refreshAllowed else { return }
        if let activeOperationTask {
            await activeOperationTask.value
            return
        }
        let operationID = UUID()
        let token = serviceToken
        let activeService = service
        activeOperationID = operationID
        isRefreshing = true
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performRefresh(service: activeService, token: token, force: force)
        }
        activeOperationTask = task
        await task.value
        finishOperation(ifCurrent: operationID)
    }

    private func performRefresh(
        service: any HoldingsIntelligenceManaging,
        token: UUID,
        force: Bool
    ) async {
        guard token == serviceToken,
              !Task.isCancelled,
              let ledger = store.snapshot else {
            if store.snapshot == nil { lastErrorMessage = "本地账本尚未载入。" }
            if token == serviceToken, store.snapshot == nil {
                await diagnosticsRecorder?(
                    .dailyBriefGenerated,
                    .failed,
                    .validationFailed
                )
            }
            return
        }
        do {
            let exposures = try ExposureIndex(
                snapshot: ledger,
                confirmedMetadata: [],
                enabledMacroTopics: Set(MacroTopic.allCases)
            )
            let result = try await service.refresh(
                exposures: exposures,
                timeZone: timeZone(),
                now: clock.now(),
                force: force
            )
            try Task.checkCancellation()
            guard token == serviceToken,
                  store.snapshot?.revision == exposures.ledgerRevision,
                  result.snapshot.ledgerRevision == exposures.ledgerRevision else { return }
            publish(result.state)
            lastErrorMessage = nil
            await diagnosticsRecorder?(
                .dailyBriefGenerated,
                .succeeded,
                nil
            )
        } catch is CancellationError {
            return
        } catch {
            guard token == serviceToken else { return }
            storedStatus = storedSnapshot == nil ? .unavailable : .partial
            lastErrorMessage = "资讯刷新失败；已保留上次成功的本地内容。"
            await diagnosticsRecorder?(
                .dailyBriefGenerated,
                .failed,
                .providerUnavailable
            )
        }
    }

    private static func availability(for snapshot: NewsSnapshot) -> IntelligenceAvailability {
        if snapshot.failedSourceCount > 0 {
            return snapshot.coverage.successfulSourceCount > 0 ? .partial : .unavailable
        }
        if snapshot.sourceResults.allSatisfy({ $0.status == .disabled }) {
            return .unlicensed
        }
        return .available
    }

    private func publish(_ state: IntelligenceState) {
        guard storedStateRevision.map({ state.revision >= $0 }) ?? true else { return }
        storedStateRevision = state.revision
        storedSnapshot = state.snapshot
        storedBrief = state.snapshot.flatMap { snapshot in
            state.briefs
                .filter {
                    $0.ledgerRevision == snapshot.ledgerRevision
                        && $0.newsSnapshotRevision == snapshot.revision
                }
                .max {
                    if $0.generatedAt != $1.generatedAt {
                        return $0.generatedAt < $1.generatedAt
                    }
                    return $0.revision < $1.revision
                }
        }
        storedStatus = state.snapshot.map(Self.availability) ?? .unavailable
        lastRefreshAt = state.updatedAt
        readNewsEventIDs = Set(
            state.readEventIDs.map(NewsEventTargetID.init(rawValue:))
        )
        persistedReadNewsEventIDs = readNewsEventIDs
        reconcileReadEventIDs()
    }

    private func reconcileReadEventIDs() {
        readNewsEventIDs = persistedReadNewsEventIDs.union(
            readOperations.values.map(\.eventID)
        )
    }

    private func drainReadOperations() async {
        while !readOperations.isEmpty {
            let tasks = readOperations.values.map(\.task)
            for task in tasks { _ = await task.result }
            await Task.yield()
        }
    }

    private func cancelAndAwaitActiveOperation(invalidate: Bool = true) async {
        if invalidate { serviceToken = UUID() }
        guard let task = activeOperationTask else { return }
        let operationID = activeOperationID
        task.cancel()
        await task.value
        if let operationID { finishOperation(ifCurrent: operationID) }
    }

    private func finishOperation(ifCurrent operationID: UUID) {
        guard activeOperationID == operationID else { return }
        activeOperationID = nil
        activeOperationTask = nil
        isRefreshing = false
    }
}
