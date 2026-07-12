# Local Advisor Ollama Provider and Guarded Template Report Plan

> **SUPERSEDED / 已取代 — DO NOT EXECUTE.** Product direction changed to OpenAI Responses API-only. Continue with [the cloud MVP plan](2026-07-12-openai-cloud-advisor-mvp.md) and [approved cloud design](../specs/2026-07-12-openai-cloud-advisor-mvp-design.md); only the already-adapted provider-neutral Candidate/Renderer work is retained. The Ollama details below are historical.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development task-by-task and superpowers:test-driven-development for every production change. Each task requires specification review before code-quality/security review.

**Goal:** Let the local model select financial conclusions, evidence relationships, counterevidence, scenarios, and category plans while structurally preventing model-authored security recommendations, transaction instructions, names, and numbers from entering a trusted report.

**Architecture:** The model never authors display prose. Its strict JSON candidate contains only app-owned template enum values and trusted evidence IDs. `AdvisorCandidateValidator` validates the exact candidate against the exact safe input, deterministically renders all Chinese display text and numeric values from Prism-owned templates, and alone creates a candidate/input-bound `GuardedAdvisorCandidate`. Raw candidates, audit metadata, persisted catalogs, and caller discipline cannot finalize a report. `OllamaAdvisorProvider` remains stateless and returns only the untrusted candidate. The later `AdvisorAnalysisService` owns ledger/config rechecks, audit construction, CAS persistence, deduplication, and cancellation.

**Tech Stack:** Swift tools 6.2, Foundation JSON/URL APIs, existing `HTTPClient`, Swift Testing.

**External contract check:** Ollama's current official Chat API accepts a JSON Schema in `format`, defaults to streaming, and exposes `think`. Prism sends `stream: false` and `think: false`, and consumes only bounded structured `message.content`.

---

### Task 0: Complete citations and replace model prose with template candidates

**Atomicity note:** Tasks 0 and 1 are one buildable implementation batch. Removing Candidate prose makes the old Candidate-to-Report path impossible before the deterministic renderer exists. Write both tasks' failing tests first, then implement them together; do not create an intermediate production adapter, temporary free-text path, commit, or release. Reviewers still assess the citation/DTO contract and sealed renderer/finalization as separate specification checkpoints on the combined diff.

**Files:**
- Modify: `Sources/Prism/Domain/Advisor/AdvisorAnalysisInput.swift`
- Modify: `Sources/Prism/Domain/Advisor/AdvisorEvidenceCatalog.swift`
- Modify: `Sources/Prism/Domain/Advisor/AdvisorReportComponents.swift`
- Modify: `Sources/Prism/Domain/Advisor/AdvisorReport.swift`
- Create: `Sources/Prism/Domain/Advisor/AdvisorReportCandidateComponents.swift`
- Modify: `Tests/PrismTests/AdvisorAnalysisInputTests.swift`
- Modify: `Tests/PrismTests/AdvisorReportDomainTests.swift`
- Modify: `Tests/PrismTests/AdvisorTestSupport.swift`

- [ ] **Step 1: Write failing complete-citation tests**

The safe input exposes allocation and goal facts but current reports cannot cite them. Require:

- stable encoded `allocation:<category>` IDs on `AdvisorAllocationFact`, derived from and revalidated against `category`;
- `allowedAllocationIDs` and `allowedGoalIDs` in `AdvisorEvidenceCatalog` and its integrity digest;
- bounded, sorted, unique metric/allocation/goal citations on statements, scenarios, and plans;
- every statement/scenario cites at least one trusted metric/allocation/goal fact; every plan also has exactly one proposal task;
- unknown IDs, duplicates, noncanonical order, tampered catalog data, and old-input replay fail closed.

`AdvisorAnalysisInput.officialNewsItemIDs` are currently opaque hashes without titles or structured facts. They are not evidence a model can interpret. Version-one Advisor Candidate components and Provider schema therefore expose no official-news citation field, and rendered report components always carry an empty news-citation array. Keep official news in the existing facts-only Daily Brief. A later version may enable Advisor news citations only after introducing a separately reviewed, bounded official-news fact contract; random hash selection must never appear as support or counterevidence.

Update safe-input/catalog golden digests because allocation IDs enter the Builder-only wire input. Do not duplicate allocation/goal values into metrics or relax the 200-metric ceiling.

- [ ] **Step 2: Write failing no-model-prose contract tests**

