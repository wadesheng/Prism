# Prism Local Diagnostics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an encrypted, bounded, current-Mac-only diagnostic history with a polished read-only Settings surface and privacy-safe Apple unified logging.

**Architecture:** A validated diagnostics domain model feeds an independent ChaChaPoly-encrypted repository protected by its own device-only key. A main-actor controller exposes read, record, retry, and clear states to Settings while fixed event codes cross the business boundary; diagnostics failures remain explicitly non-authoritative for financial operation outcomes.

**Tech Stack:** Swift 6.2, Swift Testing, CryptoKit ChaChaPoly, Security/Data Protection Keychain, OSLog, Observation, SwiftUI, SwiftPM on macOS 15 arm64.

---

## File map

- Create `Sources/Prism/Domain/Diagnostics/LocalDiagnosticRecord.swift`: bounded event, result, failure, record, and history models.
- Create `Sources/Prism/Stores/LocalDiagnosticsRepository.swift`: repository protocol and CAS errors.
- Create `Sources/Prism/Stores/EncryptedLocalDiagnosticsRepository.swift`: authenticated encrypted file, advisory lock, atomic writer, and bounded reads.
- Create `Sources/Prism/Services/Security/LocalDiagnosticsKeyProvider.swift`: independent fixed/development/Data Protection Keychain key provider.
- Create `Sources/Prism/Services/Diagnostics/LocalDiagnosticsRecorder.swift`: fixed-payload recorder and privacy-safe unified logger.
- Create `Sources/Prism/Features/Settings/LocalDiagnosticsController.swift`: observable settings state and non-blocking record path.
- Create `Sources/Prism/Features/Settings/LocalDiagnosticsPresentation.swift`: stable Chinese presentation mappings.
- Create `Sources/Prism/Features/Settings/LocalDiagnosticsSettingsView.swift`: read-only settings surface and destructive clear confirmation.
- Modify `Sources/Prism/App/AppBootstrap.swift`: diagnostics URL/runtime factory and context lifecycle.
- Modify `Sources/Prism/App/PrismApp.swift` and `Sources/Prism/Views/SettingsView.swift`: own/inject controller and show the Diagnostics tab.
- Modify `Sources/Prism/Features/Settings/PrivacySettingsView.swift`: truthful no-upload/local-history copy.
- Modify high-value operation call sites to emit one fixed final event.
- Modify `Sources/Prism/Services/Privacy/CompleteLocalDataDeletionService.swift`: delete the independent diagnostics key.
- Add focused test files under `Tests/PrismTests/` for each boundary.

### Task 1: Validated, bounded diagnostics domain

**Files:**
- Create: `Sources/Prism/Domain/Diagnostics/LocalDiagnosticRecord.swift`
- Test: `Tests/PrismTests/LocalDiagnosticRecordTests.swift`

- [ ] **Step 1: Write failing model tests**

Cover every fixed event code, canonical newest-first ordering, duplicate IDs, maximum 100 records, unsupported format versions, invalid revisions, result/failure consistency, invalid app-version length, and unsupported/future timestamps. Use a JSON round-trip test that mutates `eventCode`, `formatVersion`, and `occurredAt` before decoding.

```swift
@Test("History validates and canonicalizes a bounded fixed schema")
func boundedCanonicalHistory() throws {
    let older = try LocalDiagnosticRecord(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        occurredAt: Date(timeIntervalSince1970: 1_700_000_000),
        eventCode: .ledgerOpened,
        result: .succeeded,
        failure: nil,
        appVersion: "1.0.0"
    )
    let newer = try LocalDiagnosticRecord(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
        occurredAt: Date(timeIntervalSince1970: 1_700_000_100),
        eventCode: .backupCreated,
        result: .failed,
        failure: .storageUnavailable,
        appVersion: "1.0.0"
    )
    let history = try LocalDiagnosticsHistory(revision: 0, records: [older, newer])
    #expect(history.records.map(\.id) == [newer.id, older.id])
}
```

- [ ] **Step 2: Run the tests and verify RED**

Run: `swift test --filter LocalDiagnosticRecordTests`

Expected: compilation fails because the diagnostics types do not exist.

- [ ] **Step 3: Implement the minimal validated model**

