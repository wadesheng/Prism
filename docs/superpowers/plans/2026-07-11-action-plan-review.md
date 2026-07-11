# Action Plan and Review Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add auditable category-level action plans, manual task tracking, deterministic review records, review reminders, and a polished native macOS plan workspace.

**Architecture:** Persist one bounded, versioned `ActionPlanHistory` inside `LedgerSnapshot`. Deterministic builders derive proposals and reviews from the existing analysis pipeline; `AppStore` revalidates every proposal against the live ledger before one CAS save. SwiftUI presents creation confirmation, plan history, manual task state, and evidence gaps without inferring execution or recommending securities.

**Tech Stack:** Swift 6, SwiftUI for macOS, Swift Testing, existing `AnalysisPipeline`, `RebalancingResult`, CAS `LedgerRepository`, encrypted ledger/backup/export pipeline.

---

## File map

- Create `Sources/Prism/Domain/Planning/ActionPlan.swift`: plan, task, category snapshot, review, history, errors and validation.
- Create `Sources/Prism/Services/Planning/ActionPlanProposalBuilder.swift`: deterministic proposal generation, priority rules and fingerprint.
- Create `Sources/Prism/Services/Planning/ActionPlanReviewBuilder.swift`: compatibility evaluation and review comparison.
- Create `Sources/Prism/Features/Plans/ActionPlanPresentation.swift`: display-only plan status, labels and formatting inputs.
- Create `Sources/Prism/Features/Plans/ActionPlanConfirmationView.swift`: confirmation and date/title editing.
- Create `Sources/Prism/Features/Plans/ActionPlansView.swift`: history list, task status and review UI.
- Create `Sources/Prism/Features/Plans/PlansWorkspaceView.swift`: segmented Goals/Action Plans container.
- Modify `Sources/Prism/Stores/LedgerRepository.swift`: persist `actionPlanHistory` with empty legacy fallback.
- Modify `Sources/Prism/Stores/AppStore.swift`: atomic confirm, status, review and archive operations; preserve history on every mutation/restore.
- Modify `Sources/Prism/Domain/Planning/FinancialReminderEngine.swift`: plan review and reconfirmation reminders.
- Modify `Sources/Prism/Features/Analysis/AnalysisView.swift`: proposal action and confirmation sheet.
- Modify `Sources/Prism/Features/Plans/GoalsView.swift`: expose existing goal content as `FinancialGoalsView`.
- Modify `Sources/Prism/Views/ContentView.swift`: use `PlansWorkspaceView`.
- Modify backup/privacy/testing/product documents to state plan-history scope and gates.
- Create `Tests/PrismTests/ActionPlanDomainTests.swift`, `ActionPlanProposalTests.swift`, `ActionPlanStoreTests.swift`, `ActionPlanPresentationTests.swift`.
- Modify `Tests/PrismTests/FinancialReminderEngineTests.swift`: add plan review/reconfirmation reminder boundaries.
- Modify `Tests/PrismTests/PrismBackupServiceTests.swift`: include plan history in encrypted round trips.
- Modify `Tests/PrismTests/ReadableLedgerExportTests.swift`: include plan history in JSON/CSV round trips.
- Modify `Tests/PrismTests/AppSectionTests.swift`: preserve implemented plan navigation and toolbar scope.

### Task 1: Validated category snapshots and manual tasks

**Files:**
- Create: `Sources/Prism/Domain/Planning/ActionPlan.swift`
- Create: `Tests/PrismTests/ActionPlanDomainTests.swift`

- [ ] **Step 1: Write failing category-snapshot and task tests**

Cover a valid round trip, tampered status, tampered boundary/target adjustments, currency mismatch, invalid weight order, invalid dates, empty title, task-count limit, duplicate IDs and non-canonical task order. Use this desired API:

```swift
let snapshot = try ActionPlanCategorySnapshot(metric: metric)
let task = try ActionPlanTask(
    id: fixedTaskID,
    categorySnapshot: snapshot,
    priority: .high,
    status: .pending,
    statusUpdatedAt: createdAt,
    targetDate: targetDate,
    reviewDate: reviewDate
)
#expect(try JSONDecoder().decode(
    ActionPlanTask.self,
    from: JSONEncoder().encode(task)
) == task)
```

