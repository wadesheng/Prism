# First-Run Onboarding Plan

**Goal:** Give a new Prism owner a polished, truthful first-run flow that establishes privacy boundaries, report currency, five-dimensional risk profile, and optional loopback-only Ollama before any external data runtime starts.

**Architecture:** Persist only a strict onboarding-completed boolean in `AppPreferences`. Existing non-empty ledgers migrate silently. A pure `OnboardingDraft` validates the versioned risk profile and Ollama configuration. `AppStore` commits report currency and risk profile in one CAS revision; only after that succeeds are preferences completed and external market/intelligence runtimes prepared.

### Task 1: Persistent eligibility and atomic configuration

- [x] Test strict preference persistence, malformed-value repair and existing-ledger migration.
- [x] Test five risk dimensions and loopback-only Ollama validation.
- [x] Add one-revision AppStore onboarding configuration.

### Task 2: Native onboarding experience

- [x] Add privacy/network/local-AI boundary page.
- [x] Add report-currency and five-dimensional risk questionnaire pages.
- [x] Add optional Ollama page with no cloud fallback.
- [x] Prevent dismissal or completion before validated ledger persistence.
- [x] Delay external runtime preparation until onboarding completes.

### Task 3: Beta gate

- [ ] Run focused and complete test suites plus distribution-key compilation.
- [ ] Rebuild and verify the Universal 2 local package and process startup.
- [ ] Document first-run behavior and privacy boundary.
