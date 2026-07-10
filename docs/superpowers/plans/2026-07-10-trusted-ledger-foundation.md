# Trusted Ledger Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a reliable local-first personal balance-sheet foundation with precise money types, editable assets and liabilities, deterministic dashboard summaries, CSV import validation, and a polished native macOS interface.

**Architecture:** Keep finance behavior in small value types and pure services under `Domain/`; expose state through an `@Observable` app store under `Stores/`; compose native SwiftUI feature views under `Features/`. Persistence and external services sit behind protocols so later encrypted SQLite and provider implementations do not leak into views.

**Tech Stack:** Swift 6.2, SwiftUI, Observation, Foundation Decimal, Swift Testing, Swift Charts, macOS 15+

---

### Task 1: Precise Money and Currency Types

**Files:**
- Create: `Sources/Prism/Domain/Money/Currency.swift`
- Create: `Sources/Prism/Domain/Money/Money.swift`
- Test: `Tests/PrismTests/MoneyTests.swift`

- [ ] **Step 1: Write failing currency and arithmetic tests**

```swift
@Test func moneyAddsOnlyMatchingCurrencies() throws {
    let result = try Money(Decimal(string: "12.35")!, currency: .cny)
        .adding(Money(Decimal(string: "0.65")!, currency: .cny))
    #expect(result.amount == Decimal(13))
    #expect(throws: MoneyError.currencyMismatch) {
        try result.adding(Money(1, currency: .usd))
    }
}
```

- [ ] **Step 2: Run `swift test --filter MoneyTests` and verify failure because `Money` is missing**
- [ ] **Step 3: Implement `Currency`, `Money`, currency mismatch errors, normalized scale, addition, subtraction and multiplication**
- [ ] **Step 4: Run `swift test --filter MoneyTests`; expect all money tests to pass**

### Task 2: Asset, Liability and Valuation Models

**Files:**
- Create: `Sources/Prism/Domain/Ledger/Asset.swift`
- Create: `Sources/Prism/Domain/Ledger/Liability.swift`
- Create: `Sources/Prism/Domain/Ledger/Valuation.swift`
- Create: `Sources/Prism/Domain/Ledger/Portfolio.swift`
- Test: `Tests/PrismTests/PortfolioTests.swift`

- [ ] **Step 1: Write failing tests for asset valuation, liability balance and archive exclusion**

```swift
@Test func portfolioNetWorthUsesActiveItems() throws {
    let portfolio = Portfolio(assets: [.fixture(value: 100_000)], liabilities: [.fixture(balance: 20_000)])
    #expect(try portfolio.netWorth(in: .cny, using: .identity) == Money(80_000, currency: .cny))
}
```

- [ ] **Step 2: Run `swift test --filter PortfolioTests`; expect missing model failures**
- [ ] **Step 3: Implement immutable models with stable UUIDs, category, market, liquidity, currency, archived state and valuation timestamps**
- [ ] **Step 4: Implement portfolio totals through an injected `ExchangeRateBook`**
- [ ] **Step 5: Run `swift test --filter PortfolioTests`; expect pass**

### Task 3: Exchange Rate Snapshots and Data Quality

**Files:**
- Create: `Sources/Prism/Domain/Market/ExchangeRate.swift`
- Create: `Sources/Prism/Domain/Market/ExchangeRateBook.swift`
- Create: `Sources/Prism/Domain/Quality/DataQualityIssue.swift`
- Create: `Sources/Prism/Domain/Quality/DataQualityEvaluator.swift`
- Test: `Tests/PrismTests/ExchangeRateTests.swift`
- Test: `Tests/PrismTests/DataQualityTests.swift`

- [ ] **Step 1: Write failing direct/inverse conversion and stale-valuation tests**
- [ ] **Step 2: Run the two filtered test files and verify expected missing-type failures**
- [ ] **Step 3: Implement timestamped direct/inverse exchange conversion without implicit fallback**
- [ ] **Step 4: Implement deterministic issues for missing cost, stale valuation, missing rate and archived records**
- [ ] **Step 5: Run filtered tests; expect pass**