Define `LocalDiagnosticEventCode` with exactly `appLaunched`, `ledgerOpened`, `backupCreated`, `backupRestored`, `assetImported`, `marketDataRefreshed`, `intelligenceRefreshed`, `dailyBriefGenerated`, `actionPlanSaved`, `periodicReportGenerated`, and `allLocalDataDeleted`. Define fixed result/failure enums and throwing initializers; custom `init(from:)` must route through validation. `LocalDiagnosticsHistory.maximumRecords` is 100 and its records are ordered by `occurredAt` descending then UUID string ascending.

- [ ] **Step 4: Run focused tests and verify GREEN**

Run: `swift test --filter LocalDiagnosticRecordTests`

Expected: all model tests pass.

- [ ] **Step 5: Commit the domain checkpoint**

```bash
git add Sources/Prism/Domain/Diagnostics/LocalDiagnosticRecord.swift Tests/PrismTests/LocalDiagnosticRecordTests.swift
git commit -m "feat: add bounded local diagnostic model"
```

### Task 2: Independent current-device key lifecycle

**Files:**
- Create: `Sources/Prism/Services/Security/LocalDiagnosticsKeyProvider.swift`
- Modify: `Sources/Prism/Services/Privacy/CompleteLocalDataDeletionService.swift`
- Test: `Tests/PrismTests/LocalDiagnosticsKeyProviderTests.swift`
- Test: `Tests/PrismTests/CompleteLocalDataDeletionTests.swift`

- [ ] **Step 1: Write failing key isolation tests**

Assert the service is `com.wadesheng.Prism.local-diagnostics-key`, distinct from every existing service, created with `.whenUnlockedThisDeviceOnly`, `kSecAttrSynchronizable == false`, and included exactly once in `PrismKeychainServices.all`. Test typed mapping for missing, malformed, locked, denied, and unexpected OSStatus errors.

- [ ] **Step 2: Run the tests and verify RED**

Run: `swift test --filter 'LocalDiagnosticsKeyProviderTests|CompleteLocalDataDeletionTests'`

Expected: compilation fails because the diagnostics key provider does not exist or the service list is incomplete.

- [ ] **Step 3: Implement the independent provider**

```swift
protocol LocalDiagnosticsKeyManaging: Sendable {
    func key() throws -> Data
    func deleteKey() throws
}

struct KeychainLocalDiagnosticsKeyManager: LocalDiagnosticsKeyManaging {
    static let defaultService = "com.wadesheng.Prism.local-diagnostics-key"
    static let defaultAccount = "primary"
    private let provider: KeychainLedgerKeyProvider
    func key() throws -> Data {
        do { return try provider.key() }
        catch let error as LedgerKeyProviderError {
            switch error {
            case .missing: throw LocalDiagnosticsKeyProviderError.missing
            case .malformed: throw LocalDiagnosticsKeyProviderError.malformed
            case .keychainLocked: throw LocalDiagnosticsKeyProviderError.keychainLocked
            case .accessDenied: throw LocalDiagnosticsKeyProviderError.accessDenied
            case .osStatus(let status):
                throw LocalDiagnosticsKeyProviderError.osStatus(status)
            case .randomGenerationFailed(let status):
                throw LocalDiagnosticsKeyProviderError.randomGenerationFailed(status)
            }
        }
    }

    func deleteKey() throws {
        let status = SecItemDelete(Self.deleteQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw LocalDiagnosticsKeyProviderError.osStatus(status)
        }
    }

    private static var deleteQuery: [CFString: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: defaultService,
            kSecAttrAccount: defaultAccount,
            kSecAttrSynchronizable: false,
            kSecUseDataProtectionKeychain: true,
            kSecUseAuthenticationContext: context
        ]
    }
}
```

Use the existing device-only `KeychainLedgerKeyProvider` primitive for reads/creation and an exact service/account, noninteractive Data Protection Keychain deletion query for rotation. The development manager wraps `DevelopmentFileKeyProvider` and deletes only its configured diagnostics key file. Add the new service to the complete deletion allow-list; never use a synchronizable key.

- [ ] **Step 4: Run focused tests and verify GREEN**

Run: `swift test --filter 'LocalDiagnosticsKeyProviderTests|CompleteLocalDataDeletionTests'`

Expected: all selected tests pass.

- [ ] **Step 5: Commit the key boundary**

