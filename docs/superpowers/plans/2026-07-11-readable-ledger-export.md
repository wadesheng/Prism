# Readable Ledger Export Plan

**Goal:** Let the owner retrieve Prism financial data without Prism through a complete human-readable JSON export and a spreadsheet-friendly asset/liability CSV export.

**Architecture:** A pure bounded export service accepts only `LedgerSnapshot`, wraps the full snapshot in a versioned JSON envelope, and creates a flat CSV containing assets, every valuation, and liabilities. SwiftUI `FileDocument` adapters expose both formats from Settings → Data. No cache, preferences, API keys, original import files, or filesystem paths enter either document.

### Task 1: Stable export formats

- [x] Write failing JSON round-trip, deterministic output, CSV coverage/escaping, formula-injection and privacy tests.
- [x] Implement versioned JSON with sorted keys and millisecond-preserving ISO-8601 timestamps.
- [x] Implement RFC 4180 UTF-8 CSV with stable columns and spreadsheet formula hardening.

### Task 2: Native Settings workflow

- [x] Add JSON and CSV `FileDocument` adapters.
- [x] Add clearly labeled export actions, plaintext privacy warning, progress and success/failure feedback to Settings → Data.
- [x] Generate documents off the main actor and never display a full local path.

### Task 3: Beta verification

- [ ] Run focused and complete tests, distribution-key compilation, Release build and Universal 2 bundle verification.
- [ ] Document format scope, privacy warning and recovery distinction from encrypted `.prismbackup`.