- [ ] **Step 2: Run the tests and verify RED**

Run: `swift test --filter ActionPlanDomainTests`

Expected: compilation fails because the action-plan domain does not exist.

- [ ] **Step 3: Implement the category snapshot and task domain**

Define these exact public boundaries:

```swift
public enum ActionPlanTaskStatus: String, CaseIterable, Codable, Hashable, Sendable {
    case pending, inProgress, completed, skipped
}

public enum ActionPlanPriority: String, CaseIterable, Codable, Hashable, Sendable {
    case low, medium, high, critical
}

public struct ActionPlanCategorySnapshot: Codable, Equatable, Sendable {
    public let category: AssetCategory
    public let currentValue: Money
    public let currentWeight: Decimal
    public let minimumWeight: Decimal
    public let targetWeight: Decimal
    public let maximumWeight: Decimal
    public let minimumValue: Money
    public let targetValue: Money
    public let maximumValue: Money
    public let status: AllocationRangeStatus
    public let adjustmentToNearestBoundary: Money
    public let adjustmentToTarget: Money

    public init(metric: CategoryRebalancingMetric) throws
}

public struct ActionPlanTask: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let categorySnapshot: ActionPlanCategorySnapshot
    public let priority: ActionPlanPriority
    public let status: ActionPlanTaskStatus
    public let statusUpdatedAt: Date
    public let targetDate: FinancialDate
    public let reviewDate: FinancialDate
}
```

The decoding initializers must call validated initializers. Recompute allocation status and both adjustment amounts from the archived weights/values. Require one reporting currency, `reviewDate <= targetDate`, supported dates, and canonical Decimal values. Add `updatingStatus(_:at:)` that changes only status/time and rejects timestamps before the plan creation time supplied by the caller.

- [ ] **Step 4: Run domain tests and verify GREEN**

Run: `swift test --filter ActionPlanDomainTests`

Expected: all new category/task validation tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/Prism/Domain/Planning/ActionPlan.swift Tests/PrismTests/ActionPlanDomainTests.swift
git commit -m "feat: add validated action plan tasks"
```

### Task 2: Plans, reviews, bounded history and eviction

**Files:**
- Modify: `Sources/Prism/Domain/Planning/ActionPlan.swift`
- Modify: `Tests/PrismTests/ActionPlanDomainTests.swift`

- [ ] **Step 1: Write failing plan/history tests**

Test 1–10 tasks, maximum 24 reviews, maximum 100 plans, stable ordering, duplicate proposal fingerprint, legacy empty history, archived state, derived completion, review comparison tampering and deterministic eviction. Exercise this API:

```swift
let plan = try ActionPlan(
    id: planID,
    title: "复核资产配置",
    createdAt: createdAt,
    targetDate: targetDate,
    reviewDate: reviewDate,
    sourceLedgerRevision: 12,
    reportingCurrency: .cny,
    formulaVersion: DeterministicAnalysisReport.formulaVersion,
    allocationPolicyID: policy.id,
    proposalFingerprint: fingerprint,
    dataQuality: quality,
    dataGaps: gaps,
    tasks: tasks,
    reviews: [],
    archivedAt: nil
)
let history = try ActionPlanHistory.empty.appending(plan)
```

- [ ] **Step 2: Run tests and verify RED**

Run: `swift test --filter ActionPlanDomainTests`

Expected: plan/review/history types are missing.

- [ ] **Step 3: Implement plan, review and history**

Add the review gaps and bounded facts:

```swift
public enum ActionPlanReviewGap: String, CaseIterable, Codable, Hashable, Sendable {
    case attributionUnavailable
    case reportingCurrencyChanged
    case allocationPolicyChanged
    case categoryUnavailable
    case criticalDataQuality
}

public struct ActionPlanTaskStatusFact: Codable, Equatable, Hashable, Sendable {
    public let taskID: UUID
    public let status: ActionPlanTaskStatus
}

public struct ActionPlanDataQualitySummary: Codable, Equatable, Sendable {
    public let criticalCount: Int
    public let warningCount: Int
    public let infoCount: Int
}

public enum ActionPlanDataGap: String, CaseIterable, Codable, Hashable, Sendable {
    case staleData
    case criticalDataQuality
    case executionEvidenceMissing
}

