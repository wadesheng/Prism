# Valuation Evidence Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Preserve and expose valuation method, source, and an optional bounded note for manually maintained assets without breaking existing encrypted ledgers.

**Architecture:** Extend `Valuation` additively with an optional note that decodes absent legacy data as `nil`. Make the asset editor the only write surface for this batch, and display the same immutable evidence in valuation history; persistence, backup, and complete JSON export inherit the validated Codable field.

**Tech Stack:** Swift 6.2, SwiftUI, Swift Testing, existing encrypted JSON-in-SQLite ledger.

---

### Task 1: Backward-compatible valuation note domain

**Files:**
- Modify: `Sources/Prism/Domain/Ledger/Valuation.swift`
- Modify: `Tests/PrismTests/PortfolioTests.swift`
- Modify: `Tests/PrismTests/EncryptedSQLiteLedgerRepositoryTests.swift`

- [ ] Add failing tests proving a trimmed optional note round-trips, blank becomes nil, notes over 4,096 UTF-8 bytes fail with `ValuationError.invalidNote`, and legacy JSON without `note` decodes to nil.
- [ ] Run focused tests and confirm RED because the initializer has no note.
- [ ] Add `public let note: String?`, initializer validation, `CodingKeys.note`, and `decodeIfPresent`; preserve every existing call via a default `nil` parameter.
- [ ] Verify focused and full tests; commit `feat: preserve valuation notes`.

### Task 2: Editable valuation evidence

**Files:**
- Modify: `Sources/Prism/Features/Assets/AssetEditor.swift`
- Modify: `Tests/PrismTests/AssetEditorDraftTests.swift`

- [ ] Add failing tests proving new drafts default to manual/“手动录入”/empty note and existing drafts preserve appraisal source and note; edits to method/source/note appear in the built valuation; blank source and oversized note produce field-specific errors.
- [ ] Add draft fields `valuationMethod`, `valuationSource`, and `valuationNote`; validate source and note before constructing `Valuation`.
- [ ] Add an “估值证据” form section with method picker, source text field, and bounded multiline note. Keep the 540-point width but allow the form to scroll; do not expose valuation IDs.
- [ ] Verify focused/full tests; commit `feat: edit valuation evidence`.

### Task 3: Read-only history evidence

**Files:**
- Modify: `Sources/Prism/Features/Assets/AssetValuationHistoryPresentation.swift`
- Modify: `Sources/Prism/Features/Assets/AssetValuationHistoryView.swift`
- Modify: `Tests/PrismTests/AssetValuationHistoryPresentationTests.swift`

- [ ] Add a failing test that the row retains the optional note.
- [ ] Add `note` to the row mapping and show it in the history table/detail without permitting edits. Preserve date-descending stable order.
- [ ] Verify focused/full tests; commit `feat: show valuation notes in history`.

### Task 4: Persistence/export evidence and review

**Files:**
- Modify: `Tests/PrismTests/PrismBackupServiceTests.swift`
- Modify: `Tests/PrismTests/ReadableLedgerExportTests.swift`
- Modify: `README.md`
- Modify: `docs/TESTING.md`

- [ ] Add round-trip fixtures proving notes survive encrypted repository reopen, `.prismbackup`, complete JSON, and the CSV `completeSnapshot` payload; no plaintext note may appear in encrypted files.
- [ ] Document the workflow and current test evidence without claiming screenshots.
- [ ] Run `swift test`, `git diff --check`, package local Release, and verify arm64/signature.
- [ ] Require per-task specification and quality review plus one full-range final review with no Critical or Important findings.
