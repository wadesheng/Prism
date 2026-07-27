import Foundation

public enum AdvisorAnalysisServiceError: Error, Equatable, Sendable {
    case ledgerUnavailable
    case alreadyRunning
    case staleInput
    case cancelled
    case invalidInput
    case invalidCandidate
    case invalidProviderIdentity
    case provider(AdvisorProviderError)
    case storageConflict
    case storageLocked
    case replayDetected
    case corruptStorage
    case storageFailure
    case historyCapacityReached(maximumReports: Int)
    case rollbackFailed(
        reason: AdvisorAnalysisRollbackReason,
        storageError: EncryptedLatestAdvisorReportRepositoryError
    )
    case rollbackUncertain(reason: AdvisorAnalysisRollbackReason)
}

public enum AdvisorAnalysisRollbackReason: Equatable, Sendable {
    case staleInput
    case cancelled
}

public enum AdvisorRestoreResult: Equatable, Sendable {
    case none
    case current(AdvisorReport)
    case stale(AdvisorReportMetadata)
}

public struct AdvisorAnalysisPreview: Equatable, Sendable {
    public let newsItemCount: Int
    public let newsCoverage: AdvisorNewsCoverage

    public init(newsItemCount: Int, newsCoverage: AdvisorNewsCoverage) {
        self.newsItemCount = newsItemCount
        self.newsCoverage = newsCoverage
    }
}

public protocol AdvisorAnalysisServicing: Sendable {
    func generate() async throws -> AdvisorReport
    func generate(origin: AdvisorReportOrigin) async throws -> AdvisorReport
    func restoreLatest() async throws -> AdvisorRestoreResult
    func cancel() async
    func shutdown() async
    func clearLatest() async throws
    func preview() async throws -> AdvisorAnalysisPreview
    func historyPage(offset: Int, limit: Int) async throws -> AdvisorReportHistoryPage
    func historyPage(
        query: AdvisorReportHistoryQuery,
        offset: Int,
        limit: Int
    ) async throws -> AdvisorReportHistoryPage
    func historyRecord(id: String) async throws -> AdvisorReportHistoryRecord?
    func enumerateHistoryExportRecords(
        _ visit: @escaping @Sendable (AdvisorReportHistoryRecord) throws -> Void
    ) async throws
    func deleteHistory(ids: [String]) async throws
}

public extension AdvisorAnalysisServicing {
    func generate(origin: AdvisorReportOrigin) async throws -> AdvisorReport {
        try await generate()
    }

    func preview() async throws -> AdvisorAnalysisPreview {
        AdvisorAnalysisPreview(newsItemCount: 0, newsCoverage: .noBrief)
    }

    func historyPage(offset: Int, limit: Int) async throws -> AdvisorReportHistoryPage {
        AdvisorReportHistoryPage(reports: [], nextOffset: nil, totalCount: 0)
    }

    func historyPage(
        query: AdvisorReportHistoryQuery,
        offset: Int,
        limit: Int
    ) async throws -> AdvisorReportHistoryPage {
        guard query.isUnfiltered else { throw AdvisorAnalysisServiceError.invalidInput }
        return try await historyPage(offset: offset, limit: limit)
    }

    func historyRecord(id: String) async throws -> AdvisorReportHistoryRecord? { nil }
    func enumerateHistoryExportRecords(
        _ visit: @escaping @Sendable (AdvisorReportHistoryRecord) throws -> Void
    ) async throws {
        throw AdvisorAnalysisServiceError.storageFailure
    }
    func deleteHistory(ids: [String]) async throws {
        throw AdvisorAnalysisServiceError.storageFailure
    }
}

public protocol AdvisorAnalysisInputBuilding: Sendable {
    func build(ledger: LedgerSnapshot, generatedAt: Date, timeZone: TimeZone) throws
        -> AdvisorAnalysisInput
    func build(
        ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        officialNewsFacts: [AdvisorOfficialNewsFact]
    ) throws -> AdvisorAnalysisInput
    func build(
        ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        officialNewsFacts: [AdvisorOfficialNewsFact],
        newsCoverage: AdvisorNewsCoverage
    ) throws -> AdvisorAnalysisInput
}


