# Issues 61–78 final acceptance evidence

Date: 2026-07-29

Implementation commit: `880a88d8b43d91cfc947d1f2eeb75d16f9b571ec`

Branch: `codex/optimize-public-readme`

App under test: local Debug fixture and local arm64 Release bundle

## Result

Issues #61–#78 are ready to close. The final tree provides:

- a conclusion-first local analysis with named evidence, at most three priorities,
  direct recovery actions, and explicit completion conditions;
- useful OpenAI-backed explanation through the Responses API, optional HTTP/HTTPS
  Base URL, no `background` request member, strict fail-closed response validation,
  and readable local rendering;
- durable financial-review sessions for accounts, unassigned assets, and liabilities,
  followed by a review-gated month-end baseline and a separately generated monthly
  report;
- first-run manual/import paths, contextual risk assessment, grouped settings,
  readable long-term wealth axes and annual rows, and five reproducible release
  scenarios.

No real user financial data was included in fixtures or screenshots. The one external
request used the repository's synthetic complete-analysis fixture and the OpenAI key
already saved by Prism, sent only to the user-authorized endpoint
`http://localhost:8080/v1`.

## Issue-to-outcome map

| Issues | Accepted outcome |
| --- | --- |
| #61–#65 | “需要处理” is the single completion center. Every blocking gap states the practical impact, required fields, direct action, and disappearance/recalculation condition. |
| #66–#68 | Analysis starts with a local conclusion and prioritized decisions. Detailed local metrics remain one level deeper; cloud output is explanation only and archived reports live in Records. |
| #69–#71 | Review sessions persist a fixed scope and progress; mixed account/asset/liability evidence gates a traceable month-end baseline; the monthly report is separate and references that baseline. |
| #72 | Asset entry defaults to essential fields, keeps advanced fields behind a keyboard-operable disclosure, and supports unassigned assets without data loss. |
| #73 | Risk assessment is contextual to allocation/long-term planning, versioned, cancellable without a partial save, and absent until explicitly completed. |
| #74–#75 | Manual and CSV-import onboarding persist their exact step. A first saved fact produces the first useful local result; cancel/reopen and successful import/reopen have behavior-level coverage. |
| #76 | Settings use native Application, Data & Privacy, and External Services groups. Ordinary preferences, destructive data controls, credentials, Base URL, and provider controls remain reachable. |
| #77 | Retired terminology, duplicate capability owners, and the legacy read-only data-quality page are removed and guarded by tests. |
| #78 | Five fixed scenarios pass automated journeys and a real Debug visual/interaction matrix in light and dark appearances, plus the final release gates below. |

## Timed manual usability checks

| Check | Result | Evidence |
| --- | --- | --- |
| First useful result | **5 min 38 sec** from onboarding start to the first local result for a CNY 210,000 asset; target ≤10 min | [start](2026-07-29-visual/78-empty-dark-1080x752-onboarding-01.png), [entry](2026-07-29-visual/78-empty-dark-1080x752-onboarding-entry-03.png), [first result](2026-07-29-visual/78-empty-dark-1080x752-first-result-04.png), [post-onboarding brief](2026-07-29-visual/78-empty-dark-1080x752-post-onboarding-decision-05.png) |
| First-screen comprehension | **8 sec** in an independent blind read; target ≤1 min | [final 736 pt analysis summary](2026-07-29-visual/78-complete-light-736pt-analysis-summary-final-17.png) |
| Monthly review | **27 min 59 sec** from start to visible report detail; target 20–30 min | [0/3 scope](2026-07-29-visual/78-monthly-dark-1080x752-session-start-01.png), [pause/resume checkpoint](2026-07-29-visual/78-monthly-dark-1080x752-session-paused-02.png), [liability requires a new balance](2026-07-29-visual/78-monthly-light-1080x752-liability-new-balance-required-18.png), [liability preview](2026-07-29-visual/78-monthly-dark-1080x752-liability-preview-03.png), [corrected baseline](2026-07-29-visual/78-monthly-dark-992x648-baseline-corrected-10.png), [corrected report](2026-07-29-visual/78-monthly-dark-1080x752-report-detail-corrected-11.png) |

