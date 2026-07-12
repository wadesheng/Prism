import Foundation
import Testing
@testable import Prism

@Suite("Market data foreground controller")
struct MarketDataControllerTests {
    private let now = Date(timeIntervalSince1970: 1_783_728_000)

    @Test("Manual refresh applies one validated proposal and publishes presentation state")
    @MainActor
    func manualRefresh() async throws {
        let asset = try makeAsset()
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let repository = InMemoryLedgerRepository(snapshot: snapshot)
        let store = AppStore(repository: repository, clock: ControllerClock(now))
        await store.load()
        let quote = try makeQuote(instrument: asset.instrumentIdentifier!)
        let controller = MarketDataController(
            store: store,
            service: MarketRefreshService(
                quoteProvider: try ControllerQuoteProvider(quote: quote)
            ),
            clock: ControllerClock(now)
        )

        await controller.refresh()

        #expect(store.snapshot?.revision == 3)
        #expect(controller.proposal?.valuationUpdates.count == 1)
        #expect(controller.presentation?.rows.first?.status == .delayed)
        #expect(controller.lastRefreshAt == now)
        #expect(controller.lastErrorMessage == nil)
    }

    @Test("A fetched quote that cannot be persisted records one failed final event")
    @MainActor
    func persistenceFailureIsDiagnosed() async throws {
        let asset = try makeAsset()
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let store = AppStore(
            repository: FailingMarketSaveRepository(snapshot: snapshot),
            clock: ControllerClock(now)
        )
        await store.load()
        let quote = try makeQuote(instrument: asset.instrumentIdentifier!)
        var events: [(LocalDiagnosticEventCode, LocalDiagnosticResult)] = []
        let controller = MarketDataController(
            store: store,
            service: MarketRefreshService(
                quoteProvider: try ControllerQuoteProvider(quote: quote)
            ),
            clock: ControllerClock(now),
            diagnosticsRecorder: { event, result, _ in events.append((event, result)) }
        )

        await controller.refresh()

        #expect(events.map(\.0) == [.marketDataRefreshed])
        #expect(events.map(\.1) == [.failed])
        #expect(controller.lastErrorMessage != nil)
    }

