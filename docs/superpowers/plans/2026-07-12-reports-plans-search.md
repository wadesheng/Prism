# Reports and Plans Search Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Extend the existing toolbar search to reports, financial goals, and action plans while keeping hidden selections and details consistent with filtered results.

**Architecture:** Reuse the single `ContentView` query and add a small pure matcher that normalizes whitespace and performs localized case-insensitive field matching. Each workspace supplies only its visible user-facing fields, owns filtering, and repairs selection whenever the query changes.

**Tech Stack:** Swift 6.2, SwiftUI for macOS 15, Swift Testing.

---

### Task 1: Shared search contract and navigation support

**Files:**
- Create: `Sources/Prism/Support/WorkspaceSearch.swift`
- Create: `Tests/PrismTests/WorkspaceSearchTests.swift`
- Modify: `Sources/Prism/Models/AppSection.swift`
- Modify: `Tests/PrismTests/SettingsTests.swift`

- [ ] **Step 1: Write failing tests**

Test that `WorkspaceSearch.matches(query:fields:)` treats an empty/whitespace query as a match, trims the query, matches Chinese substrings, matches Latin text case-insensitively, and does not combine fragments across unrelated fields. Extend the existing search-section test to expect `.assets`, `.intelligence`, `.plans`, and `.reports` to support search.

- [ ] **Step 2: Verify RED**

Run: `swift test --filter WorkspaceSearchTests && swift test --filter SettingsTests`

Expected: compilation fails because the matcher does not exist, and the section expectation fails for plans/reports.

- [ ] **Step 3: Implement the pure matcher**

Create:

```swift
import Foundation

enum WorkspaceSearch {
    static func matches(query: String, fields: [String]) -> Bool {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return true }
        return fields.contains {
            $0.localizedCaseInsensitiveContains(normalized)
        }
    }
}
```

Change `AppSection.supportsSearch` to return true for assets, intelligence, plans, and reports. Update `ContentView`'s search prompt so reports say “搜索报告类型、期间或状态” and plans say “搜索目标、计划、状态或类别”.

- [ ] **Step 4: Verify GREEN and commit**

Run: `swift test --filter WorkspaceSearchTests && swift test --filter SettingsTests`

Expected: all selected tests pass.

Commit: `feat: enable report and plan search`

### Task 2: Report filtering with selection repair

**Files:**
- Modify: `Sources/Prism/Views/ContentView.swift`
- Modify: `Sources/Prism/Features/Reports/PeriodicReportsView.swift`
- Create: `Tests/PrismTests/PeriodicReportSearchTests.swift`

- [ ] **Step 1: Write a failing report-field test**

Extract an internal `PeriodicReportSearch.fields(for:) -> [String]` in the reports file. Test a valid fixture and assert fields include the user-facing report kind, displayed period, status title, reporting currency ISO code, and source revision text. Test `WorkspaceSearch` against “季度”, a date fragment, “部分可用”, and “USD”.

- [ ] **Step 2: Verify RED**

Run: `swift test --filter PeriodicReportSearchTests`

Expected: compilation fails because `PeriodicReportSearch` does not exist.

- [ ] **Step 3: Implement report search**

Pass `query` from `ContentView` to `PeriodicReportsView`. Keep `allReports` as reverse chronological history and define `reports` as the filtered list using the pure matcher and `PeriodicReportSearch.fields(for:)`. When the filtered result is empty but history is not, show a search-specific `ContentUnavailableView` instead of the first-report onboarding state. On query changes and report-history changes, set selection to the first visible result when the current ID is no longer visible. `selectedReport` must resolve only from filtered reports so a hidden report can never remain in the detail pane.

- [ ] **Step 4: Verify and commit**

Run: `swift test --filter PeriodicReportSearchTests && swift test`

Expected: all tests pass.

Commit: `feat: search periodic reports`

### Task 3: Goal and action-plan filtering

**Files:**
- Modify: `Sources/Prism/Views/ContentView.swift`
- Modify: `Sources/Prism/Features/Plans/PlansWorkspaceView.swift`
- Modify: `Sources/Prism/Features/Plans/GoalsView.swift`
- Modify: `Sources/Prism/Features/Plans/ActionPlansView.swift`
- Create: `Tests/PrismTests/PlanWorkspaceSearchTests.swift`

- [ ] **Step 1: Write failing field-construction tests**

Add internal pure helpers:

```swift
enum GoalWorkspaceSearch {
    static func fields(item: GoalAnalysisPresentation, source: FinancialGoal?) -> [String]
}

enum ActionPlanWorkspaceSearch {
    static func fields(row: ActionPlanListRowPresentation, plan: ActionPlan) -> [String]
}
```

Test that goal fields include name, localized goal kind, status, and explanation. Test that action-plan fields include title, localized status, progress/review labels, and localized task categories.

- [ ] **Step 2: Verify RED**

Run: `swift test --filter PlanWorkspaceSearchTests`

Expected: compilation fails because the helpers do not exist.

- [ ] **Step 3: Implement filtering and empty states**

Pass `query` through `ContentView` → `PlansWorkspaceView` → both child views. `FinancialGoalsView` keeps computed goals intact and derives `visibleGoals`; if computation succeeded and goals exist but none match, show “没有匹配的财务目标”. `ActionPlansView` keeps `allRows`, derives filtered `rows`, and shows “没有匹配的行动计划” when appropriate. Its `selectedPlan` must require that selection is in filtered rows; `repairSelection` must replace selection whenever it is not visible, and run on query changes as well as snapshot revision changes.

- [ ] **Step 4: Verify and commit**

Run: `swift test --filter PlanWorkspaceSearchTests && swift test && git diff --check`

Expected: all tests pass and whitespace check exits 0.

Commit: `feat: search goals and action plans`

### Task 4: Documentation and independent review

**Files:**
- Modify: `README.md`
- Modify: `docs/TESTING.md`

- [ ] **Step 1: Document the implemented scope**

State that toolbar search covers assets, official intelligence, periodic reports, financial goals, and action plans. Record focused and full test counts without claiming screenshot validation.

- [ ] **Step 2: Verify and commit**

Run: `swift test && git diff --check && git status --short`

Expected: all tests pass, whitespace check exits 0, and only planned documentation files are modified before commit.

Commit: `docs: document report and plan search`

- [ ] **Step 3: Two-stage and final review**

For every implementation task, require specification review before code-quality review. After all tasks, independently review the full commit range for query propagation, empty-state honesty, selection repair, no persistence changes, and no Critical or Important findings.
