# Workspace Keyboard Navigation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make every implemented Prism workspace directly reachable with a discoverable, stable macOS keyboard shortcut.

**Architecture:** Keep navigation selection owned by `ContentView` and expose one typed focused-scene navigation closure alongside the existing refresh/add/import actions. Derive eight `Command`-number menu presentations from the canonical sidebar order so the menu, keyboard mapping, and visible workspaces cannot drift independently.

**Tech Stack:** Swift 6.2, SwiftUI `Commands`, focused scene values, Swift Testing, SwiftPM on arm64 macOS.

---

### Task 1: Specify stable workspace shortcuts

**Files:**
- Modify: `Tests/PrismTests/SettingsTests.swift`
- Modify: `Sources/Prism/App/PrismCommands.swift`

- [x] **Step 1: Write the failing presentation test**

Assert that the command navigation list matches `AppSection.sidebarSections`, has titles `前往总览` through `前往数据质量`, maps to keys `1` through `8`, uses only the Command modifier, and contains no duplicate key.

- [x] **Step 2: Run the focused test and verify RED**

Run: `swift test --filter SettingsTests.commandNavigationIsStable`

Expected: compilation fails because workspace navigation presentations do not exist.

- [x] **Step 3: Add the minimal typed presentation**

Add a dedicated workspace command value containing an `AppSection`, title, key, and modifiers. Build the values by zipping the canonical sidebar order with keys `1` through `8`; fail closed in tests if the counts diverge.

- [x] **Step 4: Run the focused test and verify GREEN**

Run: `swift test --filter SettingsTests.commandNavigationIsStable`

Expected: PASS.

### Task 2: Route menu and keyboard actions to selection

**Files:**
- Modify: `Tests/PrismTests/SettingsTests.swift`
- Modify: `Sources/Prism/App/PrismCommands.swift`
- Modify: `Sources/Prism/Views/ContentView.swift`

- [x] **Step 1: Write the failing focused-action test**

Extend the focused actions test to select `.reports` and assert the typed section reaches its closure exactly once.

- [x] **Step 2: Run the test and verify RED**

Run: `swift test --filter SettingsTests.focusedActions`

Expected: compilation fails because focused actions do not expose workspace navigation.

- [x] **Step 3: Implement the minimal selection route**

Add `selectSection: (AppSection) -> Void` to focused actions, supply it from `ContentView`, and render a divider plus all workspace commands in the existing `财务` menu. Each command must call the typed closure and expose its Command-number shortcut.

- [x] **Step 4: Run focused tests and verify GREEN**

Run: `swift test --filter 'SettingsTests|AppSectionTests'`

Expected: all focused tests pass.

### Task 3: Beta verification and evidence

**Files:**
- Modify: `docs/TESTING.md`
- Modify: `docs/release/phase-d-intelligence-gate.md`

- [x] **Step 1: Build and run complete automated verification**

Run: `swift test`

Expected: zero failures.

- [x] **Step 2: Rebuild the local distribution artifact**

Run: `./script/package_release.sh --local`

Expected: release bundle verification passes.

- [x] **Step 3: Verify the architecture and launch process**

Run: `lipo -archs dist/release/Prism.app/Contents/MacOS/Prism`

Expected: exactly `arm64`. Launch the bundle and confirm a `Prism` process exists.

- [x] **Step 4: Record only proven QA evidence**

Document only the Command-number automation, arm64 bundle validation, and process-start evidence. Record that the desktop control bridge disconnected and do not mark first-run, light/dark/high-contrast, exact-size, Settings, or full focus-order visual checks complete. Remove the stale phrase that describes VoiceOver or general accessibility as an open gate; keyboard verification remains in scope.

- [x] **Step 5: Final consistency checks and commit**

Run: `git diff --check` and inspect `git status --short`.

Commit: `feat: add workspace keyboard navigation`