```bash
git add Sources/Prism/Services/Security/LocalDiagnosticsKeyProvider.swift Sources/Prism/Services/Privacy/CompleteLocalDataDeletionService.swift Tests/PrismTests/LocalDiagnosticsKeyProviderTests.swift Tests/PrismTests/CompleteLocalDataDeletionTests.swift
git commit -m "feat: isolate local diagnostics key"
```

### Task 3: Authenticated encrypted diagnostics repository

**Files:**
- Create: `Sources/Prism/Stores/LocalDiagnosticsRepository.swift`
- Create: `Sources/Prism/Stores/EncryptedLocalDiagnosticsRepository.swift`
- Test: `Tests/PrismTests/EncryptedLocalDiagnosticsRepositoryTests.swift`

- [ ] **Step 1: Write failing repository tests**

Test missing-file empty load without creating a file, save/reopen, owner-only permissions, absence of known event labels in ciphertext, wrong-key/tamper/truncation/oversize failure, unsupported header version, stale CAS, revision overflow, atomic writer failure preserving the old bytes, cross-instance single CAS winner, 100-record retention, clear-and-reuse, and a file-present/key-missing open that never regenerates the key.

```swift
protocol LocalDiagnosticsRepository: Sendable {
    func load() async throws -> LocalDiagnosticsHistory?
    func save(_ history: LocalDiagnosticsHistory, expectedRevision: Int?) async throws
    func clear() async throws
}
```

- [ ] **Step 2: Run the tests and verify RED**

Run: `swift test --filter EncryptedLocalDiagnosticsRepositoryTests`

Expected: compilation fails because the repository types do not exist.

- [ ] **Step 3: Implement authenticated storage**

Use magic `PrismDiagnostics`, a 32-bit schema version authenticated as AAD, JSON-encoded validated plaintext, `ChaChaPoly`, SHA-256 cache invalidation, a `.lock` advisory file, and an owner-only atomic `fsync`/rename writer. Enforce a small explicit ciphertext bound suitable for 100 fixed records. Verify the persisted file still exists and matches the just-written digest before publishing the new in-memory cache.

- [ ] **Step 4: Run focused tests and verify GREEN**

Run: `swift test --filter EncryptedLocalDiagnosticsRepositoryTests`

Expected: all encrypted repository tests pass.

- [ ] **Step 5: Commit the repository checkpoint**

```bash
git add Sources/Prism/Stores/LocalDiagnosticsRepository.swift Sources/Prism/Stores/EncryptedLocalDiagnosticsRepository.swift Tests/PrismTests/EncryptedLocalDiagnosticsRepositoryTests.swift
git commit -m "feat: encrypt local diagnostic history"
```

### Task 4: Non-authoritative recorder and stable presentation

**Files:**
- Create: `Sources/Prism/Services/Diagnostics/LocalDiagnosticsRecorder.swift`
- Create: `Sources/Prism/Features/Settings/LocalDiagnosticsPresentation.swift`
- Create: `Sources/Prism/Features/Settings/LocalDiagnosticsController.swift`
- Test: `Tests/PrismTests/LocalDiagnosticsControllerTests.swift`
- Test: `Tests/PrismTests/LocalDiagnosticsPresentationTests.swift`

- [ ] **Step 1: Write failing controller and presentation tests**

Test load states (`loading`, `ready`, `empty`, `locked`, `unrecoverable`, `unavailable`), stable Chinese labels, one CAS retry on a concurrent diagnostic writer, no retry of the supplied financial operation, a surfaced `isHistoryIncomplete` flag when recording fails, and clear behavior that removes the file, deletes the diagnostics key, creates a fresh key/repository, and affects no other store.

```swift
let financialCallCount = LockedCounter()
let outcome = await controller.performAndRecord(.backupCreated) {
    financialCallCount.increment()
    return true
}
#expect(outcome)
#expect(financialCallCount.value == 1)
#expect(controller.isHistoryIncomplete)
```

- [ ] **Step 2: Run the tests and verify RED**

Run: `swift test --filter 'LocalDiagnosticsControllerTests|LocalDiagnosticsPresentationTests'`

Expected: compilation fails because the controller and presentation types do not exist.

- [ ] **Step 3: Implement fixed-payload recording and OSLog**

