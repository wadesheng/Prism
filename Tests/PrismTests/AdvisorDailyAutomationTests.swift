import Foundation
import Testing
@testable import Prism

@Suite("Advisor daily automation")
@MainActor
struct AdvisorDailyAutomationTests {
    @Test("authorization fails closed when provider, disclosure, or privacy version changes")
    func authorizationVersioning() throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)

        #expect(preferences.isEnabled == false)
        try preferences.enable(
            providerID: OpenAIAdvisorConfiguration.providerID,
            disclosureVersion: AdvisorAutomaticAuthorization.currentDisclosureVersion,
            privacyVersion: AdvisorAutomaticAuthorization.currentPrivacyVersion,
            enabledAt: Date(timeIntervalSince1970: 100)
        )
        #expect(preferences.isEnabled)

        let changedDisclosure = AdvisorDailyAnalysisPreferences(
            defaults: defaults,
            requiredDisclosureVersion: AdvisorAutomaticAuthorization.currentDisclosureVersion + 1
        )
        #expect(changedDisclosure.isEnabled == false)
        #expect(defaults.data(forKey: AdvisorDailyAnalysisPreferences.StorageKey.authorization) == nil)

        try preferences.enable(
            providerID: OpenAIAdvisorConfiguration.providerID,
            disclosureVersion: AdvisorAutomaticAuthorization.currentDisclosureVersion,
            privacyVersion: AdvisorAutomaticAuthorization.currentPrivacyVersion,
            enabledAt: Date(timeIntervalSince1970: 101)
        )
        let changedPrivacy = AdvisorDailyAnalysisPreferences(
            defaults: defaults,
            requiredPrivacyVersion: AdvisorAutomaticAuthorization.currentPrivacyVersion + 1
        )
        #expect(changedPrivacy.isEnabled == false)

        try preferences.enable(
            providerID: OpenAIAdvisorConfiguration.providerID,
            disclosureVersion: AdvisorAutomaticAuthorization.currentDisclosureVersion,
            privacyVersion: AdvisorAutomaticAuthorization.currentPrivacyVersion,
            enabledAt: Date(timeIntervalSince1970: 102)
        )
        let changedProvider = AdvisorDailyAnalysisPreferences(
            defaults: defaults,
            providerID: "different-provider"
        )
        #expect(changedProvider.isEnabled == false)
    }

    @Test("controller requires onboarding, a tested key, viewed preview, and billing confirmation")
    func authorizationGates() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: DailyAdvisorService(
                result: .failure(AdvisorAnalysisServiceError.cancelled)
            ),
            dailyPreferences: preferences,
            dailyJournal: AdvisorDailyExecutionJournal(defaults: defaults)
        )
        await controller.refreshKeyStatus()
        #expect(throws: AdvisorDailyAutomationError.invalidAuthorization) {
            try controller.enableDailyAnalysis(
                hasCompletedOnboarding: true,
                hasViewedLatestPreview: true,
                confirmsAutomaticSendingAndBilling: true
            )
        }
        await controller.testConnection()
        #expect(throws: AdvisorDailyAutomationError.invalidAuthorization) {
            try controller.enableDailyAnalysis(
                hasCompletedOnboarding: true,
                hasViewedLatestPreview: false,
                confirmsAutomaticSendingAndBilling: true
            )
        }

        try controller.enableDailyAnalysis(
            hasCompletedOnboarding: true,
            hasViewedLatestPreview: true,
            confirmsAutomaticSendingAndBilling: true
        )
        #expect(preferences.isEnabled)
        await controller.deleteKey()
        #expect(preferences.isEnabled == false)
        await controller.saveKey("replacement")
        await controller.testConnection()
        #expect(preferences.isEnabled == false)
    }

    @Test("schedule defaults to 08:00 Beijing and only accepts quarter hours")
    func scheduleValidation() throws {
        let preferences = AdvisorDailyAnalysisPreferences(defaults: isolatedDefaults())
        let defaultSchedule = try AdvisorDailySchedule(hour: 8, minute: 0)
        #expect(preferences.schedule == defaultSchedule)

        try preferences.setSchedule(hour: 9, minute: 45)
        let changedSchedule = try AdvisorDailySchedule(hour: 9, minute: 45)
        #expect(preferences.schedule == changedSchedule)
        #expect(throws: AdvisorDailyAutomationError.invalidSchedule) {
            try preferences.setSchedule(hour: 9, minute: 46)
        }
    }

    @Test("Beijing schedule catches up only for the current day")
    func beijingScheduleDecision() throws {
        let schedule = try AdvisorDailySchedule(hour: 8, minute: 0)
        let before = beijingDate("2026-07-14 07:59")
        let after = beijingDate("2026-07-14 08:01")

        #expect(schedule.decision(at: before) == .waiting)
        #expect(schedule.decision(at: after) == .due)
        #expect(schedule.beijingDay(at: after) == "2026-07-14")
    }

    @Test("journal persists minimal records and retains the latest 30 Beijing days")
    func journalRetention() throws {
        let defaults = isolatedDefaults()
        let journal = AdvisorDailyExecutionJournal(
            defaults: defaults,
            clock: MutableDailyClock(beijingDate("2026-07-01 12:00"))
        )
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        for offset in 0..<31 {
            let date = calendar.date(byAdding: .day, value: offset, to: start)!
            try journal.save(
                AdvisorDailyExecutionRecord(
                    beijingDay: AdvisorDailySchedule.default.beijingDay(at: date),
                    status: .failed,
                    attemptedAt: date,
                    origin: .automatic,
                    inputDigest: nil,
                    errorCode: .providerUnavailable
                )
            )
        }

        #expect(journal.records.count == 30)
        #expect(journal.record(for: "2026-06-01") == nil)
        #expect(journal.record(for: "2026-07-01")?.status == .failed)
        let encoded = try #require(defaults.data(
            forKey: AdvisorDailyExecutionJournal.StorageKey.records
        ))
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(!text.contains("account"))
        #expect(!text.contains("amount"))
        #expect(!text.contains("response"))
    }

    @Test("journal removes expired persisted records on restart without requiring a new attempt")
    func journalPurgesExpiredStorageOnRestart() throws {
        let defaults = isolatedDefaults()
        let clock = MutableDailyClock(beijingDate("2026-06-01 12:00"))
        let journal = AdvisorDailyExecutionJournal(defaults: defaults, clock: clock)
        try journal.save(AdvisorDailyExecutionRecord(
            beijingDay: "2026-06-01",
            status: .failed,
            attemptedAt: clock.now(),
            origin: .automatic,
            inputDigest: nil,
            errorCode: .providerUnavailable
        ))
        clock.set(beijingDate("2026-07-01 12:00"))

        let restarted = AdvisorDailyExecutionJournal(defaults: defaults, clock: clock)

        #expect(restarted.records.isEmpty)
        let encoded = try #require(defaults.data(
            forKey: AdvisorDailyExecutionJournal.StorageKey.records
        ))
        #expect(!String(decoding: encoded, as: UTF8.self).contains("2026-06-01"))
    }

    @Test("due automation refreshes news once, generates once, and deduplicates restarts")
    func automaticExecutionAndRestartDedupe() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let clock = MutableDailyClock(beijingDate("2026-07-14 08:01"))
        let service = DailyAdvisorService(result: .success(try report()))
        let refreshCounter = DailyCounter()
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: AdvisorDailyExecutionJournal(defaults: defaults),
            clock: clock
        )
        controller.configureDailyBriefRefresh { await refreshCounter.increment() }
        await controller.refreshKeyStatus()

        await controller.evaluateDailyAutomation()
        await controller.evaluateDailyAutomation()

        #expect(await service.origins == [.automatic])
        #expect(await refreshCounter.value == 1)
        #expect(controller.dailyExecutionStatus?.status == .completed)
        #expect(controller.dailyExecutionStatus?.origin == .automatic)

        clock.set(beijingDate("2026-07-15 08:01"))
        await controller.evaluateDailyAutomation()
        #expect(await service.origins == [.automatic, .automatic])
        #expect(await refreshCounter.value == 2)
    }

    @Test("automatic failure is terminal for the day and is never retried")
    func noAutomaticRetry() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let service = DailyAdvisorService(
            result: .failure(AdvisorAnalysisServiceError.provider(.serviceUnavailable))
        )
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: AdvisorDailyExecutionJournal(defaults: defaults),
            clock: MutableDailyClock(beijingDate("2026-07-14 09:00"))
        )
        await controller.refreshKeyStatus()

        await controller.evaluateDailyAutomation()
        await controller.evaluateDailyAutomation()

        #expect(await service.origins == [.automatic])
        #expect(controller.dailyExecutionStatus?.status == .failed)
        #expect(controller.dailyExecutionStatus?.errorCode == .providerUnavailable)
    }

    @Test("an automatic request is never sent when its running journal record cannot persist")
    func journalFailurePreventsAutomaticRequest() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let service = DailyAdvisorService(result: .success(try report()))
        let journal = AdvisorDailyExecutionJournal(
            defaults: defaults,
            persistRecords: { _ in throw DailyJournalWriteFailure.expected }
        )
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: journal,
            clock: MutableDailyClock(beijingDate("2026-07-14 09:00"))
        )
        await controller.refreshKeyStatus()

        await controller.evaluateDailyAutomation()

        #expect(await service.origins.isEmpty)
        #expect(controller.generationStatus == .failed(.secureStorage))
        #expect(journal.records.isEmpty)
    }

    @Test("an interrupted sent request is repaired on restart and never resent that day")
    func interruptedRequestIsNotResent() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let clock = MutableDailyClock(beijingDate("2026-07-14 09:00"))
        let journal = AdvisorDailyExecutionJournal(defaults: defaults, clock: clock)
        try journal.save(AdvisorDailyExecutionRecord(
            beijingDay: "2026-07-14",
            status: .running,
            attemptedAt: clock.now(),
            origin: .automatic,
            inputDigest: nil,
            errorCode: nil
        ))
        #expect(journal.record(for: "2026-07-14")?.status == .running)
        #expect(defaults.data(forKey: AdvisorDailyExecutionJournal.StorageKey.records) != nil)
        let restartedJournal = AdvisorDailyExecutionJournal(defaults: defaults, clock: clock)
        #expect(restartedJournal.record(for: "2026-07-14")?.status == .failed)
        #expect(restartedJournal.record(for: "2026-07-14")?.errorCode == .interrupted)
        let service = DailyAdvisorService(result: .success(try report()))
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: restartedJournal,
            clock: clock
        )
        await controller.refreshKeyStatus()

        await controller.evaluateDailyAutomation()

        #expect(await service.origins.isEmpty)
        #expect(controller.dailyExecutionStatus?.status == .failed)
        #expect(controller.dailyExecutionStatus?.errorCode == .interrupted)
    }

    @Test("a successful manual report satisfies the day and automatic run is skipped")
    func manualSatisfiesDailyRun() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let clock = MutableDailyClock(beijingDate("2026-07-14 07:00"))
        let service = DailyAdvisorService(result: .success(try report()))
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: AdvisorDailyExecutionJournal(defaults: defaults),
            clock: clock
        )
        await controller.refreshKeyStatus()

        await controller.generate()
        clock.set(beijingDate("2026-07-14 08:01"))
        await controller.evaluateDailyAutomation()

        #expect(await service.origins == [.manual])
        #expect(controller.dailyExecutionStatus?.status == .skipped)
        #expect(controller.dailyExecutionStatus?.errorCode == .manualReportCompleted)
    }

    @Test("manual history created before opt-in still skips the same-day automatic request")
    func preAuthorizationManualHistorySkips() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let generatedAt = beijingDate("2026-07-14 07:00")
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            generatedAt: generatedAt
        )
        let saved = try AdvisorReportHistoryRecord(
            id: UUID(),
            origin: .manual,
            report: try report(generatedAt: generatedAt),
            input: input
        )
        let service = DailyAdvisorService(
            result: .failure(AdvisorAnalysisServiceError.cancelled),
            history: [saved.summary]
        )
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: AdvisorDailyExecutionJournal(defaults: defaults),
            clock: MutableDailyClock(beijingDate("2026-07-14 09:00"))
        )
        await controller.refreshKeyStatus()
        await controller.evaluateDailyAutomation()

        #expect(await service.origins.isEmpty)
        #expect(controller.dailyExecutionStatus?.status == .skipped)
    }

    @Test("manual failure before the schedule does not consume the automatic attempt")
    func earlyManualFailureDoesNotConsumeSchedule() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let clock = MutableDailyClock(beijingDate("2026-07-14 07:00"))
        let service = DailyAdvisorService(
            result: .failure(AdvisorAnalysisServiceError.provider(.serviceUnavailable))
        )
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: AdvisorDailyExecutionJournal(defaults: defaults),
            clock: clock
        )
        await controller.refreshKeyStatus()
        await controller.generate()
        clock.set(beijingDate("2026-07-14 08:01"))
        await controller.evaluateDailyAutomation()

        #expect(await service.origins == [.manual, .automatic])
    }

    @Test("manual failure after the schedule consumes the day without an automatic retry")
    func lateManualFailureConsumesSchedule() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let service = DailyAdvisorService(
            result: .failure(AdvisorAnalysisServiceError.provider(.serviceUnavailable))
        )
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: AdvisorDailyExecutionJournal(defaults: defaults),
            clock: MutableDailyClock(beijingDate("2026-07-14 09:00"))
        )
        await controller.refreshKeyStatus()

        await controller.generate()
        await controller.evaluateDailyAutomation()

        #expect(await service.origins == [.manual])
        #expect(controller.dailyExecutionStatus?.status == .failed)
        #expect(controller.dailyExecutionStatus?.origin == .manual)
    }

    @Test("deleting today's report preserves the execution journal and cannot trigger another request")
    func reportDeletionDoesNotResetDailyExecution() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let service = DailyAdvisorService(result: .success(try report()))
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: AdvisorDailyExecutionJournal(defaults: defaults),
            clock: MutableDailyClock(beijingDate("2026-07-14 09:00"))
        )
        await controller.refreshKeyStatus()
        await controller.evaluateDailyAutomation()

        await controller.deleteHistory(ids: ["today-report"])
        await controller.evaluateDailyAutomation()

        #expect(await service.origins == [.automatic])
        #expect(controller.dailyExecutionStatus?.status == .completed)
    }

    @Test("manual generation cannot overlap the automatic Daily Brief refresh window")
    func refreshWindowExcludesManualGeneration() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let gate = DailyRefreshGate()
        let service = DailyAdvisorService(result: .success(try report()))
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: AdvisorDailyExecutionJournal(defaults: defaults),
            clock: MutableDailyClock(beijingDate("2026-07-14 09:00"))
        )
        controller.configureDailyBriefRefresh { await gate.wait() }
        await controller.refreshKeyStatus()

        let automatic = Task { await controller.evaluateDailyAutomation() }
        await gate.waitUntilStarted()
        await controller.generate()
        #expect(await service.origins.isEmpty)
        await gate.release()
        await automatic.value

        #expect(await service.origins == [.automatic])
    }

    @Test("backup waits for and cancels the automatic preparation window before reading data")
    func backupCancelsAutomaticPreparation() async throws {
        let defaults = isolatedDefaults()
        let preferences = AdvisorDailyAnalysisPreferences(defaults: defaults)
        try enable(preferences)
        let gate = DailyRefreshGate()
        let service = DailyAdvisorService(result: .success(try report()))
        let controller = AdvisorAnalysisController(
            credentials: DailyCredentialStore(),
            provider: DailyProvider(),
            service: service,
            dailyPreferences: preferences,
            dailyJournal: AdvisorDailyExecutionJournal(defaults: defaults),
            clock: MutableDailyClock(beijingDate("2026-07-14 09:00"))
        )
        controller.configureDailyBriefRefresh { await gate.wait() }
        await controller.refreshKeyStatus()
        controller.startDailyScheduling()
        await gate.waitUntilStarted()

        let completion = DailyCounter()
        let backup = Task { @MainActor in
            let value = try await controller.withGenerationPausedForBackup {
                await completion.increment()
                return 21
            }
            return value
        }
        for _ in 0..<10 { await Task.yield() }
        #expect(await completion.value == 0)

        await gate.release()
        #expect(try await backup.value == 21)
        #expect(await service.origins.isEmpty)
        #expect(controller.dailyExecutionStatus?.status == .failed)
        #expect(controller.dailyExecutionStatus?.errorCode == .cancelled)
        await controller.stopDailyScheduling()
    }

    private func enable(_ preferences: AdvisorDailyAnalysisPreferences) throws {
        try preferences.enable(
            providerID: OpenAIAdvisorConfiguration.providerID,
            disclosureVersion: AdvisorAutomaticAuthorization.currentDisclosureVersion,
            privacyVersion: AdvisorAutomaticAuthorization.currentPrivacyVersion,
            enabledAt: Date(timeIntervalSince1970: 100)
        )
    }

    private func report(generatedAt: Date? = nil) throws -> AdvisorReport {
        let input = try AdvisorTestSupport.input(
            officialNewsItemIDs: [],
            generatedAt: generatedAt
        )
        let object: [String: Any] = [
            "schemaVersion": 1,
            "conclusion": ["templateID": "overallBalance", "metricIDs": ["balance.netWorth"], "allocationIDs": [], "goalIDs": []],
            "support": [], "counterevidence": [],
            "advantages": [[
                "templateID": "portfolioAdvantage",
                "metricIDs": ["balance.netWorth"],
                "allocationIDs": [],
                "goalIDs": [],
            ]],
            "risks": [],
            "dataGaps": [], "scenarios": [], "plans": [], "triggers": [],
            "reviewConditions": [], "confidence": 0.5
        ]
        let candidate = try JSONDecoder().decode(
            AdvisorReportCandidate.self,
            from: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        )
        let guarded = try AdvisorCandidateValidator().validate(candidate: candidate, against: input)
        let audit = try AdvisorAuditMetadata(
            providerID: OpenAIAdvisorConfiguration.providerID,
            requestModelID: OpenAIAdvisorConfiguration.requestModelID,
            responseModelID: OpenAIAdvisorConfiguration.requestModelID,
            promptVersion: OpenAIAdvisorRequestFactory.promptVersion,
            generatedAt: input.generatedAt,
            validationStatus: .validated,
            inputDigest: input.canonicalDigest
        )
        return try AdvisorReport.finalize(guarded: guarded, audit: audit)
    }

    private func isolatedDefaults() -> UserDefaults {
        let suite = "AdvisorDailyAutomationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func beijingDate(_ value: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: value)!
    }
}

