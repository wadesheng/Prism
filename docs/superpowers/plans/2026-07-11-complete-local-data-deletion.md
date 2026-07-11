# Complete Local Data Deletion Plan

**Goal:** Let a Prism owner irreversibly remove the app-managed ledger, reports, caches, preferences, and Keychain secrets without touching exported backups or unrelated files.

**Architecture:** A bounded deletion service owns three explicit components: the exact build-specific Application Support directory, Prism's exact Keychain services, and Prism's UserDefaults domain. The app first stops scheduled work and releases live repositories, then attempts every deletion component even if another fails. The UI requires typing `永久删除`, explains external exports are outside Prism's control, and terminates only after every component succeeds so no runtime can recreate data.

### Task 1: Bounded deletion core

- [x] Test exact storage scope, idempotency, all-component attempts, and partial-failure reporting.
- [x] Test Data Protection Keychain deletion queries and exact Prism service allowlist.
- [x] Implement storage, Keychain, and preference purgers without following or broadening paths.

### Task 2: Safe application lifecycle and UI

- [x] Stop schedulers and release ledger/cache repositories before deletion.
- [x] Add an accessible typed-confirmation flow under Settings → Data.
- [x] Prevent retry/recreation while deletion runs; terminate only after complete success.
- [x] Keep failures visible and retryable without claiming complete deletion.

### Task 3: Beta gate

- [x] Run focused and complete tests plus distribution-key compilation.
- [x] Update privacy, testing, and user documentation with exact scope and limitations.
- [x] Rebuild and verify the Universal 2 package and process startup.