The public recording boundary accepts only event/result/fixed failure values. `Logger` messages interpolate only enum raw values with `.public`; they never accept an `Error`, arbitrary message, business object, file path, or metadata dictionary. The controller keeps financial outcomes independent from diagnostic failures and reloads after successful record operations. A successful clear must complete repository clear, exact key deletion, and repository recreation with a newly generated key before reporting success; partial clear reports the exact failed component and never claims rotation occurred.

- [ ] **Step 4: Run focused tests and verify GREEN**

Run: `swift test --filter 'LocalDiagnosticsControllerTests|LocalDiagnosticsPresentationTests'`

Expected: all controller and presentation tests pass.

- [ ] **Step 5: Commit the recorder checkpoint**

```bash
git add Sources/Prism/Services/Diagnostics/LocalDiagnosticsRecorder.swift Sources/Prism/Features/Settings/LocalDiagnosticsPresentation.swift Sources/Prism/Features/Settings/LocalDiagnosticsController.swift Tests/PrismTests/LocalDiagnosticsControllerTests.swift Tests/PrismTests/LocalDiagnosticsPresentationTests.swift
git commit -m "feat: add privacy safe diagnostics controller"
```

### Task 5: Polished read-only Settings experience

**Files:**
- Create: `Sources/Prism/Features/Settings/LocalDiagnosticsSettingsView.swift`
- Modify: `Sources/Prism/App/AppBootstrap.swift`
- Modify: `Sources/Prism/App/PrismApp.swift`
- Modify: `Sources/Prism/Views/SettingsView.swift`
- Modify: `Sources/Prism/Features/Settings/PrivacySettingsView.swift`
- Test: `Tests/PrismTests/AppBootstrapTests.swift`
- Test: `Tests/PrismTests/SettingsTests.swift`
- Test: `Tests/PrismTests/LocalDiagnosticsPresentationTests.swift`

- [ ] **Step 1: Write failing bootstrap and settings contract tests**

Assert `diagnostics.enc` resides under the existing Prism storage root, development and release keys stay isolated, privacy copy says no upload while acknowledging local diagnostics, the Settings view accepts the shared controller, and the presentation exposes empty/retry/clear states without copy/share/export actions.

- [ ] **Step 2: Run the tests and verify RED**

Run: `swift test --filter 'AppBootstrapTests|SettingsTests|LocalDiagnosticsPresentationTests'`

Expected: selected tests fail because the runtime and Settings tab are absent.

- [ ] **Step 3: Implement runtime ownership and the view**

Add a `LocalDiagnosticsRuntime` factory to `AppBootstrap`, owned by `SharedAppContext`, and inject the controller into `SettingsView`. Build the tab with a calm local-only summary card, compact newest-first rows, symbol + semantic color + text results, honest empty/error states, retry, and a destructive confirmation dialog. Do not add row selection, context menus, pasteboard, sharing, file import, or file export.

- [ ] **Step 4: Run focused tests and build**

Run: `swift test --filter 'AppBootstrapTests|SettingsTests|LocalDiagnosticsPresentationTests'`

Run: `swift build`

Expected: all selected tests and the Debug build pass.

- [ ] **Step 5: Commit the Settings experience**

```bash
git add Sources/Prism/App/AppBootstrap.swift Sources/Prism/App/PrismApp.swift Sources/Prism/Views/SettingsView.swift Sources/Prism/Features/Settings/PrivacySettingsView.swift Sources/Prism/Features/Settings/LocalDiagnosticsSettingsView.swift Tests/PrismTests/AppBootstrapTests.swift Tests/PrismTests/SettingsTests.swift Tests/PrismTests/LocalDiagnosticsPresentationTests.swift
git commit -m "feat: add local diagnostics settings"
```

### Task 6: High-value operation wiring and isolation contracts