private final class MutableDailyClock: AppClock, @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    init(_ date: Date) { self.date = date }
    func now() -> Date { lock.withLock { date } }
    func set(_ value: Date) { lock.withLock { date = value } }
}

private enum DailyJournalWriteFailure: Error {
    case expected
}

private final class DailyCredentialStore: AdvisorCredentialManaging, @unchecked Sendable {
    func apiKey() throws -> String { "configured" }
    func save(_ apiKey: String) throws {}
    func delete() throws {}
}

private struct DailyProvider: AdvisorCandidateProviding {
    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult {
        throw AdvisorProviderError.invalidCandidate
    }
    func testConnection() async throws {}
}

private actor DailyAdvisorService: AdvisorAnalysisServicing {
    private let result: Result<AdvisorReport, Error>
    private let history: [AdvisorReportHistorySummary]
    private(set) var origins: [AdvisorReportOrigin] = []
    init(
        result: Result<AdvisorReport, Error>,
        history: [AdvisorReportHistorySummary] = []
    ) {
        self.result = result
        self.history = history
    }
    func generate() async throws -> AdvisorReport { try await generate(origin: .manual) }
    func generate(origin: AdvisorReportOrigin) async throws -> AdvisorReport {
        origins.append(origin)
        return try result.get()
    }
    func restoreLatest() async throws -> AdvisorRestoreResult { .none }
    func historyPage(
        query: AdvisorReportHistoryQuery,
        offset: Int,
        limit: Int
    ) async throws -> AdvisorReportHistoryPage {
        let matches = history.filter(query.matches)
        return AdvisorReportHistoryPage(
            reports: Array(matches.dropFirst(offset).prefix(limit)),
            nextOffset: nil,
            totalCount: matches.count
        )
    }
    func cancel() async {}
    func shutdown() async {}
    func clearLatest() async throws {}
    func deleteHistory(ids: [String]) async throws {}
}

private actor DailyCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private actor DailyRefreshGate {
    private var started = false
    private var released = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        started = true
        startWaiters.forEach { $0.resume() }
        startWaiters.removeAll()
        if !released { await withCheckedContinuation { releaseWaiters.append($0) } }
    }
    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }
    func release() {
        released = true
        releaseWaiters.forEach { $0.resume() }
        releaseWaiters.removeAll()
    }
}
