# Encrypted Ledger Backup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add passphrase-encrypted, portable financial-ledger backup and preview-before-replace restore flows suitable for daily Beta use.

**Architecture:** Encode one versioned `PrismBackupPayload` containing the complete validated `LedgerSnapshot`, then seal it with ChaChaPoly using a 256-bit key derived by PBKDF2-HMAC-SHA256. Keep cache files, Provider credentials and preferences out of the backup; restore decodes and validates first, displays a summary, then rebases the imported data onto one new local CAS revision instead of replacing live SQLite files.

**Tech Stack:** Swift 6.2, SwiftUI `FileDocument`/`fileExporter`/`fileImporter`, Foundation Codable, CryptoKit ChaChaPoly, CommonCrypto PBKDF2, Swift Testing.

---

### Task 1: Versioned authenticated backup codec

**Files:**
- Create: `Sources/Prism/Services/Backup/PrismBackupService.swift`
- Create: `Tests/PrismTests/PrismBackupServiceTests.swift`

- [x] **Step 1: Write failing round-trip and wrong-passphrase tests**

Define fixtures that include assets, liabilities, valuations, transactions, goals, analysis inputs and exchange rates. Assert that `seal(snapshot:passphrase:exportedAt:)` followed by `open(_:passphrase:)` preserves the snapshot exactly and that a wrong password throws `.authenticationFailed` without exposing either password in `String(describing:)`.

```swift
let service = PrismBackupService(iterations: 100_000)
let data = try service.seal(
    snapshot: snapshot,
    passphrase: "correct horse battery staple",
    exportedAt: exportedAt
)
let payload = try service.open(data, passphrase: "correct horse battery staple")
#expect(payload.snapshot == snapshot)
#expect(payload.exportedAt == exportedAt)
#expect(throws: PrismBackupError.authenticationFailed) {
    try service.open(data, passphrase: "wrong password value")
}
```

- [x] **Step 2: Run the focused test and verify RED**

Run: `swift test --filter PrismBackupServiceTests`

Expected: compilation fails because `PrismBackupService` does not exist.

- [x] **Step 3: Implement the strict envelope and payload types**

Use these boundaries:

```swift
enum PrismBackupError: Error, Equatable, Sendable {
    case invalidPassphrase
    case unsupportedFormat
    case invalidEnvelope
    case payloadTooLarge
    case authenticationFailed
    case derivationFailed(Int32)
}

struct PrismBackupPayload: Codable, Equatable, Sendable {
    let version: Int
    let exportedAt: Date
    let snapshot: LedgerSnapshot
}

private struct PrismBackupEnvelope: Codable {
    let magic: String              // "PRISM-BACKUP"
    let version: Int               // 1
    let kdf: String                // "PBKDF2-HMAC-SHA256"
    let iterations: Int            // 100_000...2_000_000
    let salt: Data                 // exactly 16 bytes
    let sealedPayload: Data        // ChaChaPoly combined representation
}
```

Require a normalized passphrase of 12...1024 UTF-8 bytes, reject backup input above 64 MiB before decoding, reject unknown/malformed header fields and lengths, derive exactly 32 bytes using `CCKeyDerivationPBKDF`, and authenticate `magic|version|kdf|iterations|salt` as ChaChaPoly associated data. Use `SecRandomCopyBytes` for the salt. Encode with sorted JSON keys and milliseconds-since-1970 dates.

- [x] **Step 4: Add tamper, bounds and schema tests**

Tests must mutate every unauthenticated envelope header field, ciphertext and tag; reject weak/excessive iteration counts, short/oversized passwords, salt lengths other than 16, files over 64 MiB, unknown envelope/payload versions and a Codable payload whose `LedgerSnapshot` violates domain validation.

- [x] **Step 5: Run the focused suite and commit the codec**

Run: `swift test --filter PrismBackupServiceTests`

Expected: all backup codec tests pass.

Commit:

```bash
git add Sources/Prism/Services/Backup/PrismBackupService.swift Tests/PrismTests/PrismBackupServiceTests.swift
git commit -m "feat: add encrypted ledger backup codec"
```

### Task 2: Atomic preview-before-replace restore boundary

**Files:**
- Modify: `Sources/Prism/Stores/AppStore.swift`
- Modify: `Sources/Prism/Support/AppStoreErrorPresentation.swift`
- Modify: `Tests/PrismTests/AppStoreTests.swift`
- Create: `Sources/Prism/Features/Backup/BackupRestorePreview.swift`
- Create: `Tests/PrismTests/BackupRestorePreviewTests.swift`

- [x] **Step 1: Write failing atomic restore tests**

Test `restoreLedger(from:)` with an imported revision older, equal and newer than the current revision. It must preserve imported portfolio/rates/reporting currency/analysis inputs, use exactly `current.revision + 1`, use the monotonic local clock, save with `expectedRevision: current.revision`, and publish only after repository success. Save failure, concurrent mutation and maximum revision must leave the current snapshot unchanged.

```swift
let succeeded = await store.restoreLedger(from: imported)
#expect(succeeded)
#expect(store.snapshot?.portfolio == imported.portfolio)
#expect(store.snapshot?.analysisInputState == imported.analysisInputState)
#expect(store.snapshot?.revision == current.revision + 1)
```

- [x] **Step 2: Run the restore tests and verify RED**

Run: `swift test --filter 'AppStoreTests.restore|BackupRestorePreviewTests'`

Expected: compilation fails because the restore method and preview do not exist.

- [x] **Step 3: Implement one-CAS ledger restore**

Add:

```swift
@discardableResult
public func restoreLedger(from imported: LedgerSnapshot) async -> Bool {
    await mutate { current in
        try self.replacingSnapshot(
            in: current,
            portfolio: imported.portfolio,
            exchangeRateBook: imported.exchangeRateBook,
            reportingCurrency: imported.reportingCurrency,
            analysisInputState: imported.analysisInputState
        )
    }
}
```

Do not accept imported revision or timestamp as the local CAS identity. Reuse existing mutation error mapping and add no destructive database/file operation.

- [x] **Step 4: Implement deterministic restore preview**

`BackupRestorePreview` must expose exported date, source revision/timestamp, reporting currency, active/archived asset count, active/archived liability count, valuation count, transaction count and goal count. Build it only from a validated decrypted payload and give every count a stable localized label.

- [x] **Step 5: Run tests and commit the restore boundary**

Run: `swift test --filter 'AppStoreTests|BackupRestorePreviewTests'`

Expected: all AppStore and restore preview tests pass.

Commit:

```bash
git add Sources/Prism/Stores/AppStore.swift Sources/Prism/Support/AppStoreErrorPresentation.swift Sources/Prism/Features/Backup Tests/PrismTests/AppStoreTests.swift Tests/PrismTests/BackupRestorePreviewTests.swift
git commit -m "feat: add atomic ledger restore boundary"
```

### Task 3: Native macOS backup document and settings workflow

**Files:**
- Create: `Sources/Prism/Features/Backup/PrismBackupDocument.swift`
- Create: `Sources/Prism/Features/Backup/BackupSettingsView.swift`
- Modify: `Sources/Prism/Views/SettingsView.swift`
- Modify: `Distribution/Info.plist`
- Modify: `script/build_and_run.sh`
- Modify: `Tests/PrismTests/SettingsTests.swift`

- [x] **Step 1: Write failing presentation/state tests**

Extract pure copy/state decisions so tests prove: export requires matching valid passphrases and a loaded ledger; import accepts only the Prism backup content type; decrypted data never restores until explicit confirmation; success clears passphrase/document state; cancel and decode failure never mutate the store.

- [x] **Step 2: Run focused settings tests and verify RED**

Run: `swift test --filter 'SettingsTests|BackupWorkflowTests'`

Expected: compilation fails because backup workflow types do not exist.

- [x] **Step 3: Add the FileDocument boundary**

Define `UTType.prismBackup = UTType(exportedAs: "com.wadesheng.prism.backup")` and a read/write `PrismBackupDocument` containing only encrypted bytes. Reject non-regular input, read at most 64 MiB, and use the default filename `Prism-Ledger-YYYY-MM-DD.prismbackup`.

- [x] **Step 4: Implement export UI**

In the Data settings tab, add “创建加密备份…”. Present a sheet with two `SecureField`s, the exact scope (“账本、汇率、分析输入；不含缓存、API Key 和偏好”), password rules, inline mismatch/error state and Cancel/Create buttons. Run PBKDF2/sealing in `Task.detached`, disable dismissal while working, then invoke `fileExporter` with the encrypted document.

- [x] **Step 5: Implement import and confirmation UI**

Add “恢复加密备份…”, use `fileImporter` restricted to `.prismBackup`, balance security-scoped resource access with `defer`, cap reads before allocation, request the password in a sheet, decrypt off the main actor, and show `BackupRestorePreview`. The final “替换当前账本” button must use destructive styling and an explicit confirmation dialog stating that the operation creates one new local revision. On success call `context.marketDataController?.reloadLedgerAndRefresh()` and `context.intelligenceController?.refresh()`; on failure retain the existing ledger and show the typed message.

- [x] **Step 6: Remove the unavailable placeholder and document manual limits**

Replace “即将推出（当前不可用）” in `DataSettingsView`. State that restore replaces the ledger only, caches are rebuilt, and a lost backup passphrase cannot be recovered. Do not expose raw Application Support paths or any Keychain secret.

- [x] **Step 7: Run focused tests and commit UI**

Run: `swift test --filter 'SettingsTests|BackupWorkflowTests|PrismBackupServiceTests|BackupRestorePreviewTests'`

Expected: all focused backup/settings tests pass.

Commit:

```bash
git add Sources/Prism/Features/Backup Sources/Prism/Views/SettingsView.swift Tests/PrismTests
git commit -m "feat: add encrypted backup settings workflow"
```

### Task 4: Security, performance and Beta gate

**Files:**
- Modify: `README.md`
- Modify: `docs/TESTING.md`
- Modify: `docs/superpowers/specs/2026-07-10-prism-personal-finance-design.md`

- [ ] **Step 1: Add security and performance coverage**

Assert backup bytes contain none of a fixture’s asset names, liability names, amounts, transaction notes or password. Benchmark production 600,000-iteration seal/open on the M4 reference Mac, record median and maximum, and require each operation under 2 seconds. Verify ten concurrent exports have unique salts/ciphertexts and all reopen correctly.

- [ ] **Step 2: Run complete automated verification**

Run:

```bash
swift test
swift test --scratch-path .build-dpk-tests -Xswiftc -DPRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN --filter 'PrismBackupServiceTests|BackupRestorePreviewTests|SettingsTests'
swift build -c release
./script/package_release.sh --local
./script/verify_release_bundle.sh --local dist/release/Prism.app
git diff --check
```

Expected: every test and build passes, the local Universal 2 package verifier passes and diff check is silent.

- [ ] **Step 3: Update user and test documentation**

Document the `.prismbackup` scope, 12-byte minimum passphrase, unrecoverable-password warning, preview/confirmation restore semantics, cache exclusions and the fact that no plaintext financial data or Provider secret is exported.

- [ ] **Step 4: Commit the verified Beta backup capability**

```bash
git add README.md docs Sources Tests
git commit -m "docs: document encrypted ledger backup"
```