**Files:**
- Modify: `Sources/Prism/App/AppBootstrap.swift`
- Modify: `Sources/Prism/Stores/AppStore.swift`
- Modify: `Sources/Prism/Features/Backup/BackupSettingsView.swift`
- Modify: `Sources/Prism/Features/Import/AssetImportView.swift`
- Modify: `Sources/Prism/Features/Intelligence/MarketDataController.swift`
- Modify: `Sources/Prism/Features/Intelligence/HoldingsIntelligenceController.swift`
- Modify: `Sources/Prism/Features/Reports/PeriodicReportsView.swift`
- Modify: `Sources/Prism/Services/Privacy/CompleteLocalDataDeletionService.swift`
- Test: `Tests/PrismTests/LocalDiagnosticsIntegrationTests.swift`
- Test: `Tests/PrismTests/DistributionArchitectureTests.swift`
- Test: `Tests/PrismTests/PrismBackupServiceTests.swift`
- Test: `Tests/PrismTests/ReadableLedgerExportTests.swift`

- [ ] **Step 1: Write failing operation-boundary tests**

Verify one final fixed event for ledger open, backup create/restore, asset import, manual market refresh, manual intelligence refresh/daily brief, action-plan save, and periodic report generation. Verify a failing recorder cannot alter the financial return value or cause a second business mutation. Add content scans proving `.prismbackup`, JSON, CSV, and Markdown do not contain `diagnostics`, event raw values, or diagnostic IDs.

- [ ] **Step 2: Run the tests and verify RED**

Run: `swift test --filter 'LocalDiagnosticsIntegrationTests|DistributionArchitectureTests|PrismBackupServiceTests|ReadableLedgerExportTests'`

Expected: integration expectations fail because operations are not yet wired.

- [ ] **Step 3: Wire exactly one final event per user operation**

Inject `any LocalDiagnosticsRecording` at controller/view-model boundaries. Record after the business result is known, map errors to fixed failure categories, and never pass raw errors. Scheduled background refreshes may record only their final result and must not flood duplicate entries; use the controller's existing operation coalescing to keep one event per actual refresh. Record complete deletion only to unified logging because the persistent store and key have just been removed.

- [ ] **Step 4: Run focused integration tests and full Debug tests**

Run: `swift test --filter 'LocalDiagnosticsIntegrationTests|DistributionArchitectureTests|PrismBackupServiceTests|ReadableLedgerExportTests'`

Run: `swift test`

Expected: focused tests and the complete Debug suite pass with zero failures.

- [ ] **Step 5: Commit operation wiring**

```bash
git add Sources/Prism Tests/PrismTests
git commit -m "feat: audit high value local operations"
```

### Task 7: Release evidence and visual/runtime verification

**Files:**
- Modify: `docs/TESTING.md`
- Modify: `docs/release/phase-d-intelligence-gate.md`

- [ ] **Step 1: Run static privacy scans**

Run: `rg -n 'LocalDiagnostic|diagnostics' Sources/Prism/Services/Backup Sources/Prism/Services/Export Sources/Prism/Domain/Ledger`

Expected: no diagnostic persistence dependency or diagnostic field in ledger/backup/export code.

Run: `rg -n 'Logger|logger\.' Sources/Prism/Services/Diagnostics Sources/Prism/Features/Settings/LocalDiagnosticsController.swift`

Expected: all messages use fixed enum raw values and contain no raw `Error` interpolation.

- [ ] **Step 2: Run complete verification**

Run: `swift test`

Run: `swift test -c release`

Run: `./script/run_performance_gates.sh`

Run the repository's Address Sanitizer and Thread Sanitizer commands recorded in `docs/TESTING.md`.

Expected: every suite passes with zero sanitizer reports.

- [ ] **Step 3: Package and launch arm64**

Run the existing arm64-only release packaging command from `docs/release/developer-id-runbook.md`, verify the bundle with `file`, `lipo -archs`, and `codesign`, then launch the packaged process and confirm it remains alive long enough to create the main window.

Expected: only `arm64` is present and the process launches without startup failure.

- [ ] **Step 4: Perform native visual QA**

Exercise the Diagnostics Settings tab in light and dark appearances, 720×600 default size and narrower/larger windows, empty state, 100-row scrolling, retry, clear cancellation, successful clear, and locked/corrupt states. Verify there is no copy/share/export route and keyboard focus remains predictable. Record any environment limitation truthfully; VoiceOver is not a gate.

- [ ] **Step 5: Record fresh evidence and commit**

Update `docs/TESTING.md` and the release gate only with observed commands/results and unresolved manual gates.

```bash
git add docs/TESTING.md docs/release/phase-d-intelligence-gate.md
git commit -m "docs: record local diagnostics release evidence"
```