### Task 4: Ledger Repository and App Store

**Files:**
- Create: `Sources/Prism/Stores/LedgerRepository.swift`
- Create: `Sources/Prism/Stores/InMemoryLedgerRepository.swift`
- Create: `Sources/Prism/Stores/AppStore.swift`
- Test: `Tests/PrismTests/AppStoreTests.swift`

- [ ] **Step 1: Write failing tests proving add/edit/archive operations update summaries and propagate repository failures**
- [ ] **Step 2: Run `swift test --filter AppStoreTests`; verify missing-type failures**
- [ ] **Step 3: Implement an async `LedgerRepository` protocol and actor-backed in-memory repository**
- [ ] **Step 4: Implement `@MainActor @Observable AppStore` with explicit loading, loaded and error states**
- [ ] **Step 5: Run filtered tests; expect pass**

### Task 5: CSV Import Preview and Duplicate Detection

**Files:**
- Create: `Sources/Prism/Services/Import/CSVParser.swift`
- Create: `Sources/Prism/Services/Import/AssetImportService.swift`
- Create: `Sources/Prism/Domain/Import/ImportPreview.swift`
- Test: `Tests/PrismTests/CSVImportTests.swift`

- [ ] **Step 1: Write failing tests for quoted fields, required headers, invalid decimals, unsupported currencies and duplicate row fingerprints**
- [ ] **Step 2: Run `swift test --filter CSVImportTests`; verify expected failures**
- [ ] **Step 3: Implement RFC 4180-compatible row parsing for commas, quotes and CRLF**
- [ ] **Step 4: Map rows into validated preview records; keep valid and invalid rows separate and generate stable SHA-256 fingerprints**
- [ ] **Step 5: Run filtered tests; expect pass**

### Task 6: Dashboard and Asset Management UI

**Files:**
- Modify: `Sources/Prism/Views/ContentView.swift`
- Modify: `Sources/Prism/Views/SidebarView.swift`
- Delete: `Sources/Prism/Views/SectionPlaceholderView.swift`
- Create: `Sources/Prism/Features/Dashboard/DashboardView.swift`
- Create: `Sources/Prism/Features/Dashboard/MetricCard.swift`
- Create: `Sources/Prism/Features/Dashboard/AllocationChart.swift`
- Create: `Sources/Prism/Features/Assets/AssetsView.swift`
- Create: `Sources/Prism/Features/Assets/AssetEditor.swift`
- Create: `Sources/Prism/Features/Quality/DataQualityView.swift`
- Create: `Sources/Prism/Support/PreviewData.swift`
- Test: `Tests/PrismTests/DashboardPresentationTests.swift`

- [ ] **Step 1: Write failing presentation tests for metric formatting, empty state copy and allocation ordering**
- [ ] **Step 2: Run `swift test --filter DashboardPresentationTests`; verify missing presenter failure**
- [ ] **Step 3: Implement pure dashboard presentation values from `Portfolio` summaries**
- [ ] **Step 4: Build native dashboard with adaptive metric grid, Charts allocation view, risk callout and recent activity; use semantic color and system materials**
- [ ] **Step 5: Build searchable asset table, inspector-style details, sheets for add/edit, destructive archive confirmation and full keyboard paths**
- [ ] **Step 6: Build actionable data-quality list grouped by severity**
- [ ] **Step 7: Run all tests; expect pass**

### Task 7: App Commands, Settings and Accessibility

**Files:**
- Modify: `Sources/Prism/App/PrismApp.swift`
- Modify: `Sources/Prism/Views/SettingsView.swift`
- Create: `Sources/Prism/App/PrismCommands.swift`
- Create: `Sources/Prism/Features/Settings/GeneralSettingsView.swift`
- Create: `Sources/Prism/Features/Settings/PrivacySettingsView.swift`
- Test: `Tests/PrismTests/SettingsTests.swift`

