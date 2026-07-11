# Asset CSV Import Workflow Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn Prism’s existing CSV parser into a safe daily-use asset snapshot import workflow with encoding detection, explicit column mapping, persistent duplicate history, one-revision commit and dependency-safe batch undo.

**Architecture:** Add bounded `ImportHistory` to every `LedgerSnapshot`, with legacy decode defaulting to empty. A pure import service converts decoded CSV plus an explicit mapping into an `AssetImportProposal`; `AppStore` validates and applies it with the batch record in one CAS mutation. The SwiftUI workflow reads a bounded local file, maps columns, previews valid/error/possible-duplicate rows, requires currency confirmation, and exposes batch history and safe undo.

**Tech Stack:** Swift 6.2, SwiftUI file importer/exporter, Foundation Codable/CryptoKit SHA-256, existing CSV parser and encrypted SQLite ledger, Swift Testing.

---

### Task 1: Persistent bounded import batch model

**Files:**
- Create: `Sources/Prism/Domain/Import/ImportBatch.swift`
- Modify: `Sources/Prism/Stores/LedgerRepository.swift`
- Modify: `Tests/PrismTests/AnalysisInputPersistenceTests.swift`
- Create: `Tests/PrismTests/ImportBatchTests.swift`

- [x] **Step 1: Write failing validation and legacy migration tests**

Test normalized non-empty source/file metadata, SHA-256 hex file fingerprint, 1...10,000 accepted rows, unique asset/valuation/fingerprint identities, matching asset/valuation IDs, supported mapping version, valid timestamps, max 100 retained batches and max 100,000 retained accepted rows. Decode a legacy `LedgerSnapshot` without `importHistory` and require `.empty`; malformed present history must fail closed.

- [x] **Step 2: Run RED tests**

Run: `swift test --filter 'ImportBatchTests|AnalysisInputPersistenceTests'`

Expected: compilation fails because import batch/history types and snapshot property do not exist.

- [x] **Step 3: Implement immutable import records and history**

Define:

```swift
struct ImportedAssetRecord: Codable, Equatable, Hashable, Sendable {
    let sourceRow: Int
    let asset: Asset
    let valuation: Valuation
    let identityFingerprint: String?
    let candidateFingerprint: String
}

struct ImportBatch: Codable, Equatable, Hashable, Sendable {
    let id: UUID
    let sourceID: String
    let sourceDisplayName: String
    let fileName: String
    let fileFingerprint: String
    let importedAt: Date
    let mappingVersion: Int
    let acceptedRows: [ImportedAssetRecord]
    let rejectedRowCount: Int
    let warningCount: Int
    let revertedAt: Date?
}

struct ImportHistory: Codable, Equatable, Hashable, Sendable {
    static let empty: ImportHistory
    let batches: [ImportBatch]
}
```

Codable initializers must re-run every invariant. Reverted batches remain for audit but their row fingerprints do not block a later import.

- [x] **Step 4: Persist history in `LedgerSnapshot` with safe legacy default**

Add `importHistory: ImportHistory = .empty` to the initializer and coding keys. Decode absent history as `.empty`; decode present malformed history as failure. Preserve history through every existing `AppStore.replacingSnapshot` mutation and encrypted reopen.

- [x] **Step 5: Run tests and commit**

Run: `swift test --filter 'ImportBatchTests|AnalysisInputPersistenceTests|AppStoreTests'`

Expected: all focused tests pass.

Commit:

```bash
git add Sources/Prism/Domain/Import/ImportBatch.swift Sources/Prism/Stores/LedgerRepository.swift Sources/Prism/Stores/AppStore.swift Tests/PrismTests
git commit -m "feat: persist bounded asset import history"
```

### Task 2: Explicit mapping, proposal, atomic apply and safe undo

**Files:**
- Modify: `Sources/Prism/Domain/Import/ImportPreview.swift`
- Modify: `Sources/Prism/Services/Import/AssetImportService.swift`
- Modify: `Sources/Prism/Stores/AppStore.swift`
- Modify: `Sources/Prism/Support/AppStoreErrorPresentation.swift`
- Modify: `Tests/PrismTests/CSVImportTests.swift`
- Modify: `Tests/PrismTests/AppStoreTests.swift`

- [x] **Step 1: Write failing mapping/proposal tests**

Define `AssetImportColumn`, `AssetImportMapping` and `AssetImportProposal`. Test exact automatic header mapping, explicit renamed-column mapping, no source column reused twice, every required target mapped, optional columns omitted, stable mapping version, fixed source/file fingerprint metadata and selection of possible duplicates only by source row. Confirmed identity duplicates and duplicate active file fingerprints can never enter a proposal.

- [x] **Step 2: Implement mapped preview and proposal generation**

Keep the current `preview(csv:source:)` convenience API by routing it through automatic mapping. Add a header-inspection API and `preview(csv:source:mapping:existingIdentityFingerprints:existingCandidateFingerprints:)`. Add `proposal(preview:source:fileName:fileFingerprint:includedPossibleDuplicateRows:createdAt:)` that automatically includes unique rows, includes only explicitly checked possible duplicates, and stores rejected/warning counts.

- [x] **Step 3: Write failing AppStore apply/undo tests**

Apply must add every accepted asset/valuation plus one `ImportBatch` in exactly one revision and one repository save. Duplicate file, asset ID, valuation ID/date or active identity fingerprint must fail before save. Undo must remove only the exact unchanged imported assets/valuations and mark that batch reverted in one revision; it must block if an imported asset/valuation changed or acquired transactions/history coverage, and never affect later unrelated data.

