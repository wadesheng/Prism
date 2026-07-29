import Foundation
import Observation

enum AdvisorKeyStatus: Equatable, Sendable {
    case loading, configured, missing, unavailable, failed
}

enum AdvisorConnectionStatus: Equatable, Sendable {
    case idle, testing, succeeded, failed(AdvisorUserError)
}

enum AdvisorGenerationStatus: Equatable, Sendable {
    case idle, generating, failed(AdvisorUserError)
}

enum AdvisorUserError: Equatable, Sendable {
    case providerNotSelected, providerConfirmationRequired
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
        let origin: AdvisorReportOrigin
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
    private(set) var dailyExecutionStatus: AdvisorDailyExecutionRecord?

    @ObservationIgnored private let credentialsByProvider: [CloudAdvisorProviderID: any AdvisorCredentialManaging]
    @ObservationIgnored private let providerPreferences: CloudAdvisorProviderPreferences?
    @ObservationIgnored private let provider: any AdvisorCandidateProviding
    @ObservationIgnored private let service: any AdvisorAnalysisServicing
    @ObservationIgnored private let analysisEvidenceState: AdvisorAnalysisEvidenceState?
    @ObservationIgnored private let dailyPreferences: AdvisorDailyAnalysisPreferences?
    @ObservationIgnored private let dailyJournal: AdvisorDailyExecutionJournal?
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private var dailyBriefRefresh: (@MainActor @Sendable () async -> Void)?
    @ObservationIgnored private var dailyScheduleTask: Task<Void, Never>?
    @ObservationIgnored private var isPreparingAutomaticAnalysis = false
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
        credentials: any AdvisorCredentialManaging,
        provider: any AdvisorCandidateProviding,
        service: any AdvisorAnalysisServicing,
        dailyPreferences: AdvisorDailyAnalysisPreferences? = nil,
        dailyJournal: AdvisorDailyExecutionJournal? = nil,
        analysisEvidenceState: AdvisorAnalysisEvidenceState? = nil,
        clock: any AppClock = SystemAppClock()
    ) {
        credentialsByProvider = [.openAIResponses: credentials]
        providerPreferences = nil
        self.provider = provider
        self.service = service
        self.analysisEvidenceState = analysisEvidenceState
        self.dailyPreferences = dailyPreferences
        self.dailyJournal = dailyJournal
        self.clock = clock
        if let dailyPreferences, let dailyJournal {
            dailyExecutionStatus = dailyJournal.record(
                for: dailyPreferences.schedule.beijingDay(at: clock.now())
            )
        }
    }

    init(
        credentialsByProvider: [CloudAdvisorProviderID: any AdvisorCredentialManaging],
        providerPreferences: CloudAdvisorProviderPreferences,
        provider: any AdvisorCandidateProviding,
        service: any AdvisorAnalysisServicing,
        dailyPreferences: AdvisorDailyAnalysisPreferences? = nil,
        dailyJournal: AdvisorDailyExecutionJournal? = nil,
        analysisEvidenceState: AdvisorAnalysisEvidenceState? = nil,
        clock: any AppClock = SystemAppClock()
    ) {
        self.credentialsByProvider = credentialsByProvider
        self.providerPreferences = providerPreferences
        self.provider = provider
        self.service = service
        self.analysisEvidenceState = analysisEvidenceState
        self.dailyPreferences = dailyPreferences
        self.dailyJournal = dailyJournal
        self.clock = clock
        dailyPreferences?.updateRequiredProvider(providerPreferences.selectedProvider?.rawValue)
        if let dailyPreferences, let dailyJournal {
            dailyExecutionStatus = dailyJournal.record(
                for: dailyPreferences.schedule.beijingDay(at: clock.now())
            )
        }
    }

    var selectedProvider: CloudAdvisorProviderID? {
        if let providerPreferences { return providerPreferences.selectedProvider }
        return .openAIResponses
    }

    var openAIBaseURLString: String {
        providerPreferences?.openAIBaseURLString ?? ""
    }

    var canChangeOpenAIBaseURL: Bool {
        selectedProvider == .openAIResponses && isProviderSelectionAvailable
    }

    func updateLocalAnalysisEvidence(
        _ evidence: AnalysisEvidenceInput,
        ledgerRevision: Int,
        referenceDate: Date
    ) {
        analysisEvidenceState?.replace(
            evidence: evidence,
            ledgerRevision: ledgerRevision,
            referenceDate: referenceDate
        )
    }

    var isProviderSelectionAvailable: Bool {
        providerPreferences != nil
            && generation == nil
            && connectionTest == nil
            && credentialMutationTail == nil
            && keyStatus != .loading
            && !isDeletingKey
            && !isPreparingAutomaticAnalysis
            && !isCreatingBackup
            && !isShutdown
    }

    var hasCurrentProviderUseConfirmation: Bool {
        guard let providerPreferences else { return true }
        guard let selectedProvider else { return false }
        return providerPreferences.hasCurrentUseConfirmation(for: selectedProvider)
    }

    func confirmCurrentProviderUse(at date: Date = Date()) -> Bool {
        guard let providerPreferences, let selectedProvider else { return false }
        providerPreferences.confirmUse(of: selectedProvider, at: date)
        return providerPreferences.hasCurrentUseConfirmation(for: selectedProvider)
    }

    @discardableResult
    func setOpenAIBaseURL(_ rawValue: String) throws -> Bool {
        guard canChangeOpenAIBaseURL, let providerPreferences else { return false }
        let previousValue = providerPreferences.openAIBaseURLString
        try providerPreferences.setOpenAIBaseURL(rawValue)
        guard providerPreferences.openAIBaseURLString != previousValue else {
            return true
        }

        disableDailyAnalysis()
        connectionPublicationID = makeOperationID()
        connectionStatus = .idle
        return true
    }

    @discardableResult
    func selectProvider(_ providerID: CloudAdvisorProviderID?) -> Bool {
        guard isProviderSelectionAvailable, let providerPreferences else { return false }
        guard providerPreferences.selectedProvider != providerID else { return true }
        disableDailyAnalysis()
        providerPreferences.select(providerID)
        dailyPreferences?.updateRequiredProvider(providerID?.rawValue)
        connectionPublicationID = makeOperationID()
        connectionStatus = .idle
        keyPublicationID = makeOperationID()
        keyStatus = providerID == nil ? .missing : .loading
        return true
    }

    func refreshKeyStatus() async {
        guard !isShutdown, !isDeletingKey else { return }
        guard let credentials = activeCredentials else {
            keyStatus = .missing
            connectionStatus = .idle
            disableDailyAnalysis()
            return
        }
        let id = makeOperationID()
        keyPublicationID = id
        connectionPublicationID = id
        connectionStatus = .idle
        keyStatus = .loading
        let previous = credentialMutationTail
        let operation = Task<AdvisorKeyStatus, Never> {
            await previous?.value
            switch await AdvisorCredentialBackgroundAccess.status(in: credentials) {
            case .configured: return .configured
            case .missing: return .missing
            case .unavailable: return .unavailable
            case .error: return .failed
            }
        }
        credentialMutationTail = Task { _ = await operation.value }
        credentialMutationTailID = id
        let status = await operation.value
        clearCredentialMutationTail(if: id)
        guard !isShutdown, keyPublicationID == id else { return }
        keyStatus = status
        if status == .missing { disableDailyAnalysis() }
    }

    func saveKey(_ draft: String) async {
        guard !isShutdown, !isDeletingKey else { return }
        guard let credentials = activeCredentials else {
            keyStatus = .missing
            return
        }
        let id = makeOperationID()
        keyPublicationID = id
        connectionPublicationID = id
        connectionStatus = .idle
        keyStatus = .loading
        let previous = credentialMutationTail
        let operation = Task<AdvisorKeyStatus, Never> {
            await previous?.value
            do {
                try await AdvisorCredentialBackgroundAccess.save(draft, in: credentials)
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
            disableDailyAnalysis()
            connectionPublicationID = makeOperationID()
            connectionStatus = .idle
        }
    }

    func deleteKey() async {
        guard !isShutdown, !isDeletingKey else { return }
        guard let credentials = activeCredentials else {
            keyStatus = .missing
            return
        }
        isDeletingKey = true
        defer { isDeletingKey = false }
        let id = makeOperationID()
        keyPublicationID = id
        connectionPublicationID = id
        connectionStatus = .idle
        keyStatus = .loading
        let previous = credentialMutationTail
        let prerequisites = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.cancelGenerationForLifecycle()
            await self.cancelConnectionTest()
        }
        let operation = Task<AdvisorKeyStatus, Never> {
            await previous?.value
            await prerequisites.value
            do {
                try await AdvisorCredentialBackgroundAccess.delete(in: credentials)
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
            disableDailyAnalysis()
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
        await generate(origin: .manual)
    }

    private func generate(origin: AdvisorReportOrigin) async {
        guard !isShutdown, !isDeletingKey, !isDeletingHistory,
              !isCreatingBackup else { return }
        guard selectedProvider != nil else {
            generationStatus = .failed(.providerNotSelected)
            return
        }
        guard hasCurrentProviderUseConfirmation else {
            generationStatus = .failed(.providerConfirmationRequired)
            return
        }
        guard origin == .automatic || !isPreparingAutomaticAnalysis else { return }
        let operation: Generation
        if let generation {
            operation = generation
        } else {
            let id = makeOperationID()
            let service = service
            guard recordDailyAttemptStarted(origin: origin) else {
                generationStatus = .failed(.secureStorage)
                return
            }
            let task = Task { try await service.generate(origin: origin) }
            operation = Generation(id: id, origin: origin, task: task)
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
            recordDailyAttemptCompleted(report: report, origin: operation.origin)
            await refreshHistory()
        } catch {
            guard !isShutdown, generation?.id == operation.id else { return }
            generation = nil
            let mapped = Self.userError(for: error)
            generationStatus = mapped == .cancelled ? .idle : .failed(mapped)
            recordDailyAttemptFailed(error: error, origin: operation.origin)
        }
    }

    func configureDailyBriefRefresh(
        _ refresh: @escaping @MainActor @Sendable () async -> Void
    ) {
        dailyBriefRefresh = refresh
    }

    var dailyAnalysisPreferences: AdvisorDailyAnalysisPreferences? { dailyPreferences }

    func enableDailyAnalysis(
        hasCompletedOnboarding: Bool,
        hasViewedLatestPreview: Bool,
        confirmsAutomaticSendingAndBilling: Bool,
        enabledAt: Date = Date()
    ) throws {
        guard let dailyPreferences else { throw AdvisorDailyAutomationError.storageFailure }
        guard hasCompletedOnboarding, hasViewedLatestPreview,
              confirmsAutomaticSendingAndBilling,
              hasCurrentProviderUseConfirmation,
              let selectedProvider,
              keyStatus == .configured,
              connectionStatus == .succeeded else {
            throw AdvisorDailyAutomationError.invalidAuthorization
        }
        try dailyPreferences.enable(
            providerID: selectedProvider.rawValue,
            disclosureVersion: AdvisorAutomaticAuthorization.currentDisclosureVersion,
            privacyVersion: AdvisorAutomaticAuthorization.currentPrivacyVersion,
            enabledAt: enabledAt
        )
        dailyExecutionStatus = dailyJournal?.record(
            for: dailyPreferences.schedule.beijingDay(at: clock.now())
        )
    }

    func disableDailyAnalysis() {
        dailyPreferences?.disable()
        cancelDailyScheduleTask()
    }

    func setDailySchedule(hour: Int, minute: Int) throws {
        try dailyPreferences?.setSchedule(hour: hour, minute: minute)
        cancelDailyScheduleTask()
        startDailyScheduling()
    }

    func startDailyScheduling() {
        guard !isShutdown, dailyPreferences?.isEnabled == true,
              dailyScheduleTask == nil else { return }
        dailyScheduleTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.evaluateDailyAutomation()
                guard !Task.isCancelled,
                      let schedule = self.dailyPreferences?.schedule,
                      let next = schedule.nextDueDate(after: self.clock.now()) else { return }
                let delay = max(1, next.timeIntervalSince(self.clock.now()))
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
            }
        }
    }

    func stopDailyScheduling() async {
        let task = cancelDailyScheduleTask()
        await task?.value
    }

    func resetDailyAutomationForLedgerReplacement() async {
        await stopDailyScheduling()
        dailyPreferences?.disable()
        dailyJournal?.clear()
        dailyExecutionStatus = nil
    }

    func evaluateDailyAutomation() async {
        guard !isShutdown, let preferences = dailyPreferences,
              let journal = dailyJournal, preferences.isEnabled else { return }
        let now = clock.now()
        let day = preferences.schedule.beijingDay(at: now)
        if let existing = journal.record(for: day) {
            dailyExecutionStatus = existing
            if existing.status == .completed, existing.origin == .manual,
               preferences.schedule.decision(at: now) == .due,
               let skipped = try? AdvisorDailyExecutionRecord(
                    beijingDay: day,
                    status: .skipped,
                    attemptedAt: existing.attemptedAt,
                    origin: .manual,
                    inputDigest: existing.inputDigest,
                    errorCode: .manualReportCompleted
               ) {
                try? journal.save(skipped)
                dailyExecutionStatus = skipped
            }
            let failedBeforeSchedule = existing.status == .failed
                && existing.origin == .manual
                && existing.attemptedAt.map(preferences.schedule.decision(at:)) == .waiting
            if existing.status != .waiting && !failedBeforeSchedule { return }
        }
        guard preferences.schedule.decision(at: now) == .due else {
            if journal.record(for: day) == nil,
               let waiting = try? AdvisorDailyExecutionRecord(
                    beijingDay: day,
                    status: .waiting,
                    attemptedAt: nil,
                    origin: nil,
                    inputDigest: nil,
                    errorCode: nil
               ) {
                try? journal.save(waiting)
                dailyExecutionStatus = waiting
            }
            return
        }
        do {
            if let manual = try await successfulManualReport(
                on: now,
                schedule: preferences.schedule
            ), let skipped = try? AdvisorDailyExecutionRecord(
                beijingDay: day,
                status: .skipped,
                attemptedAt: manual.generatedAt,
                origin: .manual,
                inputDigest: manual.exactInputDigest,
                errorCode: .manualReportCompleted
            ) {
                try journal.save(skipped)
                dailyExecutionStatus = skipped
                return
            }
        } catch {
            saveDailyFailure(
                day: day,
                now: now,
                origin: .automatic,
                inputDigest: nil,
                code: .storageUnavailable
            )
            return
        }
        guard keyStatus == .configured else {
            saveDailyFailure(
                day: day,
                now: now,
                origin: .automatic,
                inputDigest: nil,
                code: .credentialUnavailable
            )
            return
        }
        isPreparingAutomaticAnalysis = true
        guard recordDailyAttemptStarted(origin: .automatic) else {
            isPreparingAutomaticAnalysis = false
            generationStatus = .failed(.secureStorage)
            return
        }
        defer { isPreparingAutomaticAnalysis = false }
        await dailyBriefRefresh?()
        if Task.isCancelled {
            recordDailyAttemptFailed(
                error: AdvisorAnalysisServiceError.cancelled,
                origin: .automatic
            )
            return
        }
        await generate(origin: .automatic)
    }

    private func successfulManualReport(
        on date: Date,
        schedule: AdvisorDailySchedule
    ) async throws -> AdvisorReportHistorySummary? {
        guard let interval = schedule.beijingDayInterval(containing: date) else { return nil }
        let query = try AdvisorReportHistoryQuery(
            generatedFrom: interval.start,
            generatedBefore: interval.end,
            origin: .manual
        )
        return try await service.historyPage(query: query, offset: 0, limit: 1).reports.first
    }

    private func recordDailyAttemptStarted(origin: AdvisorReportOrigin) -> Bool {
        guard dailyPreferences?.isEnabled == true else { return true }
        guard let schedule = dailyPreferences?.schedule,
              dailyJournal != nil else { return false }
        let now = clock.now()
        let record = try? AdvisorDailyExecutionRecord(
            beijingDay: schedule.beijingDay(at: now),
            status: .running,
            attemptedAt: now,
            origin: origin,
            inputDigest: nil,
            errorCode: nil
        )
        return saveDailyRecord(record)
    }

    private func recordDailyAttemptCompleted(
        report: AdvisorReport,
        origin: AdvisorReportOrigin
    ) {
        guard dailyPreferences?.isEnabled == true,
              let schedule = dailyPreferences?.schedule else { return }
        let now = clock.now()
        let record = try? AdvisorDailyExecutionRecord(
            beijingDay: schedule.beijingDay(at: now),
            status: .completed,
            attemptedAt: now,
            origin: origin,
            inputDigest: report.audit.inputDigest,
            errorCode: nil
        )
        saveDailyRecord(record)
    }

    private func recordDailyAttemptFailed(error: Error, origin: AdvisorReportOrigin) {
        guard dailyPreferences?.isEnabled == true,
              let schedule = dailyPreferences?.schedule else { return }
        let now = clock.now()
        saveDailyFailure(
            day: schedule.beijingDay(at: now),
            now: now,
            origin: origin,
            inputDigest: nil,
            code: Self.dailyErrorCode(for: error)
        )
    }

    private func saveDailyFailure(
        day: String,
        now: Date,
        origin: AdvisorReportOrigin,
        inputDigest: String?,
        code: AdvisorDailyExecutionErrorCode
    ) {
        saveDailyRecord(try? AdvisorDailyExecutionRecord(
            beijingDay: day,
            status: .failed,
            attemptedAt: now,
            origin: origin,
            inputDigest: inputDigest,
            errorCode: code
        ))
    }

    @discardableResult
    private func saveDailyRecord(_ record: AdvisorDailyExecutionRecord?) -> Bool {
        guard let record, let dailyJournal else { return false }
        do {
            try dailyJournal.save(record)
            dailyExecutionStatus = record
            return true
        } catch {
            dailyExecutionStatus = nil
            return false
        }
    }

    private static func dailyErrorCode(for error: Error) -> AdvisorDailyExecutionErrorCode {
        let userError = userError(for: error)
        return switch userError {
        case .cancelled: .cancelled
        case .missingKey, .invalidKey, .permissionDenied: .credentialUnavailable
        case .networkUnavailable, .serviceUnavailable, .timeout, .rateLimitedOrQuota:
            .providerUnavailable
        case .secureStorage: .storageUnavailable
        default: .invalidResponse
        }
    }

    @discardableResult
    func refreshPreview() async -> Bool {
        guard !isShutdown, !isDeletingKey, generation == nil else { return false }
        do {
            analysisPreview = try await service.preview()
            return true
        } catch {
            analysisPreview = AdvisorAnalysisPreview(
                newsItemCount: 0,
                newsCoverage: .unavailable
            )
            return false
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
        let shouldResumeDailyScheduling = dailyScheduleTask != nil
        isCreatingBackup = true
        let dailyTask = cancelDailyScheduleTask()
        defer {
            isCreatingBackup = false
            if shouldResumeDailyScheduling { startDailyScheduling() }
        }
        await dailyTask?.value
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
        recordDailyAttemptFailed(
            error: AdvisorAnalysisServiceError.cancelled,
            origin: operation.origin
        )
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
        let dailyTask = cancelDailyScheduleTask()
        await cancelConnectionTest()
        let restoreOperation = restore
        restore = nil
        restoreOperation?.task.cancel()
        let operation = generation
        generation = nil
        operation?.task.cancel()
        await service.shutdown()
        await dailyTask?.value
        if let operation { _ = await operation.task.result }
        if let restoreOperation { _ = await restoreOperation.task.result }
        await credentialMutationTail?.value
        credentialMutationTail = nil
        credentialMutationTailID = nil
        generationStatus = .idle
    }

    @discardableResult
    private func cancelDailyScheduleTask() -> Task<Void, Never>? {
        let task = dailyScheduleTask
        dailyScheduleTask = nil
        task?.cancel()
        return task
    }

    static func userError(for error: Error) -> AdvisorUserError {
        if error is CancellationError { return .cancelled }
        if let error = error as? AdvisorProviderError {
            switch error {
            case .providerNotSelected: return .providerNotSelected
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
            case .accessDenied: return .permissionDenied
            case .storageUnavailable, .database: return .secureStorage
            }
        }
        return .serviceUnavailable
    }

    private var activeCredentials: (any AdvisorCredentialManaging)? {
        guard let selectedProvider else { return nil }
        return credentialsByProvider[selectedProvider]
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
        case .storageUnavailable, .database: return .unavailable
        case .accessDenied, .malformed, .invalidProviderID: return .failed
        }
    }
}