- [ ] **Step 1: Write failing tests for report currency defaults and cloud-analysis opt-in state**
- [ ] **Step 2: Run `swift test --filter SettingsTests`; verify missing settings model failure**
- [ ] **Step 3: Implement settings model with CNY default, explicit cloud-analysis toggle and no automatic provider fallback**
- [ ] **Step 4: Add New Asset, Import, Refresh and Search commands with discoverable shortcuts**
- [ ] **Step 5: Add accessibility labels, help text, minimum contrast-safe semantic styles and keyboard focus order**
- [ ] **Step 6: Run all tests; expect pass**

### Task 8: Phase A Verification and Documentation

**Files:**
- Modify: `README.md`
- Create: `docs/TESTING.md`
- Create: `docs/CSV_IMPORT_FORMAT.md`

- [ ] **Step 1: Run `swift test` and record the test count with zero failures**
- [ ] **Step 2: Run `swift build` and verify a clean debug build**
- [ ] **Step 3: Run `./script/build_and_run.sh --verify` and verify the foreground app process**
- [ ] **Step 4: Inspect the running UI at 1180×760 and 980×640 in light and dark appearance; record issues in `docs/TESTING.md` and fix every release-blocking issue**
- [ ] **Step 5: Run `git diff --check` and scan for unfinished markers, forced unwraps in production code, hardcoded secrets and placeholder copy**
- [ ] **Step 6: Update README with supported workflows, limitations, data location and recovery guidance**

### Task 9: Encrypted SQLite Persistence and Keychain Key

**Files:**
- Modify: `Package.swift`
- Create: `Sources/Prism/Services/Security/LedgerKeyProvider.swift`
- Create: `Sources/Prism/Services/Security/KeychainLedgerKeyProvider.swift`
- Create: `Sources/Prism/Stores/EncryptedSQLiteLedgerRepository.swift`
- Modify: `Sources/Prism/App/PrismApp.swift`
- Test: `Tests/PrismTests/EncryptedSQLiteLedgerRepositoryTests.swift`
- Test: `Tests/PrismTests/KeychainLedgerKeyProviderTests.swift`

- [x] **Step 1: Write failing tests for encrypted round trip, revision CAS, revision jumps, rollback, tampered ciphertext, wrong key, empty initialization and reopen persistence**

```swift
@Test func encryptedRepositoryPersistsWithoutPlaintext() async throws {
    let repository = try EncryptedSQLiteLedgerRepository(
        databaseURL: temporaryDatabaseURL,
        keyProvider: FixedLedgerKeyProvider.testKey,
        initialSnapshot: snapshot
    )
    try await repository.save(nextSnapshot, expectedRevision: snapshot.revision)
    let bytes = try Data(contentsOf: temporaryDatabaseURL)
    #expect(!bytes.contains(Data("Sensitive Asset Name".utf8)))
    #expect(try await repository.load() == nextSnapshot)
}
```

- [x] **Step 2: Run `swift test --filter EncryptedSQLiteLedgerRepositoryTests`; expect missing repository types**
- [x] **Step 3: Link system SQLite3 and define a `LedgerKeyProvider` protocol with a deterministic in-memory test implementation**
- [x] **Step 4: Implement Keychain create/read using a service-scoped 256-bit key; map duplicate, missing, access-denied and malformed key states to typed errors without logging key material**
- [x] **Step 5: Implement SQLite schema version 2 with one encrypted ledger state row, integer-millisecond timestamps, AES-GCM associated data, serialized first-open, `BEGIN IMMEDIATE` CAS writes, rollback recovery and typed corruption/migration errors**
- [x] **Step 6: Replace production in-memory bootstrap with the encrypted repository under Application Support; retain in-memory repositories only for previews and tests**
- [x] **Step 7: Run repository tests, the full test suite and plaintext scans against temporary database/WAL/SHM files; expect pass and no sensitive fixture bytes**