- [x] **Step 4: Implement atomic apply and dependency-safe undo**

Add:

```swift
@discardableResult
func applyAssetImport(_ proposal: AssetImportProposal) async -> Bool

@discardableResult
func revertAssetImport(batchID: UUID) async -> Bool
```

Reuse `mutate`, `Portfolio` validation and `replacingSnapshot`; introduce typed errors for duplicate batch/file, missing/reverted batch and changed/dependent imported assets. Imported objects must match the recorded batch exactly before deletion.

- [x] **Step 5: Run tests and commit**

Run: `swift test --filter 'CSVImportTests|ImportBatchTests|AppStoreTests'`

Expected: all proposal, apply, rollback, concurrent and undo tests pass.

Commit:

```bash
git add Sources/Prism/Domain/Import Sources/Prism/Services/Import/AssetImportService.swift Sources/Prism/Stores/AppStore.swift Sources/Prism/Support/AppStoreErrorPresentation.swift Tests/PrismTests
git commit -m "feat: add atomic asset import proposals"
```

### Task 3: Bounded file decoding and native import workflow

**Files:**
- Create: `Sources/Prism/Features/Import/CSVImportFileReader.swift`
- Create: `Sources/Prism/Features/Import/AssetImportView.swift`
- Create: `Sources/Prism/Features/Import/ImportHistoryView.swift`
- Create: `Sources/Prism/Features/Import/ImportErrorDocument.swift`
- Modify: `Sources/Prism/Features/Assets/AssetsView.swift`
- Modify: `Sources/Prism/App/PrismCommands.swift`
- Modify: `Sources/Prism/Views/ContentView.swift`
- Create: `Tests/PrismTests/AssetImportWorkflowTests.swift`
- Modify: `Tests/PrismTests/SettingsTests.swift`

- [x] **Step 1: Write failing file and presentation tests**

Accept a regular non-symlink file up to 25 MiB. Decode UTF-8 with/without BOM and UTF-16 LE/BE only with BOM; reject invalid bytes and NUL-bearing unsupported text. Test deterministic localized copy for every global/row warning/error without displaying raw secrets or full paths. Test error-list CSV escaping.

- [x] **Step 2: Implement bounded file reader and error document**

Use `FileHandle.read(upToCount: limit + 1)` after resource metadata checks and balanced security-scoped access. Keep only decoded text, base filename and SHA-256 fingerprint; never persist or copy original bytes. Export invalid rows as a user-selected UTF-8 CSV containing source row, stable error labels and escaped raw fields.

- [x] **Step 3: Implement the staged macOS sheet**

Stages:

1. Select `.csv` and enter a stable source ID.
2. Inspect headers and map every required Prism field with Pickers; optional fields may be “未映射”.
3. Confirm currency/unit interpretation and run preview off the main actor.
4. Show summary, accepted rows, invalid rows and possible duplicates (unchecked by default); allow error CSV export.
5. Enable “导入 N 项” only when there are accepted rows and currency confirmation is checked; apply one proposal and dismiss only after store success.

Use a stable 760×620 sheet, `Table` for rows, keyboard cancel/default actions, visible progress and accessibility labels. No raw home-directory path appears.

- [x] **Step 4: Add history and safe undo UI**

In the asset workspace, expose “导入资产快照…” and “导入历史…”. History lists source, file name, import/revert time, accepted/rejected counts and status. “撤销此批次…” uses destructive confirmation and shows dependency errors without changing the ledger.

- [x] **Step 5: Restore command routing**

Re-enable `Cmd-Shift-I` only when the asset workspace can present the import sheet. Do not show a disabled placeholder elsewhere.

- [x] **Step 6: Run focused tests and commit**

Run: `swift test --filter 'AssetImportWorkflowTests|CSVImportTests|ImportBatchTests|AppStoreTests|SettingsTests'`

Expected: every import workflow and command test passes.

Commit:

```bash
git add Sources/Prism/Features/Import Sources/Prism/Features/Assets/AssetsView.swift Sources/Prism/App Sources/Prism/Views Tests/PrismTests
git commit -m "feat: add native asset CSV import workflow"
```

### Task 4: Complete Beta gate and documentation

**Files:**
- Modify: `README.md`
- Modify: `docs/TESTING.md`
- Modify: `docs/superpowers/specs/2026-07-10-prism-personal-finance-design.md`

- [ ] **Step 1: Add high-load and privacy tests**

Preview and apply 10,000 rows within the existing synchronous budget, prove one revision/save, reopen encrypted storage with batch history intact, repeat the same file after restart and confirm it is blocked, and prove original CSV bytes/text never occur in ledger ciphertext or backup output.

- [ ] **Step 2: Run complete verification**

Run:

```bash
swift test
swift test --scratch-path .build-dpk-tests -Xswiftc -DPRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN --filter 'CSVImportTests|ImportBatchTests|AssetImportWorkflowTests|AppStoreTests'
swift build -c release
./script/package_release.sh --local
./script/verify_release_bundle.sh --local dist/release/Prism.app
git diff --check
```

Expected: all tests/builds pass and the Universal 2 local package verifier succeeds.

- [ ] **Step 3: Document the exact snapshot CSV contract**

Document supported encodings, target columns/raw enum values/ISO-8601 dates, 25 MiB and row limits, duplicate defaults, one-revision semantics, error export, undo restrictions and that this workflow imports asset snapshots rather than broker transactions.

- [ ] **Step 4: Commit verified documentation**

```bash
git add README.md docs Tests
git commit -m "docs: document safe asset CSV imports"
```