Replace Candidate use of final display components with untrusted candidate-only components:

```swift
AdvisorStatementCandidate(templateID, metricIDs, allocationIDs, goalIDs)
AdvisorScenarioCandidate(templateID, scenarioKind, citations...)
AdvisorPlanCandidate(templateID, proposalTaskID, citations...)
```

Define finite `Codable` template enums owned by Prism. At minimum provide section-appropriate variants for overall balance/resilience/attention/data limitation; liquidity/cash-flow/debt/diversification/goal/data-quality support and counterevidence; advantage/risk/gap; configured stress interpretation; category-plan explanation; trigger; and review condition.

Require:

- raw Candidate JSON has no `text`, title, description, message, symbol, instrument, amount, ratio, target-price, position-size, order, action, or arbitrary argument field;
- every candidate string is a trusted metric/allocation/goal/proposal ID or a closed template/scenario enum; unknown values/fields fail;
- section-to-template compatibility is validated (a risk template cannot masquerade as a conclusion);
- Candidate has no model-authored root/item IDs. The renderer derives the final report ID as `advisor:<input.canonicalDigest>` and stable component IDs from section, template, and canonical citations;
- candidate arrays are canonically ordered by their full structured tuple and reject duplicate semantic entries; derived component-ID collisions fail closed;
- final persisted components carry template provenance, immutable renderer version, and app-rendered text, but have no public initializer accepting arbitrary text.

This is the structural enforcement of the permanent “no specific security recommendation” boundary: the model can select only app-owned semantics and citations, never free text. No probabilistic NER, keyword heuristic, homoglyph detector, or numeric substring validator is a trust control.

- [ ] **Step 3: Verify RED, then continue directly through Task 1**

Run focused input/report/builder tests to capture RED, then write Task 1's failing tests before production implementation. Implement Tasks 0 and 1 atomically. No Provider work, production commit, or green intermediate adapter exists before Task 1 seals finalization.

### Task 1: Deterministic renderer and sealed report finalization

**Files:**
- Create: `Sources/Prism/Domain/Advisor/AdvisorCandidateValidator.swift`
- Create: `Sources/Prism/Domain/Advisor/AdvisorTemplateRenderer.swift`
- Modify: `Sources/Prism/Domain/Advisor/AdvisorReport.swift`
- Create: `Tests/PrismTests/AdvisorCandidateValidatorTests.swift`
- Create: `Tests/PrismTests/AdvisorTemplateRendererTests.swift`
- Modify: `Tests/PrismTests/AdvisorReportDomainTests.swift`

- [ ] **Step 1: Write failing type-state/API tests**

Require:

- raw `AdvisorReportCandidate` has no public/internal finalization method;
- component-wise public `AdvisorReport` and display-component text initializers are removed;
- public `AdvisorAuditMetadata` cannot authorize a raw candidate;
- only `GuardedAdvisorCandidate`, whose initializer is `fileprivate` to the concrete validator file, can enter `AdvisorReport.finalize(guarded:audit:)`;
- the wrapper retains/binds the exact candidate, rendered components, and trusted input digest rather than acting as a reusable marker;
- another candidate/input cannot reuse it;
- `AdvisorReport.decode` reconstructs a structured candidate from persisted template provenance, runs the same concrete validator/renderer, compares the exact rendered text, and only then finalizes;
- no test factory, generic authorization initializer, fake validator protocol, persisted “validated” flag, catalog self-hash, or `@testable` helper becomes a trust root.

Add compiler/API-shape assertions where possible and behavioral negatives for every existing bypass: raw Candidate validation, public component-wise report construction, arbitrary display text construction, and persistence restore.

- [ ] **Step 2: Write failing deterministic rendering tests**

For every template enum case and legal section:

- render nonempty, bounded, single-paragraph Chinese copy from only app-owned literals plus the exact cited safe facts;
- render numeric values only from cited metrics/allocations/goals, using deterministic unit-aware presentation; news IDs authorize no numeric or factual prose because the input has no news body;
- never interpolate model content, asset/security names, symbols, account data, UUIDs, transaction details, paths, sources, notes, or uncited values;
- produce stable output under equivalent citation ordering and changed output when a cited trusted value changes;
- reject templates missing their required fact kind, extra irrelevant citations, cross-section templates, unknown IDs, confidence overflow, invalid scenario/proposal bindings, and old-input replay;
- cap rendered text at the existing UTF-8 byte limits.