    @Test("Missing commercial quote entitlement is explicit without mutating the ledger")
    @MainActor
    func unlicensedQuoteProvider() async throws {
        let asset = try makeAsset()
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: snapshot),
            clock: ControllerClock(now)
        )
        await store.load()
        let controller = MarketDataController(
            store: store,
            service: MarketRefreshService(),
            quoteAccess: .unlicensed,
            clock: ControllerClock(now)
        )

        await controller.refresh()

        #expect(store.snapshot == snapshot)
        #expect(controller.presentation?.overallStatus == .unlicensed)
        #expect(
            controller.proposal?.issues.contains(
                .quoteProvider(.licenseNotPermitted)
            ) == true
        )
    }

    @Test("Refresh deadline follows the earliest TTL or license boundary")
    @MainActor
    func refreshDeadline() async throws {
        let asset = try makeAsset()
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: snapshot),
            clock: ControllerClock(now)
        )
        await store.load()
        let quote = try makeQuote(instrument: asset.instrumentIdentifier!)
        let controller = MarketDataController(
            store: store,
            service: MarketRefreshService(
                quoteProvider: try ControllerQuoteProvider(
                    quote: quote,
                    ttlSeconds: 3_600,
                    licenseValidThrough: now.addingTimeInterval(900)
                )
            ),
            clock: ControllerClock(now),
            refreshInterval: 86_400
        )

        await controller.refresh()

        #expect(controller.nextRefreshDeadline == now.addingTimeInterval(900))
        #expect(!controller.refreshIsDue(at: now.addingTimeInterval(899)))
        #expect(controller.refreshIsDue(at: now.addingTimeInterval(901)))
    }

    @Test("Replacing a service cancels and invalidates its suspended refresh")
    @MainActor
    func replacementInvalidatesRefresh() async throws {
        let asset = try makeAsset()
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: snapshot),
            clock: ControllerClock(now)
        )
        await store.load()
        let signal = AsyncSignal()
        let provider = try SleepingControllerQuoteProvider(
            quote: makeQuote(instrument: asset.instrumentIdentifier!),
            signal: signal
        )
        let controller = MarketDataController(
            store: store,
            service: MarketRefreshService(quoteProvider: provider),
            clock: ControllerClock(now)
        )

        let refresh = Task { await controller.refresh() }
        await signal.waitUntilSignalled()
        await controller.replaceService(
            MarketRefreshService(),
            quoteAccess: .unlicensed
        )
        await refresh.value

        #expect(store.snapshot == snapshot)
        #expect(controller.proposal == nil)
        #expect(controller.lastRefreshAt == nil)
        #expect(!controller.isRefreshing)
    }

    @Test("App deactivation cancels a manual refresh owned by the controller")
    @MainActor
    func deactivationCancelsManualRefresh() async throws {
        let asset = try makeAsset()
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: snapshot),
            clock: ControllerClock(now)
        )
        await store.load()
        let signal = AsyncSignal()
        let provider = try SleepingControllerQuoteProvider(
            quote: makeQuote(instrument: asset.instrumentIdentifier!),
            signal: signal
        )
        let controller = MarketDataController(
            store: store,
            service: MarketRefreshService(quoteProvider: provider),
            clock: ControllerClock(now)
        )

        let refresh = Task { await controller.refresh() }
        await signal.waitUntilSignalled()
        await controller.stopScheduling()
        await refresh.value

        #expect(store.snapshot == snapshot)
        #expect(controller.proposal == nil)
        #expect(controller.lastRefreshAt == nil)
        #expect(!controller.isRefreshing)
    }

    @Test("A ledger revision race never publishes an unapplied proposal")
    @MainActor
    func revisionRace() async throws {
        let asset = try makeAsset()
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let store = AppStore(
            repository: InMemoryLedgerRepository(snapshot: snapshot),
            clock: ControllerClock(now)
        )
        await store.load()
        let signal = AsyncSignal()
        let gate = AsyncGate()
        let provider = try GatedControllerQuoteProvider(
            quote: makeQuote(instrument: asset.instrumentIdentifier!),
            signal: signal,
            gate: gate
        )
        let controller = MarketDataController(
            store: store,
            service: MarketRefreshService(quoteProvider: provider),
            clock: ControllerClock(now)
        )

        let refresh = Task { await controller.refresh() }
        await signal.waitUntilSignalled()
        await store.addAsset(try makeAsset(name: "Microsoft", symbol: "MSFT"))
        await gate.open()
        await refresh.value

        #expect(store.snapshot?.revision == 3)
        #expect(controller.proposal == nil)
        #expect(controller.lastRefreshAt == nil)
        #expect(controller.lastErrorMessage != nil)
    }

    @Test("Global refresh reloads the ledger before refreshing market data")
    @MainActor
    func reloadLedgerFirst() async throws {
        let asset = try makeAsset()
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let repository = CountingLedgerRepository(snapshot: snapshot)
        let store = AppStore(repository: repository, clock: ControllerClock(now))
        await store.load()
        let controller = MarketDataController(
            store: store,
            service: MarketRefreshService(),
            quoteAccess: .unlicensed,
            clock: ControllerClock(now)
        )

        await controller.reloadLedgerAndRefresh()

        #expect(await repository.loadCount == 2)
        #expect(controller.proposal?.ledgerRevision == snapshot.revision)
    }

    @Test("Deactivation during a ledger reload prevents a later provider request")
    @MainActor
    func deactivationDuringReload() async throws {
        let asset = try makeAsset()
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let loadSignal = AsyncSignal()
        let loadGate = AsyncGate()
        let repository = GatedReloadLedgerRepository(
            snapshot: snapshot,
            signal: loadSignal,
            gate: loadGate
        )
        let store = AppStore(repository: repository, clock: ControllerClock(now))
        await store.load()
        let providerCalls = CallCounter()
        let provider = try CountingControllerQuoteProvider(
            quote: makeQuote(instrument: asset.instrumentIdentifier!),
            calls: providerCalls
        )
        let controller = MarketDataController(
            store: store,
            service: MarketRefreshService(quoteProvider: provider),
            clock: ControllerClock(now)
        )

        let reload = Task { await controller.reloadLedgerAndRefresh() }
        await loadSignal.waitUntilSignalled()
        let stop = Task { await controller.stopScheduling() }
        await Task.yield()
        await loadGate.open()
        await stop.value
        await reload.value

        #expect(await providerCalls.value == 0)
        #expect(controller.proposal == nil)
        #expect(!controller.isRefreshing)
    }

    @Test("Service replacement waits for an in-progress atomic ledger save")
    @MainActor
    func replacementWaitsForSave() async throws {
        let asset = try makeAsset()
        let snapshot = try makeSnapshot(asset: asset, revision: 2)
        let saveSignal = AsyncSignal()
        let saveGate = AsyncGate()
        let repository = GatedSaveLedgerRepository(
            snapshot: snapshot,
            signal: saveSignal,
            gate: saveGate
        )
        let store = AppStore(repository: repository, clock: ControllerClock(now))
        await store.load()
        let provider = try ControllerQuoteProvider(
            quote: makeQuote(instrument: asset.instrumentIdentifier!)
        )
        let controller = MarketDataController(
            store: store,
            service: MarketRefreshService(quoteProvider: provider),
            clock: ControllerClock(now)
        )

        let refresh = Task { await controller.refresh() }
        await saveSignal.waitUntilSignalled()
        let replacement = Task {
            await controller.replaceService(
                MarketRefreshService(),
                quoteAccess: .unlicensed
            )
        }
        await Task.yield()
        await saveGate.open()
        #expect(await replacement.value)
        await refresh.value
        await controller.refresh()

        #expect(store.snapshot?.revision == 3)
        #expect(await repository.saveCount == 1)
        #expect(controller.proposal?.ledgerRevision == 3)
        #expect(controller.presentation?.overallStatus == .unlicensed)
        #expect(controller.lastErrorMessage == nil)
    }

    private func makeAsset(
        name: String = "Apple",
        symbol: String = "AAPL"
    ) throws -> Asset {
        try Asset(
            name: name,
            category: .stock,
            market: .unitedStates,
            currency: .usd,
            liquidity: .high,
            instrumentIdentifier: InstrumentIdentifier(venue: .nasdaq, symbol: symbol),
            quantity: 10
        )
    }

    private func makeSnapshot(asset: Asset, revision: Int) throws -> LedgerSnapshot {
        try LedgerSnapshot(
            portfolio: Portfolio(assets: [asset]),
            exchangeRateBook: ExchangeRateBook(rates: [], snapshotDate: now),
            reportingCurrency: .usd,
            revision: revision,
            updatedAt: now
        )
    }

    private func makeQuote(instrument: InstrumentIdentifier) throws -> MarketQuote {
        let marketTime = now.addingTimeInterval(-120)
        let provenance = try ExternalDataProvenance(
            providerID: "controller-test",
            sourceName: "Controller Test",
            sourceURL: URL(string: "https://example.com/data")!,
            retrievedAt: now,
            marketTime: marketTime,
            isDelayed: true,
            delaySeconds: 120,
            licenseID: "commercial-test",
            permittedUse: .commercialDisplay,
            termsURL: URL(string: "https://example.com/terms")!
        )
        return try MarketQuote(
            instrument: instrument,
            price: Money(20, currency: .usd),
            marketTime: marketTime,
            provenance: provenance
        )
    }
}