public extension AdvisorAnalysisInputBuilding {
    func build(
        ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        officialNewsFacts: [AdvisorOfficialNewsFact]
    ) throws -> AdvisorAnalysisInput {
        guard officialNewsFacts.isEmpty else {
            throw AdvisorInputError.invalidCollection("officialNewsFacts")
        }
        return try build(ledger: ledger, generatedAt: generatedAt, timeZone: timeZone)
    }

    func build(
        ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        officialNewsFacts: [AdvisorOfficialNewsFact],
        newsCoverage: AdvisorNewsCoverage
    ) throws -> AdvisorAnalysisInput {
        try build(
            ledger: ledger,
            generatedAt: generatedAt,
            timeZone: timeZone,
            officialNewsFacts: officialNewsFacts
        ).applyingNewsCoverage(newsCoverage)
    }
}

public struct DefaultAdvisorAnalysisInputBuilder: AdvisorAnalysisInputBuilding, Sendable {
    private let analysisEvidenceState: AdvisorAnalysisEvidenceState?

    public init() {
        analysisEvidenceState = nil
    }

    init(analysisEvidenceState: AdvisorAnalysisEvidenceState) {
        self.analysisEvidenceState = analysisEvidenceState
    }

    public func build(
        ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone
    ) throws -> AdvisorAnalysisInput {
        try build(
            ledger: ledger,
            generatedAt: generatedAt,
            timeZone: timeZone,
            officialNewsFacts: []
        )
    }

    public func build(
        ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        officialNewsFacts: [AdvisorOfficialNewsFact]
    ) throws -> AdvisorAnalysisInput {
        let selection = analysisEvidenceState?.selection(
            for: ledger,
            generatedAt: generatedAt
        ) ?? AdvisorAnalysisEvidenceState.Selection(
            evidence: .empty,
            referenceDate: generatedAt
        )
        let report = try AnalysisPipeline().run(
            ledger: ledger,
            referenceDate: selection.referenceDate,
            staleAfterDays: 30,
            evidence: selection.evidence
        )
        let proposal = try? ActionPlanProposalBuilder(timeZone: timeZone).build(
            ledger: ledger,
            referenceDate: generatedAt
        )
        let accountEvidence = try AdvisorAccountEvidenceBuilder().build(ledger: ledger)
        return try AdvisorInputBuilder().build(
            report: report,
            proposal: proposal,
            officialNewsItemIDs: [],
            officialNewsFacts: officialNewsFacts,
            generatedAt: generatedAt,
            accountMetrics: accountEvidence.metrics
        )
    }
}