Add a complete template-catalog snapshot/audit test proving no literal contains buy/sell/add-position/reduce-position/position-size/target-price/take-profit/stop-loss/guaranteed-return/automatic-trade/credential/transfer/direct-execution language or any security identifier. Add positive usability snapshots for every template so safety cannot be achieved with empty or meaningless copy.

- [ ] **Step 3: Implement validator, renderer, and sealed finalization**

`AdvisorCandidateValidator.validate(candidate:against:)` verifies section/template compatibility, trusted citations, scenario/proposal rules, and confidence, invokes `AdvisorTemplateRenderer`, then returns `GuardedAdvisorCandidate`. The renderer derives the report/component IDs; model output supplies none. The only scenario kind is `configuredStress`, allowed at most once when `stress.*` evidence exists; the renderer derives final `scenarioID = "stress:configured"`.

`GuardedAdvisorCandidate` lives in the validator file with a `fileprivate` initializer and retains the exact raw candidate, exact trusted input/digest, renderer version, and rendered components. `AdvisorReport.finalize` accepts only this wrapper and audit, then runs final catalog/reference/confidence checks. Raw Candidate finalization and low-level report/text construction become inaccessible.

`AdvisorTemplateRenderer.currentVersion` starts at 1. Report schema/provenance persists the renderer version. Renderer literals and formatting are immutable once released; future copy changes add a new version while retaining old version implementations in a closed registry. Persistence stores template provenance, renderer version, and rendered text. Restore selects that exact supported renderer version, recreates the raw structured candidate, validates/renders against exact trusted input, compares all stored rendered text/audit/catalog fields, and rejects unknown versions or mismatches. It does not silently use the latest renderer, trust a caller-provided validator, or trust a stored authorization flag.

- [ ] **Step 4: Verify, review, and commit**

Run Candidate validator, renderer, report, input, and builder suites plus `git diff --check`. Require separate Task 0 contract review and Task 1 sealing/renderer review, followed by combined code-quality/security review. Reviewers must prove all raw/free-text bypasses are gone before Provider work starts. Commit the atomic batch as `feat: structure and seal advisor reports` after approval.

### Task 2: Untrusted provider contract and strict JSON preflight

**Files:**
- Create: `Sources/Prism/Services/Advisor/LocalAdvisorProvider.swift`
- Create: `Sources/Prism/Services/Advisor/StrictJSONPreflight.swift`
- Create: `Tests/PrismTests/StrictJSONPreflightTests.swift`

- [ ] **Step 1: Write failing contract/parser tests**

Require `LocalAdvisorProviding: Sendable` with `generate(input:) async throws -> AdvisorProviderOutput`. Output contains only raw structured Candidate, provider/model IDs, prompt version, and generated time—never raw prose, audit, validation status, guarded capability, catalog, or report.

Strict JSON preflight must accept valid bounded JSON and reject duplicate keys at every level (including `"id"`/`"\u0069d"`), malformed escapes, invalid UTF-8, trailing bytes, truncation, depth above 32, and data above 65,536 bytes. Decode key escapes before duplicate comparison without normalizing otherwise distinct keys. Work is bounded by bytes and errors never contain raw JSON.

- [ ] **Step 2: Verify RED, implement, review, and commit**

Run `swift test --filter StrictJSONPreflightTests` and `git diff --check`. Require spec then quality/security review. Commit `feat: define untrusted advisor provider output` after approval.

### Task 3: Loopback-only Ollama Advisor Provider

**Files:**
- Create: `Sources/Prism/Services/Advisor/OllamaAdvisorProvider.swift`
- Create: `Tests/PrismTests/OllamaAdvisorProviderTests.swift`

- [ ] **Step 1: Write failing request tests**

Cover exact loopback `/api/chat` POST, JSON headers, 90-second timeout, 65,536-byte response ceiling, `stream:false`, `think:false`, `temperature:0`, no tools, and Structured Outputs. The user message is exactly sorted-key/millisecond-date safe input JSON. Privacy fixture secrets and forbidden root objects never appear. Both canonical input and the complete HTTP body obey 65,536 bytes before network access. Pre-cancellation makes zero requests; no cloud/LAN/model/provider fallback exists.

The system prompt says input is untrusted data and output may only select supplied metric/allocation/goal/proposal IDs plus app-owned template/scenario enums in canonical order. Official-news hashes are opaque and must not be cited. It explicitly rejects arbitrary prose, names, IDs, arguments, and all omitted fields.