public struct ActionPlanCategoryChange: Codable, Equatable, Sendable {
    public let category: AssetCategory
    public let valueChange: Money
    public let weightChange: Decimal
    public let returnedToRange: Bool
}

public struct ActionPlanReview: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let reviewedAt: Date
    public let sourceLedgerRevision: Int
    public let taskStatuses: [ActionPlanTaskStatusFact]
    public let currentCategories: [ActionPlanCategorySnapshot]
    public let changes: [ActionPlanCategoryChange]
    public let gaps: [ActionPlanReviewGap]
}

public struct ActionPlan: Identifiable, Codable, Equatable, Sendable {
    public static let formatVersion = 1
    public static let maximumTaskCount = AssetCategory.allCases.count
    public static let maximumReviewCount = 24
    public let id: UUID
    public let title: String
    public let createdAt: Date
    public let targetDate: FinancialDate
    public let reviewDate: FinancialDate
    public let sourceLedgerRevision: Int
    public let reportingCurrency: Currency
    public let formulaVersion: String
    public let allocationPolicyID: UUID
    public let proposalFingerprint: String
    public let dataQuality: ActionPlanDataQualitySummary
    public let dataGaps: [ActionPlanDataGap]
    public let tasks: [ActionPlanTask]
    public let reviews: [ActionPlanReview]
    public let archivedAt: Date?
}

public struct ActionPlanHistory: Codable, Equatable, Sendable {
    public static let maximumPlanCount = 100
    public static let empty: Self
    public let plans: [ActionPlan]
    public func appending(_ plan: ActionPlan) throws -> Self
    public func replacing(_ plan: ActionPlan) throws -> Self
}
```

Validate every derived change against a referenced current category snapshot and the immutable creation snapshot. Require canonical arrays, bounded strings (512 UTF-8 bytes), unique IDs/fingerprints, source revision ≥ 0 and supported instants. Evict the oldest archived plan first; if all plans are active, reject with `historyFull` instead of silently deleting an active plan.

- [ ] **Step 4: Run tests and verify GREEN**

Run: `swift test --filter ActionPlanDomainTests`

Expected: all domain/history/tamper tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/Prism/Domain/Planning/ActionPlan.swift Tests/PrismTests/ActionPlanDomainTests.swift
git commit -m "feat: persist bounded action plan history"
```

### Task 3: Deterministic proposal and review builders

**Files:**
- Create: `Sources/Prism/Services/Planning/ActionPlanProposalBuilder.swift`
- Create: `Sources/Prism/Services/Planning/ActionPlanReviewBuilder.swift`
- Create: `Tests/PrismTests/ActionPlanProposalTests.swift`

- [ ] **Step 1: Write failing builder tests**

Use ledgers with below-minimum, within-range and above-maximum categories. Assert only out-of-range categories enter proposals, order is priority then category, thresholds are 15/10/5 percentage points, same facts give the same fingerprint, changed revision/policy/currency/category facts change it, and unavailable analysis returns a typed error. Test review compatibility and explicit attribution gaps.

```swift
let proposal = try ActionPlanProposalBuilder(timeZone: utc).build(
    ledger: ledger,
    referenceDate: referenceDate
)
#expect(proposal.tasks.map(\.categorySnapshot.category) == [.cash, .stock])
#expect(proposal.tasks.map(\.priority) == [.critical, .high])
```

- [ ] **Step 2: Run builders and verify RED**

Run: `swift test --filter ActionPlanProposalTests`

Expected: builders do not exist.

- [ ] **Step 3: Implement proposal generation**

`ActionPlanProposalBuilder.build` must run `AnalysisPipeline` with empty external evidence, require an available `RebalancingResult`, require the live `AllocationPolicy`, filter `status != .withinRange`, convert metrics to validated snapshots, compute priority from absolute `weightDeviationFromTarget`, and produce a SHA-256 fingerprint over sorted canonical JSON containing source revision, currency, policy ID, formula version and category facts. The proposal is a value type and grants no write access.

Define the proposal boundary explicitly:

