# Market Data Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a production-safe market identity, quote/FX Provider, encrypted cache, freshness, and ledger-application foundation for A-share, Hong Kong, and US assets without granting Providers direct ledger access.

**Architecture:** External data enters through bounded `Sendable` Provider protocols and immutable provenance envelopes. A separate encrypted cache retains the most recent successful response and explicit stale fallbacks; a controller validates identity, currency, timestamp, and license before asking `AppStore` to atomically apply valuations/rates. Providers never receive `AppStore` or repository references. Twelve Data is compiled as an adapter but production-enabled only with a declared business entitlement; ECB reference FX is labeled informational/reference data.

**Tech Stack:** Swift 6.3, Foundation `URLSession`, CryptoKit ChaChaPoly, macOS Keychain, Swift Testing, existing SwiftPM macOS app.

**Commercial-source decision:** Alpha Vantage and Twelve Data personal/free access is not a commercial redistribution license. The shipping path must fail closed unless an adapter has a valid commercial entitlement record. References: [Alpha Vantage terms](https://www.alphavantage.co/terms_of_service/), [Twelve Data commercial usage](https://support.twelvedata.com/en/articles/5332349-commercial-and-personal-usage), [Twelve Data market coverage](https://twelvedata.com/stocks), [ECB reference rates](https://data.ecb.europa.eu/key-figures/ecb-interest-rates-and-exchange-rates/exchange-rates).

---

### Task 1: Namespaced Instrument Identity

**Files:**
- Create: `Sources/Prism/Domain/Market/InstrumentIdentifier.swift`
- Modify: `Sources/Prism/Domain/Ledger/Asset.swift`
- Modify: `Sources/Prism/Features/Assets/AssetEditor.swift`
- Modify: `Sources/Prism/Stores/AppStore.swift`
- Test: `Tests/PrismTests/InstrumentIdentifierTests.swift`
- Test: `Tests/PrismTests/AssetEditorDraftTests.swift`

- [x] **Step 1: Write failing identity and legacy-decoding tests**

```swift
@Test func namespacesPreventTickerCollisions() throws {
    let sh = try InstrumentIdentifier(venue: .shanghai, symbol: "600519")
    let hk = try InstrumentIdentifier(venue: .hongKong, symbol: "600519")
    #expect(sh != hk)
    #expect(sh.canonical == "XSHG:600519")
}

@Test func legacyAssetWithoutInstrumentStillDecodes() throws {
    let asset = try decodeLegacyAssetJSONWithout("instrumentIdentifier")
    #expect(asset.instrumentIdentifier == nil)
}
```

- [x] **Step 2: Run `swift test --filter InstrumentIdentifierTests` and verify missing-type failures**

- [x] **Step 3: Implement bounded identity and optional Asset field**

```swift
public enum TradingVenue: String, Codable, CaseIterable, Sendable {
    case shanghai = "XSHG"
    case shenzhen = "XSHE"
    case hongKong = "XHKG"
    case nasdaq = "XNAS"
    case newYork = "XNYS"
    case nyseArca = "ARCX"
}

public struct InstrumentIdentifier: Codable, Hashable, Sendable {
    public let venue: TradingVenue
    public let symbol: String
    public var canonical: String { "\(venue.rawValue):\(symbol)" }

    public init(venue: TradingVenue, symbol: String) throws {
        let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard (1...32).contains(normalized.utf8.count),
              normalized.range(of: #"^[A-Z0-9][A-Z0-9.\-]*$"#, options: .regularExpression) != nil
        else { throw InstrumentIdentifierError.invalidSymbol }
        self.venue = venue
        self.symbol = normalized
    }
}
```

Add `instrumentIdentifier: InstrumentIdentifier? = nil` to `Asset`, use `decodeIfPresent` for schema compatibility, preserve it in every AppStore archive/update reconstruction, and add venue/symbol controls only for stock/fund assets.

- [x] **Step 4: Run identity, asset, AppStore, encrypted legacy migration, and full tests**

- [x] **Step 5: Commit `feat: add namespaced market instrument identity`**

### Task 2: Provenance, License, Quote, and FX Envelopes

**Files:**
- Create: `Sources/Prism/Domain/Market/ExternalDataProvenance.swift`
- Create: `Sources/Prism/Domain/Market/MarketQuote.swift`
- Create: `Sources/Prism/Domain/Market/ExternalFXRate.swift`
- Test: `Tests/PrismTests/ExternalMarketDataTests.swift`

- [x] **Step 1: Write failing validation and Codable-tamper tests**

```swift
@Test func quoteRetainsMarketAndRetrievalTimes() throws {
    let quote = try MarketQuote(
        instrument: .init(venue: .nasdaq, symbol: "AAPL"),
        price: Money(210, currency: .usd),
        marketTime: marketTime,
        provenance: provenance
    )
    #expect(quote.provenance.isDelayed)
    #expect(quote.provenance.licenseID == "twelve-data-business")
}
```

- [x] **Step 2: Run the focused test and verify missing models**

- [x] **Step 3: Implement immutable envelopes**

```swift
public enum ExternalDataUse: String, Codable, Sendable {
    case developmentOnly, personalOnly, commercialInternal, commercialDisplay
}

public struct ExternalDataProvenance: Codable, Hashable, Sendable {
    public let providerID: String
    public let sourceName: String
    public let retrievedAt: Date
    public let marketTime: Date
    public let isDelayed: Bool
    public let delaySeconds: Int?
    public let licenseID: String
    public let permittedUse: ExternalDataUse
    public let termsURL: URL
}
```

Bound all strings to 256 UTF-8 bytes, require HTTPS terms/source URLs, supported UTC instants, nonnegative delay, quote price `> 0`, and FX rate `> 0`. Decode exclusively through validating initializers.

- [x] **Step 4: Run focused and full tests**

- [x] **Step 5: Commit `feat: add external market data provenance`**

### Task 3: Provider Protocols and Contract Harness

**Files:**
- Create: `Sources/Prism/Services/MarketData/MarketDataProvider.swift`
- Create: `Sources/Prism/Services/MarketData/ProviderContract.swift`
- Test: `Tests/PrismTests/MarketDataProviderContractTests.swift`

- [x] **Step 1: Write failing fake-provider contract tests for success, timeout, 429, malformed data, cancellation, and oversized batches**

```swift
public protocol QuoteProvider: Sendable {
    var descriptor: ProviderDescriptor { get }
    func quotes(for instruments: [InstrumentIdentifier]) async throws -> [MarketQuote]
}

public protocol FXRateProvider: Sendable {
    var descriptor: ProviderDescriptor { get }
    func rates(for pairs: [CurrencyPair]) async throws -> [ExternalFXRate]
}
```

Expected typed errors: `.timeout`, `.rateLimited(retryAfter:)`, `.unauthorized`, `.licenseNotPermitted`, `.malformedResponse`, `.unsupportedInstrument`, `.cancelled`, and `.batchTooLarge`.

- [x] **Step 2: Run `swift test --filter MarketDataProviderContractTests` and verify missing protocols**

- [x] **Step 3: Implement descriptors, requests capped at 100 instruments/pairs, and reusable contract assertions**

- [x] **Step 4: Run focused and full tests**

- [x] **Step 5: Commit `feat: define bounded market data provider contracts`**

### Task 4: Separate Encrypted Market Cache and Stale Policy

**Files:**
- Create: `Sources/Prism/Stores/MarketCacheRepository.swift`
- Create: `Sources/Prism/Stores/EncryptedMarketCacheRepository.swift`
- Create: `Sources/Prism/Services/Security/MarketCacheKeyProvider.swift`
- Create: `Sources/Prism/Services/MarketData/MarketCachePolicy.swift`
- Test: `Tests/PrismTests/EncryptedMarketCacheRepositoryTests.swift`
- Test: `Tests/PrismTests/MarketCachePolicyTests.swift`

- [x] **Step 1: Write failing encryption, permission, corruption, atomic-save, size-limit, and stale-fallback tests**

```swift
@Test func providerFailureReturnsExplicitStaleCache() async throws {
    let result = await policy.resolve(now: now, fetch: { throw ProviderError.timeout })
    #expect(result == .stale(cachedQuote, age: .hours(30), failure: .timeout))
}
```

- [x] **Step 2: Verify failures before repository/policy exist**

- [x] **Step 3: Implement an independent cache snapshot and repository**

```swift
public struct MarketCacheSnapshot: Codable, Equatable, Sendable {
    public static let maximumQuoteCount = 10_000
    public static let maximumRateCount = 1_000
    public let quotes: [MarketQuote]
    public let fxRates: [ExternalFXRate]
    public let revision: Int
    public let updatedAt: Date
}
```

Persist canonical JSON sealed with ChaChaPoly to `Application Support/Prism/market-cache.enc`; use a distinct 32-byte Keychain item, owner-only directory/file permissions, a 32 MiB ciphertext cap, atomic replacement, and fail-closed decode. Cache corruption must not affect the financial ledger and may be reset only after surfacing the error.

- [x] **Step 4: Implement freshness**

Quotes and FX have provider-declared TTLs capped at 36 hours. `.fresh` requires `now >= retrievedAt` and `age <= ttl`; `.stale` always includes exact age and last failure; no cached value yields `.unavailable`. Never replace a newer market timestamp with an older response.

- [x] **Step 5: Run focused/full tests and commit `feat: add encrypted market data cache`**

### Task 5: Licensed Twelve Data Quote Adapter

**Files:**
- Create: `Sources/Prism/Services/MarketData/TwelveDataQuoteProvider.swift`
- Create: `Sources/Prism/Services/Security/ProviderAPIKeyStore.swift`
- Create: `Sources/Prism/Services/MarketData/HTTPClient.swift`
- Test: `Tests/PrismTests/TwelveDataQuoteProviderTests.swift`
- Create: `docs/DATA_PROVIDER_LICENSES.md`

- [x] **Step 1: Write URLProtocol-backed RED tests**

Cover XSHG/XSHE/XHKG/XNAS/XNYS/ARCX symbol mapping, Decimal string parsing, response market time, currency, delayed flag, empty quote, HTTP 401/429/500, timeout, cancellation, response byte cap, and absence of API keys from descriptions/errors.

- [x] **Step 2: Verify the tests fail without the adapter**

- [x] **Step 3: Implement the adapter with fail-closed commercial entitlement**

```swift
public struct ProviderCommercialEntitlement: Codable, Equatable, Sendable {
    public let providerID: String
    public let licenseID: String
    public let permitsCommercialDisplay: Bool
    public let approvedVenues: Set<TradingVenue>
    public let expiresAt: Date?
}
```

Reject production requests unless `permitsCommercialDisplay == true`, every venue is approved, and `expiresAt` is absent or future. Use `/eod` or `/time_series?interval=1day&outputsize=1`, a 15-second timeout, 1 MiB response limit, `URLComponents`, and Keychain key lookup. Never log URL query items.

- [x] **Step 4: Document exact plan/license limitations**

`docs/DATA_PROVIDER_LICENSES.md` must state that personal plans are noncommercial, non-US commercial data may need approval, redistribution may need a separate agreement, and the adapter is disabled until entitlement metadata is configured.

- [x] **Step 5: Run provider contract/full tests and commit `feat: add licensed global quote adapter`**

### Task 6: ECB Reference FX Adapter

**Files:**
- Create: `Sources/Prism/Services/MarketData/ECBReferenceFXProvider.swift`
- Test: `Tests/PrismTests/ECBReferenceFXProviderTests.swift`
- Modify: `docs/DATA_PROVIDER_LICENSES.md`

- [x] **Step 1: Write fixture-based RED tests for EUR base parsing, CNY/HKD/USD cross rates, publication date, weekends, malformed XML, timeout, and response limit**

- [x] **Step 2: Implement strict XML parsing and cross-rate derivation**

ECB publishes `1 EUR = x currency`. For requested `source -> destination`, compute `destinationPerSource = destinationPerEUR / sourcePerEUR` using Decimal division, retain both source observations in provenance detail, and label results as reference/informational rather than transaction rates.

- [x] **Step 3: Run focused/full tests and commit `feat: add ECB reference FX provider`**

### Task 7: Validated Market Refresh and Atomic Ledger Application

**Files:**
- Create: `Sources/Prism/Services/MarketData/MarketRefreshService.swift`
- Modify: `Sources/Prism/Stores/AppStore.swift`
- Modify: `Sources/Prism/App/AppBootstrap.swift`
- Test: `Tests/PrismTests/MarketRefreshServiceTests.swift`
- Test: `Tests/PrismTests/AppStoreTests.swift`

- [x] **Step 1: Write RED tests proving Providers cannot access the ledger and controller application is atomic**

```swift
let proposal = try await refreshService.refresh(snapshot: ledger, now: now)
#expect(proposal.items.count == 2)
#expect(await store.applyMarketData(proposal))
#expect(store.snapshot?.revision == ledger.revision + 1)
```

Cover identity mismatch, currency mismatch, missing quantity, future/stale timestamps, unlicensed data, partial provider failure, repository rollback, and older-evidence rejection.

- [x] **Step 2: Implement read-only proposal construction**

For a mapped asset with quantity, `valuation = unitPrice × quantity`; retain provider/source and market time in `Valuation.source`. Build FX evidence separately. The service receives only a value snapshot and Provider/cache protocols.

- [x] **Step 3: Implement one AppStore mutation**

`applyMarketData(_:)` validates proposal ledger revision, revalidates every asset/currency/identifier, replaces same-timestamp valuations/rates, saves once through CAS, then publishes. No Provider type appears in AppStore.

- [x] **Step 4: Run rollback, concurrency, migration, and full tests**

- [x] **Step 5: Commit `feat: apply validated market data atomically`**

### Task 8: Market Data Status UI and Runtime Scheduling

**Files:**
- Create: `Sources/Prism/Features/Intelligence/MarketDataStatusView.swift`
- Create: `Sources/Prism/Features/Settings/DataProviderSettingsView.swift`
- Modify: `Sources/Prism/Views/ContentView.swift`
- Modify: `Sources/Prism/Views/SettingsView.swift`
- Modify: `Sources/Prism/Features/Quality/DataQualityView.swift`
- Test: `Tests/PrismTests/MarketDataPresentationTests.swift`

- [x] **Step 1: Write presenter tests for fresh, delayed, stale, unavailable, unlicensed, and partial results**

- [x] **Step 2: Implement pure presentation models with source, market time, retrieval time, delay, age, license ID, and relation to each asset**

- [x] **Step 3: Build native status/settings surfaces**

Show no generic ticker feed. Each row is tied to a mapped active asset or required currency pair. Provide manual refresh, explicit stale fallback, Keychain-backed key entry, entitlement status, source terms link, and a development-only badge when commercial display is not permitted.

- [x] **Step 4: Add runtime-only scheduling**

Refresh on launch when stale and while the app remains open at a bounded interval no shorter than provider limits. Do not promise work while the app is closed; cancel tasks on shutdown and app deactivation.

- [ ] **Step 5: Run tests, Release build, unlocked UI smoke test, provider license review, and `git diff --check`**

  测试、Release、Settings 可视验收、许可复核和 diff check 已通过；本机 Keychain locked 仍阻止持仓情报主界面的可视验收。

- [x] **Step 6: Commit `feat: add market data status workspace`**

### Task 9: Phase C Market Foundation Gate

**Files:**
- Modify: `docs/TESTING.md`
- Modify: `docs/COMMERCIAL_ROADMAP.md`
- Test: all market Provider/cache/application tests

- [x] **Step 1: Run success, timeout, 429, malformed, cancellation, stale, license-expiry, and response-size contract tests**

- [x] **Step 2: Run legacy-ledger, encrypted-cache corruption, CAS rollback, random-order, Codable-tamper, and full tests**

- [x] **Step 3: Benchmark 1,000 mapped instruments and 10,000 cached observations; record latency and memory**

- [ ] **Step 4: Run `swift build -c release`, `./script/build_and_run.sh --verify`, unlocked market status/settings smoke test, and `git diff --check`**

  Release 构建、`.app` 启动进程、Settings 可视验收和 diff check 已通过；本机 Keychain locked 使主账本停在初始化，尚不能把持仓情报页标记为已完成可视验收。

- [x] **Step 5: Independent review must report no Critical or Important findings before Phase C foundation is marked complete**

## Self-review

- Spec coverage: Tasks 1–8 cover FR-DAT-001–004 and the quote/FX portion of FR-DAT-002/003; news deduplication, holding/topic association, fact/opinion/inference separation, and the daily brief (FR-DAT-005–007) intentionally belong to a separate holdings-intelligence plan after this foundation is stable.
- Permanent exclusions: no bank/broker connection, automated trading, security-level recommendation, tax filing, or multi-member collaboration is introduced. Provider output can only create validated market evidence through an AppStore controller.
- License boundary: no free/personal API entitlement is represented as commercially shippable; adapters fail closed and surface exact terms metadata.
- Placeholder scan: every implementation behavior is specified; numerical limits, error cases, paths, commands, and acceptance gates are explicit.
