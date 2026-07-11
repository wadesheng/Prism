# Local Reminder Center Plan

**Goal:** Make Prism surface evidence-backed financial follow-ups while the app is running, with optional privacy-preserving macOS notifications and no trading prompts.

**Architecture:** Add optional maturity and renewal dates to assets as backward-compatible ledger fields. A deterministic `FinancialReminderEngine` derives stable reminders from the ledger and existing analysis/data-quality engines. The in-app reminder center needs no system permission. macOS notifications are opt-in, contain only a generic count by default, are replaced rather than accumulated, and never claim background execution while Prism is closed.

### Task 1: Reminder evidence and deterministic engine

- [x] Add backward-compatible asset maturity and renewal dates with category-aware editing.
- [x] Test stable ordering, date boundaries, archive exclusion, and bounded output.
- [x] Derive maturity, renewal, goal review, emergency-fund, allocation-boundary, and stale-data reminders only when evidence is available.
- [x] Confirm short-term price movement never creates a reminder.

### Task 2: High-quality in-app experience

- [x] Add a sidebar reminder center with summary cards, severity grouping, evidence text, and empty/error states.
- [x] Refresh deterministically from the current ledger revision and local calendar day.
- [x] Add explicit reminder preferences without implying background guarantees.

### Task 3: Optional macOS delivery

- [x] Test authorization state mapping, generic notification content, replacement identifiers, and disabled behavior.
- [x] Request notification permission only after an explicit user action.
- [x] Schedule only while the app is active and clearly document that quitting Prism stops updates.
- [x] Implement a truthful macOS login-item control or keep notification reliability copy explicit until available.

### Task 4: Beta gate

- [x] Run focused, complete, and distribution-key tests.
- [x] Update README, privacy, testing, and product specification evidence.
- [x] Rebuild and verify the Universal 2 package and process startup.
