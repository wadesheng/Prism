import Foundation
import Observation

enum AdvisorKeyStatus: Equatable, Sendable {
    case loading, configured, missing, locked, failed
}

enum AdvisorConnectionStatus: Equatable, Sendable {
    case idle, testing, succeeded, failed(AdvisorUserError)
}

enum AdvisorGenerationStatus: Equatable, Sendable {
    case idle, generating, failed(AdvisorUserError)
}

enum AdvisorUserError: Equatable, Sendable {
    case missingKey, invalidKey, permissionDenied, rateLimitedOrQuota
    case timeout, networkUnavailable, serviceUnavailable, refusal
    case incompleteResponse, invalidResponse, staleData, secureStorage, cancelled
    case historyCapacityReached
}

@MainActor
@Observable
final class AdvisorAnalysisController {
    private struct Generation {
        let id: UInt64
        let task: Task<AdvisorReport, Error>
    }

    private struct ConnectionTest {
        let id: UInt64
        let task: Task<Void, Error>
    }

    private struct Restore {
        let id: UInt64
        let task: Task<AdvisorRestoreResult, Error>
    }

    private(set) var keyStatus: AdvisorKeyStatus = .loading
    private(set) var connectionStatus: AdvisorConnectionStatus = .idle
    private(set) var generationStatus: AdvisorGenerationStatus = .idle
    private(set) var latestReport: AdvisorReport?
    private(set) var staleMetadata: AdvisorReportMetadata?
    private(set) var analysisPreview = AdvisorAnalysisPreview(
        newsItemCount: 0,
        newsCoverage: .noBrief
    )
    private(set) var historyPage = AdvisorReportHistoryPage(
        reports: [], nextOffset: nil, totalCount: 0
    )
    private(set) var historyQuery = AdvisorReportHistoryQuery.all
    private(set) var selectedHistoryRecord: AdvisorReportHistoryRecord?
    private(set) var isDeletingHistory = false

    @ObservationIgnored private let credentials: any OpenAIAdvisorCredentialManaging
    @ObservationIgnored private let provider: any AdvisorCandidateProviding
    @ObservationIgnored private let service: any AdvisorAnalysisServicing
    @ObservationIgnored private var generation: Generation?
    @ObservationIgnored private var connectionTest: ConnectionTest?
    @ObservationIgnored private var restore: Restore?
    @ObservationIgnored private var credentialMutationTail: Task<Void, Never>?
    @ObservationIgnored private var credentialMutationTailID: UInt64?
    @ObservationIgnored private var nextOperationID: UInt64 = 0
    @ObservationIgnored private var keyPublicationID: UInt64 = 0
    @ObservationIgnored private var connectionPublicationID: UInt64 = 0
    @ObservationIgnored private var reportPublicationID: UInt64 = 0
    @ObservationIgnored private var historyPublicationID: UInt64 = 0
    @ObservationIgnored private var historySelectionPublicationID: UInt64 = 0
    @ObservationIgnored private var isLoadingHistoryPage = false
    @ObservationIgnored private var isShutdown = false
    @ObservationIgnored private var isDeletingKey = false
    @ObservationIgnored private var isCreatingBackup = false
    @ObservationIgnored private var shutdownTask: Task<Void, Never>?

    init(
        credentials: any OpenAIAdvisorCredentialManaging,
        provider: any AdvisorCandidateProviding,
        service: any AdvisorAnalysisServicing
    ) {
        self.credentials = credentials
        self.provider = provider
        self.service = service
    }

    func refreshKeyStatus() async {
        guard !isShutdown, !isDeletingKey else { return }
        let id = makeOperationID()
        keyPublicationID = id
        connectionPublicationID = id
        connectionStatus = .idle
        keyStatus = .loading
        let previous = credentialMutationTail
        let credentials = credentials
        let operation = Task<AdvisorKeyStatus, Never> {
            await previous?.value
            switch await OpenAIAdvisorCredentialBackgroundAccess.status(in: credentials) {
            case .configured: return .configured
            case .missing: return .missing
            case .locked: return .locked
            case .error: return .failed
            }
        }
        credentialMutationTail = Task { _ = await operation.value }
        credentialMutationTailID = id
        let status = await operation.value
        clearCredentialMutationTail(if: id)
        guard !isShutdown, keyPublicationID == id else { return }
        keyStatus = status
    }