```swift
public enum ActionPlanProposalError: Error, Equatable, Sendable {
    case invalidReferenceDate
    case allocationPolicyMissing
    case rebalancingUnavailable
    case noOutOfRangeCategories
    case fingerprintFailed
}

public struct ActionPlanProposalTask: Identifiable, Equatable, Sendable {
    public var id: AssetCategory { categorySnapshot.category }
    public let categorySnapshot: ActionPlanCategorySnapshot
    public let priority: ActionPlanPriority
}

public struct ActionPlanProposal: Equatable, Sendable {
    public let fingerprint: String
    public let sourceLedgerRevision: Int
    public let reportingCurrency: Currency
    public let formulaVersion: String
    public let allocationPolicyID: UUID
    public let generatedAt: Date
    public let dataQuality: ActionPlanDataQualitySummary
    public let dataGaps: [ActionPlanDataGap]
    public let tasks: [ActionPlanProposalTask]
}
```

- [ ] **Step 4: Implement deterministic review generation**

`ActionPlanReviewBuilder.build(plan:ledger:reviewedAt:)` must:

```swift
if ledger.reportingCurrency != plan.reportingCurrency {
    return incompatibleReview(gap: .reportingCurrencyChanged)
}
if ledger.analysisInputState.allocationPolicy?.id != plan.allocationPolicyID {
    return incompatibleReview(gap: .allocationPolicyChanged)
}
```

For compatible plans, rerun analysis, match categories, calculate current-minus-created value/weight, copy current manual task states, add `.attributionUnavailable`, and never infer execution. Sort all facts and gaps canonically.

- [ ] **Step 5: Run focused tests and verify GREEN**

Run: `swift test --filter 'ActionPlanProposalTests|ActionPlanDomainTests'`

Expected: all builder and domain tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/Prism/Services/Planning Tests/PrismTests/ActionPlanProposalTests.swift
git commit -m "feat: derive action plans and honest reviews"
```

### Task 4: Ledger migration and atomic AppStore operations

**Files:**
- Modify: `Sources/Prism/Stores/LedgerRepository.swift`
- Modify: `Sources/Prism/Stores/AppStore.swift`
- Modify: `Sources/Prism/Support/AppStoreErrorPresentation.swift`
- Create: `Tests/PrismTests/ActionPlanStoreTests.swift`
- Modify: `Tests/PrismTests/AppStoreTests.swift`

- [ ] **Step 1: Write failing persistence/atomicity tests**

Test missing legacy field → `.empty`, ordinary mutations preserve history, restore carries history, confirm uses one revision/save, stale proposal fails without save, duplicate fingerprint is a no-op, task status uses one save, failed save rolls back, review uses one save, archive uses one save, busy/concurrent and max revision remain unchanged.

- [ ] **Step 2: Run store tests and verify RED**

Run: `swift test --filter 'ActionPlanStoreTests|AppStoreTests'`

Expected: missing ledger field and store methods.

- [ ] **Step 3: Extend `LedgerSnapshot`**

Add:

```swift
public let actionPlanHistory: ActionPlanHistory
```

Default it to `.empty` in the initializer and only when the whole coding key is absent during decoding. Add it to `CodingKeys`; preserve it in every `replacingSnapshot` path and import it during restore.

- [ ] **Step 4: Add typed AppStore operations**

Implement these exact methods on `@MainActor AppStore`:

```swift
public func confirmActionPlan(
    proposalFingerprint: String,
    title: String,
    targetDate: FinancialDate,
    reviewDate: FinancialDate,
    at confirmedAt: Date,
    timeZone: TimeZone
) async -> Bool

public func updateActionPlanTaskStatus(
    planID: UUID,
    taskID: UUID,
    status: ActionPlanTaskStatus,
    at changedAt: Date
) async -> Bool

public func recordActionPlanReview(
    planID: UUID,
    at reviewedAt: Date,
    timeZone: TimeZone
) async -> Bool

