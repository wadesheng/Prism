# Asset Valuation History Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a user open a selected asset's complete, read-only valuation history from the Assets workspace without changing ledger data.

**Architecture:** Add a pure presentation builder that filters one asset's valuations and orders them newest-first with a stable UUID tie-break. Present the result in a dedicated SwiftUI sheet opened from the existing asset inspector; keep editing and persistence unchanged.

**Tech Stack:** Swift 6.2, SwiftUI for macOS 15, Swift Testing, existing `LedgerSnapshot`, `Valuation`, and `MoneyFormatter` types.

---

### Task 1: Deterministic valuation-history presentation

**Files:**
- Create: `Sources/Prism/Features/Assets/AssetValuationHistoryPresentation.swift`
- Create: `Tests/PrismTests/AssetValuationHistoryPresentationTests.swift`

- [ ] **Step 1: Write the failing presentation tests**

Create tests that build two assets and four valuations, then assert that `AssetValuationHistoryPresentation.build(assetID:valuations:)`:

```swift
import Foundation
import Testing
@testable import Prism

struct AssetValuationHistoryPresentationTests {
    @Test("History includes only the selected asset and sorts newest first")
    func filtersAndSorts() throws {
        let selectedID = UUID()
        let otherID = UUID()
        let older = try valuation(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!, assetID: selectedID, amount: 100, date: Date(timeIntervalSince1970: 100))
        let newer = try valuation(id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!, assetID: selectedID, amount: 120, date: Date(timeIntervalSince1970: 200))
        let sameTimeEarlierID = try valuation(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, assetID: selectedID, amount: 110, date: Date(timeIntervalSince1970: 200))
        let unrelated = try valuation(id: UUID(), assetID: otherID, amount: 999, date: Date(timeIntervalSince1970: 300))

        let rows = AssetValuationHistoryPresentation.build(
            assetID: selectedID,
            valuations: [older, unrelated, newer, sameTimeEarlierID]
        )

        #expect(rows.map(\.id) == [sameTimeEarlierID.id, newer.id, older.id])
        #expect(rows.map(\.value) == [sameTimeEarlierID.value, newer.value, older.value])
    }

    @Test("History keeps source and method evidence")
    func keepsEvidence() throws {
        let assetID = UUID()
        let item = try Valuation(assetID: assetID, value: Money(88, currency: .cny), asOf: .distantPast, source: "Manual review", method: .appraisal)
        let row = try #require(AssetValuationHistoryPresentation.build(assetID: assetID, valuations: [item]).first)
        #expect(row.source == "Manual review")
        #expect(row.method == .appraisal)
    }

    private func valuation(id: UUID, assetID: UUID, amount: Decimal, date: Date) throws -> Valuation {
        try Valuation(id: id, assetID: assetID, value: Money(amount, currency: .cny), asOf: date, source: "Manual", method: .manual)
    }
}
```

- [ ] **Step 2: Run the tests and verify RED**

Run: `swift test --filter AssetValuationHistoryPresentationTests`

Expected: compilation fails because `AssetValuationHistoryPresentation` does not exist.

- [ ] **Step 3: Implement the minimal pure presentation builder**

Create a sendable row model and namespace:

```swift
import Foundation

struct AssetValuationHistoryRow: Identifiable, Equatable, Sendable {
    let id: UUID
    let value: Money
    let asOf: Date
    let source: String
    let method: ValuationMethod
}

enum AssetValuationHistoryPresentation {
    static func build(assetID: UUID, valuations: [Valuation]) -> [AssetValuationHistoryRow] {
        valuations
            .filter { $0.assetID == assetID }
            .sorted {
                if $0.asOf != $1.asOf { return $0.asOf > $1.asOf }
                return $0.id.uuidString < $1.id.uuidString
            }
            .map {
                AssetValuationHistoryRow(
                    id: $0.id,
                    value: $0.value,
                    asOf: $0.asOf,
                    source: $0.source,
                    method: $0.method
                )
            }
    }
}
```

- [ ] **Step 4: Run the focused tests and verify GREEN**

Run: `swift test --filter AssetValuationHistoryPresentationTests`

Expected: 2 tests pass with zero failures.

- [ ] **Step 5: Commit**

```bash
git add Sources/Prism/Features/Assets/AssetValuationHistoryPresentation.swift Tests/PrismTests/AssetValuationHistoryPresentationTests.swift
git commit -m "feat: model deterministic asset valuation history"
```