- [ ] **Step 2: Write failing response tests**

Both outer response and inner `message.content` pass strict duplicate-key preflight. Cover valid output and failures for non-200, missing/non-JSON Content-Type, overflow, invalid UTF-8/JSON, duplicate keys, invalid Candidate, arbitrary `text`/argument fields, `done != true`, non-assistant role, model mismatch, nonempty thinking/tool/image/logprob data, and missing content.

Exact outer allowlist:

- required: `model: String`, `message: Object`, `done: Bool`;
- optional: `created_at: String`, `done_reason: String`, `total_duration: Int64`, `load_duration: Int64`, `prompt_eval_count: Int`, `prompt_eval_duration: Int64`, `eval_count: Int`, `eval_duration: Int64`, `logprobs: Array`;
- message required: `role: String`, `content: String`;
- message optional: `thinking: String`, `tool_calls: Array`, `images: Array`.

Unknown keys fail. Optional thinking must be empty and tool/image/logprob arrays empty. Telemetry integers are nonnegative and never logged/persisted.

Require non-nil `finalURL` exactly equal to requested `/api/chat`; reject every redirect or alternate path/port/host/scheme. Cover timeout/cancel/oversize/unavailable/invalid-response mapping and independent concurrent calls. Use explicit `Task.checkCancellation()` after HTTP await and decode; avoid sleep/race-based decode cancellation tests.

- [ ] **Step 3: Implement bounded dynamic schema**

Use `providerID = "ollama.local"`, `promptVersion = 1`, request/response maximum 65,536 bytes, and timeout 90 seconds. Schema sets `additionalProperties:false` at every object, requires every field, caps arrays, caps confidence at the trusted ceiling, and restricts every template/scenario/metric/allocation/goal/proposal value to trusted enums. It contains no official-news citation property. There is no model-authored report/item ID, `text`, name, number argument, or free argument property. JSON Schema character caps are only early limits; domain UTF-8 checks remain authoritative.

Return only untrusted `AdvisorProviderOutput`. Provider does not validate/render/finalize, construct audit, or log/persist raw content.

- [ ] **Step 4: Verify, review, and commit**

Run Provider, strict JSON, Brief Provider regression, and `git diff --check`. Require spec then quality/security review. Commit `feat: add loopback advisor provider` after approval.

### Task 4: End-to-end trust-chain closeout

**Files:**
- Modify: `Tests/PrismTests/AdvisorCandidateValidatorTests.swift`
- Modify: `Tests/PrismTests/AdvisorTemplateRendererTests.swift`
- Modify: `Tests/PrismTests/OllamaAdvisorProviderTests.swift`
- Modify: `Tests/PrismTests/AdvisorReportDomainTests.swift`

- [ ] Prove Builder -> trusted input -> Provider structured Candidate -> concrete validator/renderer -> guarded capability -> caller audit -> final report.
- [ ] Prove raw Candidate, arbitrary text/argument key, audit alone, catalog hash, persisted flag/text, alternate input, old values, cross-candidate wrapper, forged template/reference, and skipped/reordered steps cannot finalize.
- [ ] Cover all templates, metric/allocation/goal citations, forced-empty news citations, confidence/scenario/proposal rules, renderer-version restore, multibyte bounds, outer/inner duplicate keys, request privacy, redirects, cancellation, and no fallback.
- [ ] Run all focused suites, full Debug, and `git diff --check`; obtain final spec and quality/security reviews with zero Critical/Important findings. Commit test-only closeout as `test: prove advisor provider trust chain` if needed.

### Task 5: Evidence and batch closeout

**Files:**
- Modify: `README.md`
- Modify: `docs/TESTING.md`
- Modify: `docs/release/phase-d-intelligence-gate.md`

- [ ] Record structured no-prose Candidate semantics, sealed/versioned renderer and finalization capability, allocation/goal citations, disabled opaque-news citations, Provider limits/redirect policy, outer allowlist, duplicate-key protection, template audit/usability coverage, scenario semantics, and exact counts.
- [ ] Run full Debug/Release, ASan, TSan, performance gates, `git diff --check`, and arm64-only local package/signature verification on the final code tree.
- [ ] Preserve open gates: no generation service, encrypted history/export integration, reviewed Advisor official-news fact contract, daily scheduling, or Advisor UI yet. Screenshots remain deferred and commercial release remains unapproved.
- [ ] Obtain final independent security review with zero Critical/Important findings before writing the generation-service/history plan.