The monthly path used the fixed `2026-06-01`–`2026-06-30` scope. The account and
unassigned asset were explicitly confirmed, the liability received a new CNY 49,000
fact dated `2026-06-30`, and only then did the baseline action enable. A pause/resume
checkpoint preserved `0/3`; the finished flow displayed `3/3`. The final report shows the
referenced baseline, 100% coverage, object evidence, source revision, formula version,
and the correctly formatted cutoff `2026-06-30`.

The current light-appearance checkpoint shows the liability as the sole remaining
item at `2/3`, explicitly requires a new period-end balance, and offers no
“no change” confirmation. The earlier screenshot demonstrates pause/resume. Durable
process-restart restoration is verified separately by the financial-review repository
and journey tests, which reload the persisted session before continuing.

For the first-screen check, an independent reviewer saw only the final analysis image.
In 8 seconds they correctly restated net worth **¥218,800**, the five maintenance
items, the three ordered missing-review priorities, the “更新事实” action, and that
completion automatically recalculates the result without a manual repeat assessment.
The image is an exact SwiftUI render at the app's 736 pt analysis-content width and is
437 pt tall, so the complete conclusion, three priorities, actions, and next-step
instruction fit within the 520 pt content-height acceptance bound.

## Five-scenario visual and interaction matrix

The main scene supports a 1080×700 stress frame. The normal macOS window frame used
for final interaction checks is **1080×752** including title-bar chrome; the accepted
partial and complete dark captures intentionally use the stricter 1080×700 frame.
Every scenario was run from `./script/build_and_run.sh --scenario <name>`.

| Scenario | Dark evidence | Light evidence | Interaction/result checked |
| --- | --- | --- | --- |
| Empty ledger | [onboarding](2026-07-29-visual/78-empty-dark-1080x752-onboarding-01.png), [first result](2026-07-29-visual/78-empty-dark-1080x752-first-result-04.png) | [onboarding](2026-07-29-visual/78-empty-light-1080x752-onboarding-06.png) | No fabricated net worth or risk. Boundary/currency/entry choices fit the minimum window; a saved first fact reaches a real local result. |
| Partial data | [analysis](2026-07-29-visual/78-partial-dark-1080x700-analysis-02.png), [direct editor](2026-07-29-visual/78-partial-dark-1080x752-direct-asset-editor-fixed-05.png), [advanced fields](2026-07-29-visual/78-partial-dark-1080x752-asset-editor-advanced-06.png), [Chinese search](2026-07-29-visual/78-partial-dark-1080x752-wealth-search-07.png) | [analysis](2026-07-29-visual/78-partial-light-1080x752-analysis-08.png) | Long Chinese wraps without clipping. Available facts remain visible; cash-flow and valuation gaps each state impact, required fields, completion condition, and exact destination. |
| Complete data | [needs/review](2026-07-29-visual/78-complete-dark-1080x700-needs-09.png) | [decision brief](2026-07-29-visual/78-complete-light-1080x752-decision-final-12.png), [analysis summary](2026-07-29-visual/78-complete-light-736pt-analysis-summary-final-17.png), [chart](2026-07-29-visual/78-complete-light-1360x860-chart-07.png), [annual rows](2026-07-29-visual/78-complete-light-1080x752-annual-table-corrected-15.png) | Conclusion, priorities, next action, selected workspace, chart labels, units, axis notes, and annual year/age rows remain readable at minimum width. |
| Stale data | [analysis](2026-07-29-visual/78-stale-dark-1080x752-analysis-02.png), [direct update](2026-07-29-visual/78-stale-dark-1080x752-direct-update-03.png), [search](2026-07-29-visual/78-stale-dark-1080x752-wealth-search-04.png) | [analysis](2026-07-29-visual/78-stale-light-1080x752-analysis-05.png) | Historical facts remain visible with freshness boundaries; “更新事实” deep-links to the exact object and the return context is retained. |
| Cloud unavailable | [analysis](2026-07-29-visual/78-cloud-unavailable-dark-1080x752-analysis-01.png), [cloud control](2026-07-29-visual/78-cloud-unavailable-dark-1080x752-cloud-control-02.png) | [analysis](2026-07-29-visual/78-cloud-unavailable-light-1080x752-analysis-04.png), [retry/error](2026-07-29-visual/78-cloud-unavailable-light-1080x752-actionable-error-06.png) | A deterministic provider failure says the result was not saved, history is unchanged, local analysis is unaffected, and the same manual button provides retry. No network request is required for core local workspaces. |