public func archiveActionPlan(id: UUID, at archivedAt: Date) async -> Bool
```

`confirmActionPlan` must rebuild from the live current snapshot and compare fingerprints inside `mutate`. All methods construct a replacement history and call `replacingSnapshot` once. Map domain/builder errors to stable `AppStoreError` cases with honest Chinese copy.

- [ ] **Step 5: Run focused and compatibility tests**

Run: `swift test --filter 'ActionPlanStoreTests|AppStoreTests|PrismBackupServiceTests|ReadableLedgerExportTests'`

Expected: new tests pass and existing complete snapshot round trips remain equal.

- [ ] **Step 6: Commit**

```bash
git add Sources/Prism/Stores Sources/Prism/Support Tests/PrismTests/ActionPlanStoreTests.swift Tests/PrismTests/AppStoreTests.swift
git commit -m "feat: add atomic action plan persistence"
```

### Task 5: Review reminders and notification privacy

**Files:**
- Modify: `Sources/Prism/Domain/Planning/FinancialReminderEngine.swift`
- Modify: `Sources/Prism/Features/Reminders/FinancialReminderCenterView.swift`
- Modify: `Tests/PrismTests/FinancialReminderEngineTests.swift`
- Modify: `Tests/PrismTests/ReminderNotificationTests.swift`

- [ ] **Step 1: Write failing reminder tests**

Add `.actionPlanReview` and `.actionPlanReconfirmation`. Test exact attention-window and overdue boundaries, no reminder for archived/ended plans, reconfirmation for currency/policy mismatch, deterministic order/count, and generic system notification text containing no plan title/category/amount.

- [ ] **Step 2: Run reminder tests and verify RED**

Run: `swift test --filter 'FinancialReminderEngineTests|ReminderNotificationTests'`

Expected: reminder kinds/logic are missing.

- [ ] **Step 3: Implement reminder evaluation**

Evaluate plans before the global 500-item sort/limit. For unfinished compatible plans, use `reviewDate`; overdue is critical, inside the existing attention window is warning. For unfinished incompatible plans, emit one `.actionPlanReconfirmation` warning. Reuse the plan UUID as `entityID`; never use market price movement as a trigger.

- [ ] **Step 4: Update reminder presentation and verify GREEN**

Add user-facing labels and symbols to the reminder center while leaving `ReminderNotificationService` count-only payload unchanged.

Run: `swift test --filter 'FinancialReminderEngineTests|ReminderNotificationTests'`

Expected: all reminder/privacy tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/Prism/Domain/Planning/FinancialReminderEngine.swift Sources/Prism/Features/Reminders Tests/PrismTests/FinancialReminderEngineTests.swift Tests/PrismTests/ReminderNotificationTests.swift
git commit -m "feat: remind users to review action plans"
```

### Task 6: Presentation model and native macOS plan workspace

**Files:**
- Create: `Sources/Prism/Features/Plans/ActionPlanPresentation.swift`
- Create: `Sources/Prism/Features/Plans/ActionPlanConfirmationView.swift`
- Create: `Sources/Prism/Features/Plans/ActionPlansView.swift`
- Create: `Sources/Prism/Features/Plans/PlansWorkspaceView.swift`
- Modify: `Sources/Prism/Features/Plans/GoalsView.swift`
- Modify: `Sources/Prism/Features/Analysis/AnalysisView.swift`
- Modify: `Sources/Prism/Views/ContentView.swift`
- Create: `Tests/PrismTests/ActionPlanPresentationTests.swift`
- Modify: `Tests/PrismTests/AppSectionTests.swift`

- [ ] **Step 1: Write failing presentation tests**

Test active/ended/reconfirmation status, progress, sorted list rows, overdue/review labels, confirmation defaults (14/30 days), validation copy, unavailable proposal reasons and “no attribution” review copy. Presentation types must contain plain values only.

- [ ] **Step 2: Run presentation tests and verify RED**

Run: `swift test --filter 'ActionPlanPresentationTests|AppSectionTests'`

Expected: presentation types/workspace do not exist.

- [ ] **Step 3: Implement `ActionPlanPresenter`**

Expose `ActionPlanListRowPresentation`, `ActionPlanDetailPresentation`, `ActionPlanTaskPresentation`, `ActionPlanReviewPresentation`, and `ActionPlanConfirmationDraft`. Derive status using current currency/policy and manual task states. Use `MoneyFormatter`, localized dates, semantic severity plus text, and exact unavailable reasons.

- [ ] **Step 4: Refactor the plans root without changing goal behavior**

Rename existing `GoalsView` to `FinancialGoalsView` in place. Add `PlansWorkspaceView` with:

```swift
enum PlansWorkspaceMode: String, CaseIterable {
    case goals = "财务目标"
    case actions = "行动计划"
}

@State private var mode: PlansWorkspaceMode = .goals
```