private struct ControllerClock: AppClock {
    let value: Date
    init(_ value: Date) { self.value = value }
    func now() -> Date { value }
}

private struct ControllerQuoteProvider: QuoteProvider {
    let descriptor: ProviderDescriptor
    let quote: MarketQuote

    private let licenseValidThrough: Date?

    init(
        quote: MarketQuote,
        ttlSeconds: Int = 3_600,
        licenseValidThrough: Date? = nil
    ) throws {
        descriptor = try ProviderDescriptor(
            providerID: "controller-test",
            displayName: "Controller Test",
            quoteTTLSeconds: ttlSeconds,
            fxTTLSeconds: nil
        )
        self.quote = quote
        self.licenseValidThrough = licenseValidThrough
    }

    func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date? { licenseValidThrough }

    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote] {
        [quote]
    }
}

private actor AsyncSignal {
    private var signalled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        signalled = true
        let current = waiters
        waiters.removeAll()
        current.forEach { $0.resume() }
    }

    func waitUntilSignalled() async {
        guard !signalled else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let current = waiters
        waiters.removeAll()
        current.forEach { $0.resume() }
    }
}

private struct SleepingControllerQuoteProvider: QuoteProvider {
    let descriptor: ProviderDescriptor
    let quote: MarketQuote
    let signal: AsyncSignal