    func saveKey(_ draft: String) async {
        guard !isShutdown, !isDeletingKey else { return }
        let id = makeOperationID()
        keyPublicationID = id
        connectionPublicationID = id
        connectionStatus = .idle
        keyStatus = .loading
        let previous = credentialMutationTail
        let credentials = credentials
        let operation = Task<AdvisorKeyStatus, Never> {
            await previous?.value
            do {
                try await OpenAIAdvisorCredentialBackgroundAccess.save(draft, in: credentials)
                return .configured
            } catch {
                return Self.keyStatus(for: error)
            }
        }
        credentialMutationTail = Task { _ = await operation.value }
        credentialMutationTailID = id
        let status = await operation.value
        clearCredentialMutationTail(if: id)
        guard !isShutdown, keyPublicationID == id else { return }
        keyStatus = status
        if status == .configured {
            connectionPublicationID = makeOperationID()
            connectionStatus = .idle
        }
    }

    func deleteKey() async {
        guard !isShutdown, !isDeletingKey else { return }
        isDeletingKey = true
        defer { isDeletingKey = false }
        let id = makeOperationID()
        keyPublicationID = id
        connectionPublicationID = id
        connectionStatus = .idle
        keyStatus = .loading
        let previous = credentialMutationTail
        let credentials = credentials
        let prerequisites = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.cancelGenerationForLifecycle()
            await self.cancelConnectionTest()
        }
        let operation = Task<AdvisorKeyStatus, Never> {
            await previous?.value
            await prerequisites.value
            do {
                try await OpenAIAdvisorCredentialBackgroundAccess.delete(in: credentials)
                return .missing
            } catch {
                return Self.keyStatus(for: error)
            }
        }
        credentialMutationTail = Task { _ = await operation.value }
        credentialMutationTailID = id
        let status = await operation.value
        clearCredentialMutationTail(if: id)
        guard !isShutdown, keyPublicationID == id else { return }
        keyStatus = status
        if status == .missing {
            connectionPublicationID = makeOperationID()
            connectionStatus = .idle
        }
    }

    func testConnection() async {
        guard !isShutdown, !isDeletingKey else { return }
        let operation: ConnectionTest
        if let connectionTest {
            operation = connectionTest
        } else {
            let id = makeOperationID()
            let provider = provider
            let task = Task { try await provider.testConnection() }
            operation = ConnectionTest(id: id, task: task)
            connectionTest = operation
            connectionPublicationID = id
            connectionStatus = .testing
        }
        do {
            try await operation.task.value
            let ownsSlot = connectionTest?.id == operation.id
            if ownsSlot { connectionTest = nil }
            guard !isShutdown, ownsSlot,
                  connectionPublicationID == operation.id else { return }
            connectionStatus = .succeeded
        } catch {
            let ownsSlot = connectionTest?.id == operation.id
            if ownsSlot { connectionTest = nil }
            guard !isShutdown, ownsSlot,
                  connectionPublicationID == operation.id else { return }
            connectionStatus = .failed(Self.userError(for: error))
        }
    }

    func generate() async {
        guard !isShutdown, !isDeletingKey, !isDeletingHistory,
              !isCreatingBackup else { return }
        let operation: Generation
        if let generation {
            operation = generation
        } else {
            let id = makeOperationID()
            let service = service
            let task = Task { try await service.generate() }
            operation = Generation(id: id, task: task)
            generation = operation
            reportPublicationID = id
            generationStatus = .generating
        }
        do {
            let report = try await operation.task.value
            let ownsSlot = generation?.id == operation.id
            if ownsSlot { generation = nil }
            guard !isShutdown, ownsSlot else { return }
            generationStatus = .idle
            guard reportPublicationID == operation.id else { return }
            latestReport = report
            staleMetadata = nil
            analysisPreview = AdvisorAnalysisPreview(
                newsItemCount: report.newsCoverage.selectedCount,
                newsCoverage: report.newsCoverage
            )
            await refreshHistory()
        } catch {
            guard !isShutdown, generation?.id == operation.id else { return }
            generation = nil
            let mapped = Self.userError(for: error)
            generationStatus = mapped == .cancelled ? .idle : .failed(mapped)
        }
    }

    func refreshPreview() async {
        guard !isShutdown, !isDeletingKey, generation == nil else { return }
        do {
            analysisPreview = try await service.preview()
        } catch {
            analysisPreview = AdvisorAnalysisPreview(
                newsItemCount: 0,
                newsCoverage: .unavailable
            )
        }
    }

    func refreshHistory() async {
        guard !isShutdown, !isDeletingKey else { return }
        let id = makeOperationID()
        let query = historyQuery
        historyPublicationID = id
        isLoadingHistoryPage = true
        do {
            let page = try await service.historyPage(query: query, offset: 0, limit: 50)
            guard !isShutdown, historyPublicationID == id, historyQuery == query else { return }
            isLoadingHistoryPage = false
            historyPage = page
        } catch {
            guard !isShutdown, historyPublicationID == id, historyQuery == query else { return }
            isLoadingHistoryPage = false
            if generation == nil {
                generationStatus = .failed(Self.userError(for: error))
            }
        }
    }

    func applyHistoryQuery(_ query: AdvisorReportHistoryQuery) async {
        guard !isShutdown, !isDeletingKey else { return }
        historyQuery = query
        selectedHistoryRecord = nil
        await refreshHistory()
    }

    func selectHistoryRecord(id: String) async {
        guard !isShutdown, !isDeletingKey, !isDeletingHistory else { return }
        let operationID = makeOperationID()
        historySelectionPublicationID = operationID
        do {
            let record = try await service.historyRecord(id: id)
            guard !isShutdown, historySelectionPublicationID == operationID else { return }
            selectedHistoryRecord = record
        } catch {
            guard !isShutdown, historySelectionPublicationID == operationID else { return }
            generationStatus = .failed(Self.userError(for: error))
        }
    }

    func enumerateHistoryExportRecords(
        _ visit: @escaping @Sendable (AdvisorReportHistoryRecord) throws -> Void
    ) async throws {
        guard !isShutdown, !isDeletingKey, !isDeletingHistory else {
            throw AdvisorAnalysisServiceError.cancelled
        }
        try await service.enumerateHistoryExportRecords(visit)
    }

    func withGenerationPausedForBackup<T: Sendable>(
        _ operation: @MainActor () async throws -> T
    ) async throws -> T {
        guard !isShutdown, !isDeletingKey, !isDeletingHistory,
              !isCreatingBackup else {
            throw AdvisorAnalysisServiceError.cancelled
        }
        isCreatingBackup = true
        defer { isCreatingBackup = false }
        if let active = generation {
            _ = await active.task.result
            while generation?.id == active.id {
                await Task.yield()
            }
        }
        try Task.checkCancellation()
        return try await operation()
    }

    func loadMoreHistory() async {
        guard !isShutdown, !isDeletingKey, !isLoadingHistoryPage,
              let offset = historyPage.nextOffset else { return }
        let id = makeOperationID()
        let query = historyQuery
        historyPublicationID = id
        isLoadingHistoryPage = true
        do {
            let next = try await service.historyPage(query: query, offset: offset, limit: 50)
            guard !isShutdown, historyPublicationID == id,
                  historyQuery == query, historyPage.nextOffset == offset else { return }
            guard next.snapshotGeneration == historyPage.snapshotGeneration,
                  next.totalCount == historyPage.totalCount else {
                isLoadingHistoryPage = false
                await refreshHistory()
                return
            }
            isLoadingHistoryPage = false
            historyPage = AdvisorReportHistoryPage(
                reports: historyPage.reports + next.reports,
                nextOffset: next.nextOffset,
                totalCount: next.totalCount,
                snapshotGeneration: next.snapshotGeneration
            )
        } catch {
            guard !isShutdown, historyPublicationID == id else { return }
            isLoadingHistoryPage = false
            if generation == nil { generationStatus = .failed(Self.userError(for: error)) }
        }
    }

    func deleteHistory(ids: [String]) async {
        guard !isShutdown, !isDeletingKey, !isDeletingHistory, generation == nil,
              !isCreatingBackup, !ids.isEmpty else { return }
        isDeletingHistory = true
        defer { isDeletingHistory = false }
        historySelectionPublicationID = makeOperationID()
        let reportID = makeOperationID()
        reportPublicationID = reportID
        do {
            try await service.deleteHistory(ids: ids)
        } catch {
            guard !isShutdown else { return }
            generationStatus = .failed(Self.userError(for: error))
            return
        }
        if let selectedHistoryRecord, ids.contains(selectedHistoryRecord.id) {
            self.selectedHistoryRecord = nil
        }
        do {
            let result = try await service.restoreLatest()
            if !isShutdown, reportPublicationID == reportID { applyRestoreResult(result) }
        } catch {
            if !isShutdown, reportPublicationID == reportID {
                latestReport = nil
                staleMetadata = nil
                generationStatus = .failed(Self.userError(for: error))
            }
        }
        await refreshHistory()
    }

    func cancelGeneration() async {
        guard !isShutdown else { return }
        await cancelGenerationForLifecycle()
    }

    private func cancelGenerationForLifecycle() async {
        guard let operation = generation else {
            await service.cancel()
            return
        }
        generation = nil
        operation.task.cancel()
        await service.cancel()
        _ = await operation.task.result
        generationStatus = .idle
    }

    func restoreLatest() async {
        guard !isShutdown, !isDeletingKey else { return }
        let operation: Restore
        if let restore {
            operation = restore
        } else {
            let id = makeOperationID()
            let service = service
            operation = Restore(id: id, task: Task { try await service.restoreLatest() })
            restore = operation
            reportPublicationID = id
        }
        do {
            let result = try await operation.task.value
            let ownsSlot = restore?.id == operation.id
            if ownsSlot { restore = nil }
            guard !isShutdown, ownsSlot,
                  reportPublicationID == operation.id else { return }
            applyRestoreResult(result)
            await refreshHistory()
        } catch {
            let ownsSlot = restore?.id == operation.id
            if ownsSlot { restore = nil }
            guard !isShutdown, ownsSlot,
                  reportPublicationID == operation.id else { return }
            if generation == nil {
                generationStatus = .failed(Self.userError(for: error))
            }
        }
    }

    private func applyRestoreResult(_ result: AdvisorRestoreResult) {
        switch result {
        case .none:
            latestReport = nil
            staleMetadata = nil
        case .current(let report):
            latestReport = report
            staleMetadata = nil
        case .stale(let metadata):
            latestReport = nil
            staleMetadata = metadata
        }
    }

    func shutdown() async {
        if let shutdownTask {
            await shutdownTask.value
            return
        }
        isShutdown = true
        keyPublicationID = makeOperationID()
        connectionPublicationID = makeOperationID()
        reportPublicationID = makeOperationID()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performShutdown()
        }
        shutdownTask = task
        await task.value
    }

    private func performShutdown() async {
        await cancelConnectionTest()
        let restoreOperation = restore
        restore = nil
        restoreOperation?.task.cancel()
        let operation = generation
        generation = nil
        operation?.task.cancel()
        await service.shutdown()
        if let operation { _ = await operation.task.result }
        if let restoreOperation { _ = await restoreOperation.task.result }
        await credentialMutationTail?.value
        credentialMutationTail = nil
        credentialMutationTailID = nil
        generationStatus = .idle
    }

    static func userError(for error: Error) -> AdvisorUserError {
        if error is CancellationError { return .cancelled }
        if let error = error as? AdvisorProviderError {
            switch error {
            case .missingKey: return .missingKey
            case .invalidKey: return .invalidKey
            case .permissionDenied: return .permissionDenied
            case .rateLimitedOrQuota: return .rateLimitedOrQuota
            case .timeout: return .timeout
            case .networkUnavailable: return .networkUnavailable
            case .serviceUnavailable: return .serviceUnavailable
            case .refusal: return .refusal
            case .incompleteResponse: return .incompleteResponse
            case .responseTooLarge, .malformedEnvelope, .invalidCandidate: return .invalidResponse
            case .cancelled: return .cancelled
            }
        }
        if let error = error as? AdvisorAnalysisServiceError {
            switch error {
            case .ledgerUnavailable, .staleInput: return .staleData
            case .alreadyRunning: return .serviceUnavailable
            case .cancelled: return .cancelled
            case .invalidInput, .invalidCandidate, .invalidProviderIdentity:
                return .invalidResponse
            case .provider(let providerError): return userError(for: providerError)
            case .historyCapacityReached: return .historyCapacityReached
            case .storageConflict, .storageLocked, .replayDetected, .corruptStorage,
                    .storageFailure, .rollbackFailed, .rollbackUncertain:
                return .secureStorage
            }
        }
        if let error = error as? ProviderAPIKeyStoreError {
            switch error {
            case .missing: return .missingKey
            case .malformed, .invalidProviderID: return .invalidKey
            case .accessDenied, .keychainLocked, .osStatus: return .permissionDenied
            }
        }
        return .serviceUnavailable
    }

    private func cancelConnectionTest() async {
        guard let operation = connectionTest else { return }
        connectionTest = nil
        operation.task.cancel()
        _ = await operation.task.result
        connectionStatus = .idle
    }

    private func makeOperationID() -> UInt64 {
        nextOperationID &+= 1
        return nextOperationID
    }

    private func clearCredentialMutationTail(if id: UInt64) {
        guard credentialMutationTailID == id else { return }
        credentialMutationTail = nil
        credentialMutationTailID = nil
    }

    private static func keyStatus(for error: Error) -> AdvisorKeyStatus {
        guard let error = error as? ProviderAPIKeyStoreError else { return .failed }
        switch error {
        case .missing: return .missing
        case .keychainLocked: return .locked
        case .accessDenied, .malformed, .invalidProviderID, .osStatus: return .failed
        }
    }
}