Cross-scenario keyboard, search, deep-link, and chart checks:

- the latest Debug build accepted a real pointer click from Decision Brief to Analysis,
  then a Down Arrow moved selection to Planning; both workspace title and blue
  selection changed ([pointer](2026-07-29-visual/78-monthly-dark-1080x752-sidebar-pointer-selected-08.png),
  [keyboard](2026-07-29-visual/78-monthly-dark-1080x752-sidebar-keyboard-selected-09.png));
- toolbar search was checked with Chinese asset text in partial and stale scenarios;
- valuation completion and reminder actions opened the exact editor/object, and the
  source page retained a visible “return” context;
- `ReleaseScenarioJourneyTests.interactionAcceptanceMatrix` loops over **all five**
  fixed scenarios and, for each one, verifies workspace keyboard commands, matching
  and no-match search, typed deep-link return/restoration, and either readable
  year/age/currency chart formatting or an explicit unavailable state with a direct
  action and completion condition;
- `ReleaseScenarioJourneyTests.longChineseMinimumWindowContract` uses the partial
  fixture as the shared layout's worst-case long-Chinese sample at the minimum-window
  bounds; every scenario's light/dark minimum-window rendering is mapped in the table
  above;
- `WorkspaceSessionTests`,
  `SidebarNavigationSourceShapeTests`, `PrismCommandCatalogTests`, and
  workspace-search suites cover the same routes, restoration, commands, and matching
  behavior without depending on screenshots;

## Settings and OpenAI configuration

The SwiftUI settings content declares 760×560 as its minimum, while the actual
non-resizable Settings scene frame produced by macOS is **900×648**. Acceptance used
the full actual frame, not a cropped 760-pixel image.

- Dark: [data management](2026-07-29-visual/76-settings-dark-900x648-data-management-02.png),
  [high-risk deletion](2026-07-29-visual/76-settings-dark-900x648-high-risk-03.png),
  [cloud/Base URL](2026-07-29-visual/76-settings-dark-900x648-cloud-adaptive-final-08.png).
- Light: [general](2026-07-29-visual/76-settings-light-900x648-general-09.png),
  [cloud/Base URL](2026-07-29-visual/76-settings-light-900x648-cloud-10.png).

Pointer and Up/Down keyboard navigation changed the settings detail after concrete
row tags replaced optional tags. The cloud page shows:

- OpenAI Responses API and fixed model `gpt-5.6-sol`;
- optional Base URL, with blank meaning `https://api.openai.com/v1`;
- acceptance of HTTPS and HTTP roots without `/responses`;
- an explicit red plaintext-HTTP warning;
- persisted OpenAI consent bound to the normalized destination, so changing or
  invalidating the Base URL revokes the prior confirmation;
- safely saved credential state and reachable save/delete/test controls.

## Real OpenAI-compatible endpoint

Command:

```sh
PRISM_RUN_REAL_OPENAI_E2E=1 \
OPENAI_BASE_URL=http://localhost:8080/v1 \
swift test --filter OpenAILiveE2ETests
```

Result: **1 test passed in 73.401 seconds**.

The live test uses the saved Prism Development key, copies it into an isolated
temporary database, and deletes that temporary credential afterward. It verifies:

- the configured Base URL is used for connection and generation;
- connection confirms the fixed model and generation returns the expected model;
- the response passes strict envelope, JSON, schema, evidence, template, and model
  validation;
- every trusted proposal task has exactly one matching plan, while applicable
  counterevidence, risks, data gaps, triggers, and completion/review conditions cannot
  be silently omitted;
- the conclusion omits the retired “可评估状态” wording;
- risks/limitations are non-empty and contain concrete amount, percentage, or count
  evidence;
- next steps explicitly say when repeated assessment/report generation is unnecessary;
- internal wire identifiers do not appear in visible report text.

Together with `OpenAIAdvisorRequestFactoryTests.exactRequest`, which inspects the
encoded POST body, this also verifies that the request contains no `background`
member at all.