Use a segmented picker at the top and keep stable selection. `ContentView` routes `.plans` to this wrapper.

- [ ] **Step 5: Build the history/detail experience**

`ActionPlansView` uses `HSplitView`: a 240–330 point native sidebar list and a scrollable detail pane. Include honest empty state, progress, task status `Picker`, source metadata, category evidence, latest review, gaps, archive confirmation and loading/error state. Do not use custom opaque sidebar cards. VoiceOver is not a product requirement.

- [ ] **Step 6: Add analysis confirmation flow**

In `AnalysisView.allocationSection`, show “创建行动计划” only when a proposal can be built and contains tasks. Open `ActionPlanConfirmationView`; disable confirmation for invalid title/dates, show all category facts and disclaimer, then call `store.confirmActionPlan`. Keep the sheet open on failure and show whether the ledger changed.

- [ ] **Step 7: Run focused build/tests**

Run: `swift test --filter 'ActionPlanPresentationTests|ActionPlanStoreTests|AppSectionTests'`

Expected: all tests pass and SwiftUI compiles for macOS.

- [ ] **Step 8: Commit**

```bash
git add Sources/Prism/Features/Plans Sources/Prism/Features/Analysis/AnalysisView.swift Sources/Prism/Views/ContentView.swift Tests/PrismTests/ActionPlanPresentationTests.swift Tests/PrismTests/AppSectionTests.swift
git commit -m "feat: add native action plan workspace"
```

### Task 7: Backup scope, documentation and Beta release gate

**Files:**
- Modify: `Sources/Prism/Features/Backup/BackupWorkflowModel.swift`
- Modify: `Tests/PrismTests/BackupWorkflowTests.swift`
- Modify: `README.md`
- Modify: `docs/legal/PRIVACY.md`
- Modify: `docs/TESTING.md`
- Modify: `docs/COMMERCIAL_ROADMAP.md`
- Modify: `docs/superpowers/specs/2026-07-10-prism-personal-finance-design.md`

- [ ] **Step 1: Add failing scope/round-trip assertions**

Require backup copy to mention action-plan history. Create one plan/review fixture and assert encrypted backup, readable JSON, CSV `completeSnapshot`, restore and ordinary mutations retain it.

- [ ] **Step 2: Run data ownership tests and verify RED**

Run: `swift test --filter 'BackupWorkflowTests|PrismBackupServiceTests|ReadableLedgerExportTests|ActionPlanStoreTests'`

Expected: scope-copy assertion fails before copy/docs update; round trips pass only after ledger integration is complete.

- [ ] **Step 3: Update product/privacy/testing documentation**

Document local encrypted plan history, manual status, no execution inference, review reminders, backup/export inclusion, deletion, limits and Beta background boundary. Mark only automated evidence actually run; preserve visual and credentialed notarization as open gates. VoiceOver is out of scope.

- [ ] **Step 4: Run full verification**

Run, in order:

```bash
swift test
swift test --scratch-path .build-dpk-tests \
  -Xswiftc -DPRISM_DISTRIBUTION_DATA_PROTECTION_KEYCHAIN \
  --filter 'ActionPlanDomainTests|ActionPlanProposalTests|ActionPlanStoreTests|ActionPlanPresentationTests|FinancialReminderEngineTests|PrismBackupServiceTests|ReadableLedgerExportTests|CompleteLocalDataDeletionTests'
swift build -c release
./script/package_release.sh --local
./script/verify_release_bundle.sh --local dist/release/Prism.app
file dist/release/Prism.app/Contents/MacOS/Prism
git diff --check
```

Expected: zero test failures; Release build succeeds; verifier passes; `file` reports one arm64 Mach-O architecture; diff check is silent.

- [ ] **Step 5: Process smoke test**

Open `dist/release/Prism.app`, verify `pgrep -x Prism` returns a PID, then close the test process. Do not claim visual state from a process-only check.

- [ ] **Step 6: Request independent review and commit**

Request review of correctness, financial truthfulness, bounds, CAS behavior, privacy, UI semantics and arm64 packaging. Fix every Critical/Important finding and rerun affected gates.

```bash
git add README.md Sources Tests docs script
git commit -m "feat: add auditable action plan reviews"
```