    init(quote: MarketQuote, signal: AsyncSignal) throws {
        descriptor = try ProviderDescriptor(
            providerID: "sleeping-controller-test",
            displayName: "Sleeping Controller Test",
            quoteTTLSeconds: 3_600,
            fxTTLSeconds: nil
        )
        self.quote = quote
        self.signal = signal
    }

    func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date? { nil }

    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote] {
        await signal.signal()
        try await Task.sleep(for: .seconds(60))
        return [quote]
    }
}

private struct GatedControllerQuoteProvider: QuoteProvider {
    let descriptor: ProviderDescriptor
    let quote: MarketQuote
    let signal: AsyncSignal
    let gate: AsyncGate

    init(quote: MarketQuote, signal: AsyncSignal, gate: AsyncGate) throws {
        descriptor = try ProviderDescriptor(
            providerID: "controller-test",
            displayName: "Gated Controller Test",
            quoteTTLSeconds: 3_600,
            fxTTLSeconds: nil
        )
        self.quote = quote
        self.signal = signal
        self.gate = gate
    }

    func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date? { nil }

    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote] {
        await signal.signal()
        await gate.wait()
        return [quote]
    }
}

private actor CountingLedgerRepository: LedgerRepository {
    private let snapshot: LedgerSnapshot
    private(set) var loadCount = 0

    init(snapshot: LedgerSnapshot) {
        self.snapshot = snapshot
    }

    func load() async throws -> LedgerSnapshot {
        loadCount += 1
        return snapshot
    }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {}
}

private actor FailingMarketSaveRepository: LedgerRepository {
    private let snapshot: LedgerSnapshot
    init(snapshot: LedgerSnapshot) { self.snapshot = snapshot }
    func load() async throws -> LedgerSnapshot { snapshot }
    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        throw FailingMarketSaveError.expected
    }
}

private enum FailingMarketSaveError: Error { case expected }

private actor CallCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private struct CountingControllerQuoteProvider: QuoteProvider {
    let descriptor: ProviderDescriptor
    let quote: MarketQuote
    let calls: CallCounter

    init(quote: MarketQuote, calls: CallCounter) throws {
        descriptor = try ProviderDescriptor(
            providerID: "controller-test",
            displayName: "Counting Controller Test",
            quoteTTLSeconds: 3_600,
            fxTTLSeconds: nil
        )
        self.quote = quote
        self.calls = calls
    }

    func commercialUseValidThrough(
        for instruments: [InstrumentIdentifier],
        now: Date
    ) throws -> Date? { nil }

    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote] {
        await calls.increment()
        return [quote]
    }
}

private actor GatedReloadLedgerRepository: LedgerRepository {
    private var snapshot: LedgerSnapshot
    private var loadCount = 0
    private let signal: AsyncSignal
    private let gate: AsyncGate

    init(snapshot: LedgerSnapshot, signal: AsyncSignal, gate: AsyncGate) {
        self.snapshot = snapshot
        self.signal = signal
        self.gate = gate
    }

    func load() async throws -> LedgerSnapshot {
        loadCount += 1
        if loadCount > 1 {
            await signal.signal()
            await gate.wait()
        }
        return snapshot
    }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        self.snapshot = snapshot
    }
}

private actor GatedSaveLedgerRepository: LedgerRepository {
    private var snapshot: LedgerSnapshot
    private(set) var saveCount = 0
    private let signal: AsyncSignal
    private let gate: AsyncGate

    init(snapshot: LedgerSnapshot, signal: AsyncSignal, gate: AsyncGate) {
        self.snapshot = snapshot
        self.signal = signal
        self.gate = gate
    }

    func load() async throws -> LedgerSnapshot { snapshot }

    func save(_ snapshot: LedgerSnapshot, expectedRevision: Int) async throws {
        guard self.snapshot.revision == expectedRevision else {
            throw LedgerRepositoryError.staleRevision(
                current: self.snapshot.revision,
                attempted: expectedRevision
            )
        }
        saveCount += 1
        await signal.signal()
        await gate.wait()
        self.snapshot = snapshot
    }
}