## Final automated release gates

### Debug and Release suites

```sh
swift test
swift test -c release --no-parallel
```

- Debug: **1,487 tests in 168 suites passed in 10.504 seconds**.
- Release: **1,487 tests in 168 suites passed in 38.294 seconds**.
- The final cleanly invalidated Release test build completed in 282.21 seconds before
  its test run.
- The two sandboxed attempts before Debug were invalid environment attempts: SwiftPM
  could not write its user module cache / apply its nested sandbox. The authoritative
  runs above executed outside that restricted wrapper and reached all tests.

### Isolated Release performance gates

```sh
./script/run_performance_gates.sh
```

All eleven isolated test invocations passed:

| Gate | Final result |
| --- | --- |
| 10,000 transactions / 5,000 valuations | median 22.084 ms; max 23.278 ms |
| 1,000 instruments / 10,000 cached quotes | refresh median 19.794 ms; encrypted cache median 336.440 ms |
| 10,000-row asset import | preview 2,205.310 ms; apply 14.377 ms |
| Production backup KDF | seal 89.098 ms; open 87.758 ms |
| 10,000 news items / 50,000 relationships | relationship median 1,774.008 ms; brief median 80.074 ms |
| 100 institutions / 500 accounts / 10,000 transfers | 915.861 ms |
| 5,000 encrypted advisor reports | replace 3,349.530 ms; page/search 443.026 ms |
| Twenty years of month-end baselines | 0.076 sec |
| 1,000 expected cash events | 0.019 sec |
| Maximum and extreme long-term histories | 0.889 sec and 0.002 sec |

The eleven isolated invocations completed in **310.46 seconds** of wall time.

### Release bundle

```sh
./script/package_release.sh --local
```

Result:

- bundle verification and strict code-sign verification passed;
- executable is Mach-O arm64;
- App: `dist/release/Prism.app`;
- archive: `dist/release/Prism-0.2.0-2.zip`;
- archive size: 11,276,704 bytes;
- SHA-256:
  `a2b1287be51306f766522b1bcb854f5a4790d7df4f6be827887d69e9510ccf3a`.

### Source and launch checks

```sh
bash -n script/build_and_run.sh
git diff --check
./script/build_and_run.sh --scenario complete
```

Result: shell syntax and diff-format checks passed; the final Debug bundle built and
launched one complete-analysis process. The final system appearance is light, matching
the appearance in use before dark-mode validation.

## Independent review

An independent code review found no P1/P2 correctness, security, or maintainability
blockers. Its focused regression run passed **147 tests in 12 suites**. A separate
product-acceptance audit traced every requirement in Issues #61–#78 to implementation,
tests, and evidence: #61–#77 passed directly, while #78 initially required only the
fresh final gates and current visual checkpoints now recorded above. The final Debug,
Release, performance, package, live OpenAI, and visual checks all passed after that
audit; no product-code waiver remains.

## GUI helper diagnosis

Sky Computer Use's “native pipe closed” was isolated to its native accessibility
helper, not a Prism crash:

- Sky could list Prism as running and could read Finder;
- the failure reproduced with Prism's display name, bundle identifier, and full path,
  across rebuilt empty and complete Debug launches and a reset runtime;
- the Sky native service did not have the Apple Events automation entitlement needed
  for this path.

The user explicitly authorized an alternative local GUI route. Final visual checks used
macOS Accessibility APIs, actual pointer/keyboard events, System Events, and
`screencapture`; no product code was changed to accommodate the helper.

## Excluded evidence

The final result does not rely on:

- `_debug-*` images;
- the cropped `76-settings-dark-760x620-general-01.png`;
- pre-fix partial-data editor screenshots;
- month-end/report screenshots containing `2,026`;
- `78-complete-light-1080x752-long-term-final-14.png`, which captured the annual table
  defect before the responsive-column fix.

Those files may remain as diagnostic history, but only the explicitly linked accepted
screens above support the release decision.

## Outside this release scope

- Developer ID signing, notarization, and public distribution credentials;
- regulated financial advice, trade execution, or security recommendations;
- background cloud analysis without explicit user action;
- cloud storage of the local ledger;
- repair of the external Sky Computer Use native helper.