public actor AdvisorAnalysisService: AdvisorAnalysisServicing {
    public typealias CurrentLedger = @MainActor @Sendable () async -> LedgerSnapshot?

    private struct Generation: Sendable {
        let id: UUID
        let task: Task<AdvisorReport, Error>
    }

    private let provider: any AdvisorCandidateProviding
    private let repository: (any LatestAdvisorReportRepository)?
    private let historyRepository: (any AdvisorReportHistoryRepository)?
    private let currentLedger: CurrentLedger
    private let inputBuilder: any AdvisorAnalysisInputBuilding
    private let clock: any AppClock
    private let timeZone: TimeZone
    private let newsEvidenceLoader: any AdvisorNewsEvidenceLoading
    private let historyIDGenerator: @Sendable () -> UUID
    private var activeGeneration: Generation?
    private var isShutdown = false

    public init(
        provider: any AdvisorCandidateProviding,
        repository: any LatestAdvisorReportRepository,
        currentLedger: @escaping CurrentLedger,
        inputBuilder: any AdvisorAnalysisInputBuilding = DefaultAdvisorAnalysisInputBuilder(),
        newsEvidenceLoader: any AdvisorNewsEvidenceLoading = FinanceOnlyAdvisorNewsEvidenceLoader(),
        clock: any AppClock,
        timeZone: TimeZone
    ) {
        self.provider = provider
        self.repository = repository
        historyRepository = nil
        self.currentLedger = currentLedger
        self.inputBuilder = inputBuilder
        self.newsEvidenceLoader = newsEvidenceLoader
        historyIDGenerator = UUID.init
        self.clock = clock
        self.timeZone = timeZone
    }

    init(
        provider: any AdvisorCandidateProviding,
        historyRepository: any AdvisorReportHistoryRepository,
        currentLedger: @escaping CurrentLedger,
        inputBuilder: any AdvisorAnalysisInputBuilding = DefaultAdvisorAnalysisInputBuilder(),
        newsEvidenceLoader: any AdvisorNewsEvidenceLoading = FinanceOnlyAdvisorNewsEvidenceLoader(),
        clock: any AppClock,
        timeZone: TimeZone,
        historyIDGenerator: @escaping @Sendable () -> UUID = UUID.init
    ) {
        self.provider = provider
        repository = nil
        self.historyRepository = historyRepository
        self.currentLedger = currentLedger
        self.inputBuilder = inputBuilder
        self.newsEvidenceLoader = newsEvidenceLoader
        self.clock = clock
        self.timeZone = timeZone
        self.historyIDGenerator = historyIDGenerator
    }

    public func generate() async throws -> AdvisorReport {
        try await generate(origin: .manual)
    }

    public func generate(origin: AdvisorReportOrigin) async throws -> AdvisorReport {
        guard !isShutdown else { throw AdvisorAnalysisServiceError.cancelled }
        let generation: Generation
        if let activeGeneration {
            generation = activeGeneration
        } else {
            let id = UUID()
            let provider = provider
            let repository = repository
            let historyRepository = historyRepository
            let currentLedger = currentLedger
            let inputBuilder = inputBuilder
            let generatedAt = clock.now()
            let timeZone = timeZone
            let newsEvidenceLoader = newsEvidenceLoader
            let task = Task<AdvisorReport, Error> {
                try await Self.performGeneration(
                    provider: provider,
                    repository: repository,
                    historyRepository: historyRepository,
                    currentLedger: currentLedger,
                    inputBuilder: inputBuilder,
                    newsEvidenceLoader: newsEvidenceLoader,
                    generatedAt: generatedAt,
                    timeZone: timeZone,
                    origin: origin,
                    historyIDGenerator: historyIDGenerator
                )
            }
            generation = Generation(id: id, task: task)
            activeGeneration = generation
            Task { [weak self, task, id] in
                _ = await task.result
                await self?.clearGeneration(if: id)
            }
        }
        do {
            let report = try await AdvisorSharedTaskWaiter.wait(for: generation.task)
            clearGeneration(if: generation.id)
            return report
        } catch {
            if !(error is CancellationError && Task.isCancelled) {
                clearGeneration(if: generation.id)
            }
            throw Self.map(error)
        }
    }

    public func restoreLatest() async throws -> AdvisorRestoreResult {
        guard !isShutdown else { throw AdvisorAnalysisServiceError.cancelled }
        let stored: StoredLatestAdvisorReport
        do {
            let value = if let historyRepository {
                try await historyRepository.latest()?.storedReport
            } else {
                try await repository?.load()
            }
            guard let value else { return .none }
            stored = value
        } catch {
            throw Self.map(error)
        }
        let currentLedgerValue = await currentLedger()
        do { try Task.checkCancellation() } catch {
            throw AdvisorAnalysisServiceError.cancelled
        }
        guard let ledger = currentLedgerValue else {
            throw AdvisorAnalysisServiceError.ledgerUnavailable
        }
        let input: AdvisorAnalysisInput
        do {
            input = try inputBuilder.build(
                ledger: ledger,
                generatedAt: stored.metadata.generatedAt,
                timeZone: timeZone
            )
        } catch {
            return .stale(stored.metadata)
        }
        do {
            return .current(try stored.restore(against: input))
        } catch StoredLatestAdvisorReportError.stale {
            return .stale(stored.metadata)
        } catch {
            throw AdvisorAnalysisServiceError.corruptStorage
        }
    }

    public func cancel() async {
        guard let generation = activeGeneration else { return }
        generation.task.cancel()
        _ = await generation.task.result
        clearGeneration(if: generation.id)
    }

    public func shutdown() async {
        guard !isShutdown else { return }
        isShutdown = true
        await cancel()
    }

    public func clearLatest() async throws {
        guard !isShutdown else { throw AdvisorAnalysisServiceError.cancelled }
        do {
            if let historyRepository, let latest = try await historyRepository.latest() {
                try await historyRepository.remove(id: latest.id)
            } else {
                try await repository?.clear()
            }
        } catch {
            throw Self.map(error)
        }
    }

    public func preview() async throws -> AdvisorAnalysisPreview {
        guard !isShutdown else { throw AdvisorAnalysisServiceError.cancelled }
        guard let ledger = await currentLedger() else {
            throw AdvisorAnalysisServiceError.ledgerUnavailable
        }
        let selection = await Self.loadNewsSelection(
            newsEvidenceLoader,
            ledger: ledger,
            generatedAt: clock.now(),
            timeZone: timeZone,
            providerID: provider.providerID
        )
        return AdvisorAnalysisPreview(
            newsItemCount: selection.cloudFacts.count,
            newsCoverage: selection.coverage
        )
    }

    public func historyPage(offset: Int, limit: Int) async throws -> AdvisorReportHistoryPage {
        guard !isShutdown else { throw AdvisorAnalysisServiceError.cancelled }
        guard let historyRepository else {
            return AdvisorReportHistoryPage(reports: [], nextOffset: nil, totalCount: 0)
        }
        do { return try await historyRepository.page(offset: offset, limit: limit) }
        catch { throw Self.map(error) }
    }

    public func historyPage(
        query: AdvisorReportHistoryQuery,
        offset: Int,
        limit: Int
    ) async throws -> AdvisorReportHistoryPage {
        guard !isShutdown else { throw AdvisorAnalysisServiceError.cancelled }
        guard let historyRepository else {
            return AdvisorReportHistoryPage(reports: [], nextOffset: nil, totalCount: 0)
        }
        do {
            return try await historyRepository.page(
                query: query,
                offset: offset,
                limit: limit
            )
        } catch { throw Self.map(error) }
    }

    public func historyRecord(id: String) async throws -> AdvisorReportHistoryRecord? {
        guard !isShutdown else { throw AdvisorAnalysisServiceError.cancelled }
        guard let historyRepository else { return nil }
        do { return try await historyRepository.load(id: id) }
        catch { throw Self.map(error) }
    }

    public func enumerateHistoryExportRecords(
        _ visit: @escaping @Sendable (AdvisorReportHistoryRecord) throws -> Void
    ) async throws {
        guard !isShutdown else { throw AdvisorAnalysisServiceError.cancelled }
        guard let historyRepository else {
            throw AdvisorAnalysisServiceError.storageFailure
        }
        do { try await historyRepository.enumerateExportRecords(visit) }
        catch { throw Self.map(error) }
    }

    public func deleteHistory(ids: [String]) async throws {
        guard !isShutdown else { throw AdvisorAnalysisServiceError.cancelled }
        guard let historyRepository else {
            throw AdvisorAnalysisServiceError.storageFailure
        }
        do { try await historyRepository.remove(ids: ids) }
        catch { throw Self.map(error) }
    }

    private func clearGeneration(if id: UUID) {
        guard activeGeneration?.id == id else { return }
        activeGeneration = nil
    }

    func hasActiveGenerationForTesting() -> Bool {
        activeGeneration != nil
    }

    private static func performGeneration(
        provider: any AdvisorCandidateProviding,
        repository: (any LatestAdvisorReportRepository)?,
        historyRepository: (any AdvisorReportHistoryRepository)?,
        currentLedger: CurrentLedger,
        inputBuilder: any AdvisorAnalysisInputBuilding,
        newsEvidenceLoader: any AdvisorNewsEvidenceLoading,
        generatedAt: Date,
        timeZone: TimeZone,
        origin: AdvisorReportOrigin,
        historyIDGenerator: @Sendable () -> UUID
    ) async throws -> AdvisorReport {
        try Task.checkCancellation()
        guard let expectedProvider = CloudAdvisorProviderID(rawValue: provider.providerID) else {
            throw AdvisorAnalysisServiceError.invalidProviderIdentity
        }
        let initialLedger = await currentLedger()
        try Task.checkCancellation()
        guard let ledger = initialLedger else {
            throw AdvisorAnalysisServiceError.ledgerUnavailable
        }
        let input: AdvisorAnalysisInput
        let newsSelection = await loadNewsSelection(
            newsEvidenceLoader,
            ledger: ledger,
            generatedAt: generatedAt,
            timeZone: timeZone,
            providerID: expectedProvider.rawValue
        )
        do {
            input = try inputBuilder.build(
                ledger: ledger,
                generatedAt: generatedAt,
                timeZone: timeZone,
                officialNewsFacts: newsSelection.cloudFacts,
                newsCoverage: newsSelection.coverage
            )
        } catch {
            throw AdvisorAnalysisServiceError.invalidInput
        }

        try Task.checkCancellation()
        let repositorySnapshot: AdvisorReportRepositorySnapshot?
        do {
            if let historyRepository {
                try await historyRepository.ensureCapacity()
                repositorySnapshot = nil
            } else if let repository {
                repositorySnapshot = try await repository.snapshot()
            } else {
                throw AdvisorAnalysisServiceError.storageFailure
            }
        } catch { throw map(error) }
        try Task.checkCancellation()
        let result = try await provider.generateCandidate(for: input)
        try Task.checkCancellation()

        let currentLedgerValue = await currentLedger()
        try Task.checkCancellation()
        guard let current = currentLedgerValue else {
            throw AdvisorAnalysisServiceError.ledgerUnavailable
        }
        let currentInput: AdvisorAnalysisInput
        do {
            currentInput = try inputBuilder.build(
                ledger: current,
                generatedAt: generatedAt,
                timeZone: timeZone,
                officialNewsFacts: newsSelection.cloudFacts,
                newsCoverage: newsSelection.coverage
            )
        } catch {
            throw AdvisorAnalysisServiceError.staleInput
        }
        guard currentInput == input else {
            throw AdvisorAnalysisServiceError.staleInput
        }
        guard result.providerID == expectedProvider.rawValue,
              result.requestModelID == expectedProvider.modelID,
              result.responseModelID == expectedProvider.modelID,
              result.promptVersion == expectedProvider.promptVersion else {
            throw AdvisorAnalysisServiceError.invalidProviderIdentity
        }

        let guarded: GuardedAdvisorCandidate
        do {
            guarded = try AdvisorCandidateValidator().validate(
                candidate: result.candidate,
                against: input
            )
        } catch {
            throw AdvisorAnalysisServiceError.invalidCandidate
        }
        try Task.checkCancellation()

        let audit: AdvisorAuditMetadata
        let report: AdvisorReport
        do {
            audit = try AdvisorAuditMetadata(
                providerID: result.providerID,
                requestModelID: result.requestModelID,
                responseModelID: result.responseModelID,
                promptVersion: result.promptVersion,
                generatedAt: generatedAt,
                validationStatus: .validated,
                inputDigest: input.canonicalDigest,
                generationSource: result.generationSource
            )
            report = try AdvisorReport.finalize(
                guarded: guarded,
                audit: audit,
                labelSnapshot: AdvisorReportLabelSnapshot(
                    ledger: ledger,
                    candidate: result.candidate
                ),
                availableNewsEvidence: newsSelection.localEvidence,
                newsCoverage: newsSelection.coverage
            )
        } catch {
            throw AdvisorAnalysisServiceError.invalidCandidate
        }

        try Task.checkCancellation()
        let storedReport: StoredLatestAdvisorReport
        let writeReceipt: AdvisorReportWriteReceipt?
        let historyRecord: AdvisorReportHistoryRecord?
        do {
            storedReport = try StoredLatestAdvisorReport(report: report)
            if let historyRepository {
                let semanticDigest = try input.semanticDigest()
                let previousSemanticDigest = try await historyRepository.latest()?
                    .semanticInputDigest
                let record = try AdvisorReportHistoryRecord(
                    id: historyIDGenerator(),
                    origin: origin,
                    report: report,
                    input: input,
                    semanticInputChanged: previousSemanticDigest.map {
                        $0 != semanticDigest
                    }
                )
                try await historyRepository.append(record)
                historyRecord = record
                writeReceipt = nil
            } else if let repository, let repositorySnapshot {
                writeReceipt = try await repository.save(
                    storedReport,
                    expected: repositorySnapshot.anchor
                )
                historyRecord = nil
            } else {
                throw AdvisorAnalysisServiceError.storageFailure
            }
        } catch {
            throw map(error)
        }
        do {
            try Task.checkCancellation()
            let persistedLedgerValue = await currentLedger()
            try Task.checkCancellation()
            guard let persistedLedger = persistedLedgerValue else {
                throw AdvisorAnalysisServiceError.staleInput
            }
            let persistedInput = try inputBuilder.build(
                ledger: persistedLedger,
                generatedAt: generatedAt,
                timeZone: timeZone,
                officialNewsFacts: newsSelection.cloudFacts,
                newsCoverage: newsSelection.coverage
            )
            guard persistedInput == input else {
                throw AdvisorAnalysisServiceError.staleInput
            }
            try Task.checkCancellation()
        } catch {
            let reason: AdvisorAnalysisRollbackReason = error is CancellationError
                ? .cancelled : .staleInput
            if let historyRepository, let historyRecord {
                do { try await historyRepository.remove(id: historyRecord.id) }
                catch { throw AdvisorAnalysisServiceError.rollbackUncertain(reason: reason) }
            } else if let repository, let repositorySnapshot, let writeReceipt {
                try await rollback(
                    previous: repositorySnapshot.report,
                    invalid: storedReport,
                    receipt: writeReceipt,
                    reason: reason,
                    repository: repository
                )
            }
            if error is CancellationError { throw CancellationError() }
            throw AdvisorAnalysisServiceError.staleInput
        }
        return report
    }

    private static func loadNewsSelection(
        _ loader: any AdvisorNewsEvidenceLoading,
        ledger: LedgerSnapshot,
        generatedAt: Date,
        timeZone: TimeZone,
        providerID: String
    ) async -> AdvisorNewsSelection {
        do {
            return try await loader.selection(
                for: ledger,
                generatedAt: generatedAt,
                timeZone: timeZone,
                providerID: providerID
            )
        } catch {
            return .unavailable
        }
    }

    private static func rollback(
        previous: StoredLatestAdvisorReport?,
        invalid: StoredLatestAdvisorReport,
        receipt: AdvisorReportWriteReceipt,
        reason: AdvisorAnalysisRollbackReason,
        repository: any LatestAdvisorReportRepository
    ) async throws {
        let cleanup = Task.detached {
            do {
                try await repository.rollback(expected: receipt, restoring: previous)
            } catch EncryptedLatestAdvisorReportRepositoryError.conflict {
                do {
                    let concurrent = try await repository.load()
                    guard concurrent?.metadata.reportDigest != invalid.metadata.reportDigest else {
                        throw AdvisorAnalysisServiceError.rollbackFailed(
                            reason: reason,
                            storageError: .conflict
                        )
                    }
                } catch let serviceError as AdvisorAnalysisServiceError {
                    throw serviceError
                } catch let storageError as EncryptedLatestAdvisorReportRepositoryError {
                    throw AdvisorAnalysisServiceError.rollbackFailed(
                        reason: reason,
                        storageError: storageError
                    )
                } catch {
                    throw AdvisorAnalysisServiceError.rollbackUncertain(reason: reason)
                }
            } catch EncryptedLatestAdvisorReportRepositoryError.uncertainState {
                throw AdvisorAnalysisServiceError.rollbackUncertain(reason: reason)
            } catch let storageError as EncryptedLatestAdvisorReportRepositoryError {
                throw AdvisorAnalysisServiceError.rollbackFailed(
                    reason: reason,
                    storageError: storageError
                )
            } catch {
                throw AdvisorAnalysisServiceError.rollbackUncertain(reason: reason)
            }
        }
        try await cleanup.value
    }

    private static func map(_ error: Error) -> AdvisorAnalysisServiceError {
        if let serviceError = error as? AdvisorAnalysisServiceError { return serviceError }
        if error is CancellationError { return .cancelled }
        if let providerError = error as? AdvisorProviderError {
            return providerError == .cancelled ? .cancelled : .provider(providerError)
        }
        if let storageError = error as? EncryptedLatestAdvisorReportRepositoryError {
            switch storageError {
            case .conflict: return .storageConflict
            case .lockTimeout: return .storageLocked
            case .replayDetected: return .replayDetected
            case .unsupportedSchema, .decryptionFailed, .corruptState, .stateTooLarge,
                    .insecurePermissions, .unsafeStorage, .writeVerificationFailed,
                    .uncertainState:
                return .corruptStorage
            case .encryptionFailed, .storage:
                return .storageFailure
            }
        }
        if let historyError = error as? AdvisorReportHistoryRepositoryError {
            switch historyError {
            case .capacityReached(let maximum):
                return .historyCapacityReached(maximumReports: maximum)
            case .replayDetected: return .replayDetected
            case .database: return .storageFailure
            case .invalidPage, .invalidDeletion, .duplicateRecord, .unsupportedSchema, .decryptionFailed,
                    .encryptionFailed, .corruptState, .recordTooLarge,
                    .ciphertextTooLarge, .insecurePermissions, .uncertainState,
                    .committedStateUncertain, .notFound:
                return .corruptStorage
            }
        }
        return .storageFailure
    }
}

private final class AdvisorSharedTaskWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<AdvisorReport, Error>?
    private var cancellationRequested = false
    private var finished = false

    static func wait(for task: Task<AdvisorReport, Error>) async throws -> AdvisorReport {
        let waiter = AdvisorSharedTaskWaiter()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiter.install(continuation)
                Task { waiter.resolve(await task.result) }
            }
        } onCancel: {
            waiter.cancel()
        }
    }

    private func install(_ value: CheckedContinuation<AdvisorReport, Error>) {
        lock.lock()
        if cancellationRequested {
            finished = true
            lock.unlock()
            value.resume(throwing: CancellationError())
            return
        }
        continuation = value
        lock.unlock()
    }

    private func cancel() {
        lock.lock()
        cancellationRequested = true
        guard !finished, let continuation else {
            lock.unlock()
            return
        }
        finished = true
        self.continuation = nil
        lock.unlock()
        continuation.resume(throwing: CancellationError())
    }

    private func resolve(_ result: Result<AdvisorReport, Error>) {
        lock.lock()
        guard !finished, let continuation else {
            lock.unlock()
            return
        }
        finished = true
        self.continuation = nil
        lock.unlock()
        continuation.resume(with: result)
    }
}
