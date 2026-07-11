# Periodic Report Center Plan

**Goal:** Give Prism a truthful monthly, quarterly, and annual review workflow that becomes more useful over time without fabricating history from the current ledger.

**Architecture:** Persist a compact, versioned `PeriodicReportHistory` inside the encrypted ledger. Each report captures only bounded derived facts and source identity, never a recursive full ledger. A deterministic generator uses the current analysis pipeline and compares only against a previously archived report. Missing baseline, unavailable valuation/FX, stale evidence, risk history, or plan-execution evidence remains an explicit data gap. Reports are manually generated in Beta; no closed-app background promise.

### Task 1: Compact report domain and persistence

- [x] Test monthly/quarterly/annual period boundaries, stable IDs, bounded collections, and legacy ledger decoding.
- [x] Capture net worth, cash flow, emergency coverage, goal progress, category allocation, data quality, and risk profile evidence.
- [x] Compare only against an archived baseline and never infer execution or market attribution without evidence.
- [x] Persist at most 120 reports through ordinary CAS ledger revisions and encrypted backup/export.

### Task 2: Native report center

- [x] Add Reports to the implemented sidebar and show an honest first-report empty state.
- [x] Add polished report generation, history selection, status, metric, comparison, goal, allocation, quality, and gap sections.
- [x] Make unavailable and supplement-required states more prominent than derived commentary.
- [x] Add a readable local report export that excludes secrets, caches, and full paths.

### Task 3: Beta gate

- [x] Run focused, complete, and distribution-key tests.
- [x] Update README, privacy, testing, requirements, and commercial roadmap evidence.
- [x] Rebuild and verify the arm64-only package and process startup.