### Task 2: Read-only valuation-history sheet

**Files:**
- Create: `Sources/Prism/Features/Assets/AssetValuationHistoryView.swift`
- Modify: `Sources/Prism/Features/Assets/AssetsView.swift`
- Test: `Tests/PrismTests/AssetValuationHistoryPresentationTests.swift`

- [ ] **Step 1: Add a failing method-label contract test**

Append:

```swift
@Test("Every valuation method has a stable user-facing label")
func methodLabels() {
    #expect(ValuationMethod.marketPrice.displayName == "市场价格")
    #expect(ValuationMethod.manual.displayName == "手工录入")
    #expect(ValuationMethod.appraisal.displayName == "评估值")
}
```

- [ ] **Step 2: Run the contract test and verify RED**

Run: `swift test --filter AssetValuationHistoryPresentationTests.methodLabels`

Expected: compilation fails because `displayName` does not exist.

- [ ] **Step 3: Add the label mapping and sheet**

Add to the presentation file:

```swift
extension ValuationMethod {
    var displayName: String {
        switch self {
        case .marketPrice: "市场价格"
        case .manual: "手工录入"
        case .appraisal: "评估值"
        }
    }
}
```

Create `AssetValuationHistoryView` with `asset: Asset`, `valuations: [Valuation]`, and a dismiss environment action. Build rows using the pure builder. Use a 680×460 minimum sheet containing a title, the asset name, a close button with `.cancelAction`, and a `Table` with columns “日期”, “估值”, “方式”, and “来源”. Format the date with `.abbreviated` plus `.shortened`, format money with `MoneyFormatter`, apply `.monospacedDigit()` to values, and show a `ContentUnavailableView` if rows are empty. The view is strictly read-only.

- [ ] **Step 4: Wire the sheet from the selected asset inspector**

In `AssetsView`, add `@State private var historyAsset: Asset?`. In the inspector, after current valuation details, add:

```swift
Button {
    historyAsset = asset
} label: {
    Label("查看估值历史（\(valuationCount(for: id))）", systemImage: "clock.arrow.circlepath")
}
.disabled(valuationCount(for: id) == 0)
```

Add a `.sheet(item: $historyAsset)` that passes the current snapshot valuations, and a private `valuationCount(for:)` helper that counts matching `assetID` values. Do not mutate or archive data from the sheet.

- [ ] **Step 5: Run focused and full tests**

Run: `swift test --filter AssetValuationHistoryPresentationTests`

Expected: 3 tests pass.

Run: `swift test`

Expected: all suites pass with zero failures.

- [ ] **Step 6: Commit**

```bash
git add Sources/Prism/Features/Assets/AssetValuationHistoryPresentation.swift Sources/Prism/Features/Assets/AssetValuationHistoryView.swift Sources/Prism/Features/Assets/AssetsView.swift Tests/PrismTests/AssetValuationHistoryPresentationTests.swift
git commit -m "feat: show complete asset valuation history"
```

### Task 3: Documentation and release evidence

**Files:**
- Modify: `README.md`
- Modify: `docs/TESTING.md`

- [ ] **Step 1: Document the user-visible history workflow**

Update the implemented-capabilities list to say that selecting an asset exposes its complete read-only valuation history with date, amount, method, and source.

- [ ] **Step 2: Record verification evidence**

Add the focused test command and results to `docs/TESTING.md`; explicitly state that screenshot validation remains deferred by user choice and is not claimed.

- [ ] **Step 3: Run final checks**

Run: `swift test && git diff --check`

Expected: all tests pass; whitespace check exits 0.

- [ ] **Step 4: Commit**

```bash
git add README.md docs/TESTING.md
git commit -m "docs: document asset valuation history"
```

### Task 4: Independent review

**Files:**
- Review all commits from this plan; no planned source changes.

- [ ] **Step 1: Request a specification review**

Verify the sheet exposes every valuation for only the selected asset, is read-only, preserves source evidence, handles empty state, and does not alter persistence.

- [ ] **Step 2: Request a code-quality review**

Require zero Critical or Important findings; address any real findings with a new failing test before implementation changes.

- [ ] **Step 3: Re-run final verification**

Run: `swift test && git diff --check && git status --short`

Expected: all tests pass, whitespace check exits 0, and worktree is clean.
