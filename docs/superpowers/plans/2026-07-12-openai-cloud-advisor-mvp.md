# OpenAI Cloud Advisor MVP Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Every task requires specification review before code-quality/security review.

**Goal:** Deliver a manually triggered OpenAI Responses API financial analysis MVP with BYOK Keychain credentials, privacy-safe structured input, app-owned deterministic report rendering, clear UI states, and one encrypted latest report.

**Architecture:** OpenAI receives only `AdvisorAnalysisInput` and can return only a closed `AdvisorReportCandidate` of template and trusted evidence IDs. A provider-neutral validator and versioned renderer create the only unforgeable capability that may finalize a report. A single-flight actor rechecks the exact ledger/input before replacing a capacity-one encrypted local report; SwiftUI observes a MainActor controller and never handles credentials or raw model output.

**Tech Stack:** Swift 6.2 / Swift Testing, SwiftUI + Observation, Foundation `URLSession`, OpenAI Responses API + Structured Outputs, Security/Data Protection Keychain, CryptoKit ChaChaPoly, existing deterministic analysis and action-plan engines.

**Supersedes:** `docs/superpowers/plans/2026-07-12-advisor-provider.md`. Ollama, local-model settings, local narrative generation, automatic Advisor scheduling, history/export, and news joint analysis are not part of this plan.

---

## File responsibility map

- `Domain/Advisor`: provider-neutral safe input, structured candidate DTOs, trusted references, renderer, audit, stored-report recovery envelope.
- `Services/Advisor`: OpenAI request/schema/envelope boundary and manual-generation actor.
- `Services/Security`: current-device OpenAI credential wrapper and latest-report encryption key.
- `Stores`: capacity-one encrypted latest-report repository only.
- `Features/Analysis`: observable controller, presentation, report/card UI.
- `Features/Settings`: OpenAI credential/configuration UI; Intelligence settings become facts-only.
- `App`: runtime composition, cancellation, restore, and complete-deletion ordering.

### Task 1: Preserve and adapt the structured Advisor trust chain

**Files:**
- Modify: `Sources/Prism/Domain/Advisor/AdvisorAnalysisInput.swift`
- Modify: `Sources/Prism/Domain/Advisor/AdvisorEvidenceCatalog.swift`
- Modify: `Sources/Prism/Domain/Advisor/AdvisorReportComponents.swift`
- Modify: `Sources/Prism/Domain/Advisor/AdvisorReport.swift`
- Create: `Sources/Prism/Domain/Advisor/AdvisorReportCandidateComponents.swift`
- Create: `Sources/Prism/Domain/Advisor/AdvisorCandidateValidator.swift`
- Create: `Sources/Prism/Domain/Advisor/AdvisorTemplateRenderer.swift`
- Modify: `Tests/PrismTests/AdvisorAnalysisInputTests.swift`
- Modify: `Tests/PrismTests/AdvisorReportDomainTests.swift`
- Create: `Tests/PrismTests/AdvisorCandidateValidatorTests.swift`
- Create: `Tests/PrismTests/AdvisorTemplateRendererTests.swift`

- [x] **Step 1: Preserve the recorded RED/GREEN evidence and inspect the current uncommitted diff**

The provider-neutral implementation already recorded RED for missing allocation IDs, Candidate DTOs, Renderer, guarded capability, and sealed finalization, then GREEN with 30 tests in 5 suites. Do not revert or rewrite it. Inspect every changed file and map the former 15 report-domain security tests to Report (11), Validator (2), and Renderer (2).

Run:

```bash
git diff -- Sources/Prism/Domain/Advisor Tests/PrismTests/Advisor\*
swift test --filter AdvisorAnalysisInputTests \
  --filter AdvisorReportDomainTests \
  --filter AdvisorCandidateValidatorTests \
  --filter AdvisorTemplateRendererTests \
  --filter AdvisorInputBuilderTests
```

Expected: 30 tests / 5 suites pass before cloud audit changes.

- [x] **Step 2: Write RED audit tests for the OpenAI-only contract**

Add tests requiring exact provider ID and separate model identities:

```swift
let audit = try AdvisorAuditMetadata(
    providerID: "openai.responses",
    requestModelID: "gpt-5.6-terra",
    responseModelID: "gpt-5.6-terra",
    promptVersion: 1,
    generatedAt: generatedAt,
    validationStatus: .validated,
    inputDigest: input.canonicalDigest
)
#expect(audit.providerID == "openai.responses")
#expect(audit.requestModelID == "gpt-5.6-terra")
#expect(audit.responseModelID == "gpt-5.6-terra")
```

Reject `ollama.local`, blank/oversized model IDs, unknown provider IDs, changed input digests, arbitrary display text, nonempty Candidate news citations, and raw Candidate finalization.

Run: `swift test --filter 'AdvisorReportDomainTests|AdvisorCandidateValidatorTests|AdvisorTemplateRendererTests'`

Expected RED: current audit initializer accepts only `modelID` and hard-codes `ollama.local`.

- [x] **Step 3: Implement provider-neutral structured types and OpenAI audit metadata**

Use this public shape:

```swift
public struct AdvisorAuditMetadata: Codable, Equatable, Sendable {
    public let providerID: String          // exactly openai.responses in schema v1
    public let requestModelID: String      // configured allowlist value
    public let responseModelID: String     // verified Responses envelope value
    public let promptVersion: Int
    public let generatedAt: Date
    public let validationStatus: AdvisorValidationStatus
    public let inputDigest: String
}
```

Keep these enforced properties from the current diff:

- model Candidate has no prose, names, amounts, report IDs, item IDs, or news citations;
- allocation IDs are derived `allocation:<category>` values and included with goal IDs in the trusted catalog;
- semantic tuples are canonical and unique;
- `AdvisorCandidateValidator` alone constructs `GuardedAdvisorCandidate`;
- `AdvisorTemplateRenderer` version 1 owns all Chinese copy and exact safe-fact formatting;
- `AdvisorReport.finalize(guarded:audit:)` is the only finalization path;
- restore re-renders with the persisted renderer version and compares exact content.

- [x] **Step 4: Verify, independently review, and commit**

Run the five focused suites, `swift test`, and `git diff --check`. Require separate specification and security/quality reviews with zero Critical/Important findings.

Commit:

```bash
git add Sources/Prism/Domain/Advisor Tests/PrismTests/Advisor*.swift
git commit -m "feat: structure and seal cloud advisor reports"
```

### Task 2: Remove Ollama and local-model product capability safely

**Files:**
- Delete: `Sources/Prism/Services/Intelligence/OllamaBriefProvider.swift`
- Delete: `Sources/Prism/Services/Intelligence/BriefNarrativeValidator.swift`
- Delete: `Tests/PrismTests/OllamaBriefProviderTests.swift`
- Delete: `Tests/PrismTests/BriefNarrativeValidatorTests.swift`
- Modify: `Sources/Prism/Services/Intelligence/HoldingsIntelligenceService.swift`
- Modify: `Sources/Prism/Features/Intelligence/HoldingsIntelligenceController.swift`
- Modify: `Sources/Prism/Features/Intelligence/HoldingsIntelligenceView.swift`
- Modify: `Sources/Prism/Features/Intelligence/IntelligencePresentation.swift`
- Modify: `Sources/Prism/Features/Settings/IntelligencePreferences.swift`
- Modify: `Sources/Prism/Features/Settings/IntelligenceSettingsView.swift`
- Modify: `Sources/Prism/Features/Settings/PrivacySettingsView.swift`
- Modify: `Sources/Prism/Features/Onboarding/OnboardingView.swift`
- Modify: `Sources/Prism/App/AppBootstrap.swift`
- Modify: `Sources/Prism/App/PrismApp.swift`
- Modify: `Tests/PrismTests/HoldingsIntelligenceServiceTests.swift`
- Modify: `Tests/PrismTests/IntelligencePresentationTests.swift`
- Modify: `Tests/PrismTests/IntelligenceDomainModelTests.swift`
- Modify: `Tests/PrismTests/IntelligenceSettingsTests.swift`
- Modify: `Tests/PrismTests/SettingsTests.swift`
- Modify: `Tests/PrismTests/AppBootstrapTests.swift`
- Modify: `Tests/PrismTests/DistributionArchitectureTests.swift`

- [x] **Step 1: Write RED migration and architecture tests**

Require startup to remove all legacy preference keys:

```swift
defaults.set(true, forKey: "intelligence.ollamaEnabled")
defaults.set("http://127.0.0.1:11434", forKey: "intelligence.ollamaEndpoint")
defaults.set("qwen3:8b", forKey: "intelligence.ollamaModel")
_ = IntelligencePreferences(defaults: defaults)
#expect(defaults.object(forKey: "intelligence.ollamaEnabled") == nil)
#expect(defaults.object(forKey: "intelligence.ollamaEndpoint") == nil)
#expect(defaults.object(forKey: "intelligence.ollamaModel") == nil)
```

Add architecture assertions that active `Sources/Prism`, onboarding, and settings contain no `Ollama`, `11434`, loopback AI, local model, `generateNarrative`, `BriefNarrativeProviding`, `ollamaConfiguration`, `saveOllama`, `aiUnavailable`, or `localInferences` path. Current product/legal copy is updated and scanned in Task 9 so this task remains independently green.

Preserve one compatibility test: a schema-1 encrypted Intelligence state containing legacy narrative decodes, Presentation ignores it, and the next refresh saves facts-only briefs with `narrative:nil` and `aiPromptVersion:nil`.

- [x] **Step 2: Make Holdings Intelligence facts-only**

Remove narrative generation from protocols, service, controller, presentation, and view. Keep legacy `DailyBrief` narrative Codable types/fields only to decode old encrypted state; never generate or display them. Rebuild retained briefs as facts-only during the next successful save.

The resulting service factory is:

```swift
func makeRefreshService(
    sources: [NewsSourceDescriptor],
    httpClient: any HTTPClient = URLSessionHTTPClient(),
    retentionPolicy: IntelligenceRetentionPolicy = .standard
) -> HoldingsIntelligenceService
```

- [x] **Step 3: Remove local-model settings, onboarding, and bootstrap injection**

Make onboarding three pages: privacy/network boundary, reporting currency, and five risk dimensions. Cloud API configuration is optional later and never blocks onboarding. Remove Ollama fields/methods from `IntelligencePreferences`; always delete the three legacy keys at initialization.

After removing the Ollama settings section, retain an explicit “应用资讯设置” action that rebuilds the facts-only Intelligence runtime, so official-source toggles still affect the running service.

Update privacy UI to say deterministic calculations remain local and only a manual OpenAI generation sends the documented safe projection.

- [x] **Step 4: Delete provider files, verify compatibility, review, and commit**

Run:

```bash
swift test --filter 'HoldingsIntelligenceServiceTests|IntelligencePresentationTests|IntelligenceDomainModelTests'
swift test --filter 'SettingsTests|IntelligenceSettingsTests|AppBootstrapTests'
rg -n -i 'ollama|11434|ollama\.local|generateNarrative|BriefNarrativeProviding|ollamaConfiguration|saveOllama|aiUnavailable|localInferences' Sources Tests
swift test
git diff --check
```

Expected `rg`: only explicit legacy migration identifiers in tests/domain compatibility are allowed and individually reviewed. Obtain spec then quality review.

Commit: `feat: remove local model capability`.

### Task 3: Add isolated OpenAI credentials and reject-all redirect transport

**Files:**
- Create: `Sources/Prism/Services/Security/OpenAIAdvisorCredentialStore.swift`
- Modify: `Sources/Prism/Services/MarketData/HTTPClient.swift`
- Create: `Sources/Prism/Services/Advisor/OpenAIAdvisorConfiguration.swift`
- Create: `Tests/PrismTests/OpenAIAdvisorCredentialStoreTests.swift`
- Create: `Tests/PrismTests/HTTPClientTests.swift`

- [x] **Step 1: Write RED credential-isolation tests**

Use a fixed account and independent service:

```swift
enum OpenAIAdvisorConfiguration {
    static let providerID = "openai.responses"
    static let requestModelID = "gpt-5.6-terra"
    static let endpoint = URL(string: "https://api.openai.com/v1/responses")!
    static let modelEndpoint = URL(string: "https://api.openai.com/v1/models/gpt-5.6-terra")!
}

struct KeychainOpenAIAdvisorCredentialStore {
    static let service = "com.wadesheng.Prism.openai-advisor-api-key"
    static let account = "openai.responses"
}
```

Test save/read/delete, whitespace/control rejection, missing/locked/denied mapping, Data Protection Keychain, `WhenUnlockedThisDeviceOnly`, `synchronizable=false`, noninteractive reads, background access, redacted description, and no secret in errors. Prove Twelve Data and OpenAI accounts/services cannot read each other.

- [x] **Step 2: Implement the wrapper without duplicating Keychain code**

Wrap `KeychainProviderAPIKeyStore(service:)`; do not create a second Security client. The wrapper exposes only fixed-provider methods:

```swift
protocol OpenAIAdvisorCredentialManaging: Sendable {
    func apiKey() throws -> String
    func save(_ apiKey: String) throws
    func delete() throws
}
```

All UI-facing calls use detached/background helpers. A key-status probe returns only configured/missing/locked/error, never the key value.

- [x] **Step 3: Write RED redirect-policy tests and implement reject-all**

Add:

```swift
public enum HTTPRedirectPolicy: Sendable {
    case sameOriginOnce
    case rejectAll
}
```

`URLSessionHTTPClient` defaults to `.sameOriginOnce` for existing RSS/market callers. OpenAI constructs it with `.rejectAll`. Test one same-origin 30x: default follows once, reject-all cancels and maps to `.invalidResponse`; cross-origin remains rejected in both modes.

- [x] **Step 4: Verify, review, and commit**

Run credential, HTTP client, Provider API key regression, Complete Deletion regression, full tests, and `git diff --check`. Commit `feat: secure OpenAI advisor credentials` after two-stage review.

### Task 4: Implement the strict OpenAI Responses Provider

**Files:**
- Create: `Sources/Prism/Services/Advisor/AdvisorCandidateProvider.swift`
- Create: `Sources/Prism/Services/Advisor/StrictJSONPreflight.swift`
- Create: `Sources/Prism/Services/Advisor/OpenAIAdvisorCandidateSchema.swift`
- Create: `Sources/Prism/Services/Advisor/OpenAIAdvisorRequestFactory.swift`
- Create: `Sources/Prism/Services/Advisor/OpenAIResponsesAdvisorProvider.swift`
- Create: `Tests/PrismTests/StrictJSONPreflightTests.swift`
- Create: `Tests/PrismTests/OpenAIAdvisorCandidateSchemaTests.swift`
- Create: `Tests/PrismTests/OpenAIAdvisorRequestFactoryTests.swift`
- Create: `Tests/PrismTests/OpenAIResponsesAdvisorProviderTests.swift`

- [x] **Step 1: Define RED provider contract tests**

Use these types:

```swift
public enum AdvisorProviderError: Error, Equatable, Sendable {
    case missingKey, invalidKey, permissionDenied, rateLimitedOrQuota
    case timeout, networkUnavailable, serviceUnavailable, refusal
    case incompleteResponse, responseTooLarge, malformedEnvelope
    case invalidCandidate, cancelled
}

public struct AdvisorCandidateResult: Sendable {
    public let candidate: AdvisorReportCandidate
    public let requestModelID: String
    public let responseModelID: String
    public let promptVersion: Int
}

public protocol AdvisorCandidateProviding: Sendable {
    func generateCandidate(for input: AdvisorAnalysisInput) async throws -> AdvisorCandidateResult
    func testConnection() async throws
}
```

`OpenAIResponsesAdvisorProvider` receives an `OpenAIAdvisorCredentialManaging` dependency and reads the Key only immediately before constructing a request. The result has no audit, validation status, catalog, guarded capability, final report, raw response, or response ID.

- [x] **Step 2: Implement bounded duplicate-key JSON preflight**

Write RED tests for valid JSON and duplicate semantic keys including `"id"`/`"\u0069d"`, invalid UTF-8, malformed escapes, depth >32, trailing bytes, and >128 KiB. Implement a byte-bounded parser used on extracted Candidate JSON before `JSONDecoder`.

- [x] **Step 3: Build and test dynamic Structured Outputs Schema**

The schema uses `$defs/$ref` so each exact input enum is declared once. Every object has `additionalProperties:false`; every property is required. Candidate has no prose, arbitrary IDs, numeric arguments, or news fields. Empty goal/allocation/proposal sets force corresponding arrays to `maxItems:0`, not `enum:[]`.

Test:

- all template/scenario enums match Swift `CaseIterable` values;
- metric/allocation/goal/proposal enums equal the exact trusted input and contain no other value;
- total enum values remain below 1,000 and large enum string budgets remain bounded;
- schema drift fails when a DTO/template changes;
- nonempty `officialNewsItemIDs` causes request construction to fail closed.

- [x] **Step 4: Build exact request and privacy golden tests**

Generation body must contain exactly the approved state-bearing fields:

```json
{
  "model": "gpt-5.6-terra",
  "reasoning": {"effort": "medium"},
  "store": false,
  "stream": false,
  "background": false,
  "tools": [],
  "max_output_tokens": 4096,
  "instructions": "<versioned closed-template instructions>",
  "input": [{"role":"user","content":[{"type":"input_text","text":"<canonical safe JSON>"}]}],
  "text": {"format":{"type":"json_schema","name":"prism_advisor_candidate_v1","strict":true,"schema":{}}}
}
```

Reject fields for previous response, conversation, metadata, file/image, include, web/file/MCP tools, and nonempty news. Canonical input and complete request body each have a 64 KiB ceiling. Privacy fixtures must prove names, symbols, UUIDs, transactions, notes, sources, paths, account data, API Key, and normalized secret amounts are absent.

- [x] **Step 5: Implement Responses envelope and HTTP error handling**

Use `POST /v1/responses`, `Authorization: Bearer`, 90-second timeout, reject-all redirect, no automatic retry, and 128 KiB response limit. Accept a completed response containing zero or more reasoning items and exactly one completed assistant message with exactly one `output_text`. Reject refusal, incomplete/failed status, API error, tool/function/web/file items, duplicate messages/text, unknown output types, model mismatch outside the allowlist, oversized Candidate, and malformed Candidate.

Map 401/403/429/408/5xx and `HTTPClientError` to the stable enum without preserving raw response text. Require the response model ID to equal the fixed requested model in MVP v1, while recording both fields independently for audit.

Connection test is `GET /v1/models/gpt-5.6-terra`, empty body, no financial input, same Keychain and redirect rules; require 200 and exact model identity.

- [x] **Step 6: Verify, review, and commit**

Run all four new suites, Advisor domain suites, HTTP/Keychain regression, full tests, and `git diff --check`. Require spec then security/quality review. Commit `feat: add strict OpenAI advisor provider`.

### Task 5: Add a capacity-one encrypted latest-report store

**Files:**
- Create: `Sources/Prism/Domain/Advisor/StoredLatestAdvisorReport.swift`
- Create: `Sources/Prism/Stores/LatestAdvisorReportRepository.swift`
- Create: `Sources/Prism/Stores/EncryptedLatestAdvisorReportRepository.swift`
- Create: `Sources/Prism/Services/Security/AdvisorReportKeyProvider.swift`
- Create: `Tests/PrismTests/StoredLatestAdvisorReportTests.swift`
- Create: `Tests/PrismTests/EncryptedLatestAdvisorReportRepositoryTests.swift`
- Create: `Tests/PrismTests/AdvisorReportKeyProviderTests.swift`

- [x] **Step 1: Write RED recovery-envelope tests**

Use a typed record constructible only from a final report:

```swift
public struct StoredLatestAdvisorReport: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let sourceLedgerRevision: Int
    public let formulaVersion: String
    public let generatedAt: Date
    public let inputDigest: String
    public let rendererVersion: Int
    public let reportData: Data

    public init(report: AdvisorReport) throws
    public func restore(against input: AdvisorAnalysisInput) throws -> AdvisorReport
}

public struct AdvisorReportMetadata: Codable, Equatable, Sendable {
    public let sourceLedgerRevision: Int
    public let formulaVersion: String
    public let generatedAt: Date
    public let inputDigest: String
    public let rendererVersion: Int
}
```

Strictly validate keys, byte limits, dates, digests, revision, formula/renderer metadata, and consistency with the encoded report. `restore` must call `AdvisorReport.decode`; the record is not a new report trust root.

- [x] **Step 2: Define repository and key contracts**

```swift
public protocol LatestAdvisorReportRepository: Sendable {
    func load() async throws -> StoredLatestAdvisorReport?
    func save(_ report: AdvisorReport) async throws
    func clear() async throws
}

public protocol AdvisorReportKeyProvider: Sendable {
    func key() throws -> Data
}
```

Implement `FixedAdvisorReportKeyProvider` and `KeychainAdvisorReportKeyProvider`. Use `advisor-latest.enc`, `KeychainAdvisorReportKeyProvider.defaultService = "com.wadesheng.Prism.advisor-report-key"`, account `primary`, and development file `DevelopmentKeys/advisor-report.key`.

- [x] **Step 3: Implement and test authenticated capacity-one storage**

Follow existing hardened store properties: ChaChaPoly with schema/magic AAD, 0700 directory, 0600 regular file owned by current uid, reject symlinks/nonregular files, bounded ciphertext, advisory lock, unique temp file, fsync file + directory, atomic rename, cached ciphertext digest only after authenticated load, and idempotent clear.

Test empty load, encrypted roundtrip/exact restore, second save replaces first, wrong key/tamper/unknown schema, size limits, symlink/permissions/uid checks, writer failure retaining the prior report, and clear. Assert plaintext report text, input digest, model IDs, and other recognizable fields do not appear in the file.

- [x] **Step 4: Verify, review, and commit**

Run the three new suites plus existing encrypted repository/key suites, full tests, sanitizer-relevant focused tests, and `git diff --check`. Commit `feat: encrypt latest advisor report` after review.

### Task 6: Implement manual single-flight generation and restore service

**Files:**
- Create: `Sources/Prism/Services/Advisor/AdvisorAnalysisService.swift`
- Create: `Tests/PrismTests/AdvisorAnalysisServiceTests.swift`

- [x] **Step 1: Write RED success and exact-input tests**

The actor depends on provider, credential status, repository, pipeline/builders, clock, and current ledger reader:

```swift
public actor AdvisorAnalysisService {
    public init(
        provider: any AdvisorCandidateProviding,
        repository: any LatestAdvisorReportRepository,
        currentLedger: @escaping @MainActor @Sendable () -> LedgerSnapshot?,
        clock: any AppClock,
        timeZone: TimeZone
    )

    public func generate() async throws -> AdvisorReport
    public func restoreLatest() async throws -> AdvisorRestoreResult
    public func cancel() async
    public func shutdown() async
}

public enum AdvisorRestoreResult: Equatable, Sendable {
    case none
    case current(AdvisorReport)
    case stale(AdvisorReportMetadata)
}
```

Local artifacts always use the same reference time:

```swift
let report = try AnalysisPipeline().run(
    ledger: ledger,
    referenceDate: generatedAt,
    staleAfterDays: 30,
    evidence: .empty
)
let proposal = try? ActionPlanProposalBuilder(timeZone: timeZone)
    .build(ledger: ledger, referenceDate: generatedAt)
let input = try AdvisorInputBuilder().build(
    report: report,
    proposal: proposal,
    officialNewsItemIDs: [],
    generatedAt: generatedAt
)
```

Prove exact safe input reaches the Provider, Candidate is validated against it, caller constructs audit with both model IDs, final report saves once, and no raw Candidate/request/response is persisted.

- [x] **Step 2: Write RED concurrency/cancellation/race tests**

Cover concurrent generate calls merging into one provider request; explicit cancellation; Key deletion/shutdown cancellation; Provider refusal/invalid Candidate no save; ledger revision/digest change after Provider no finalize/save; change during save causes clear and stale error; save failure does not publish; configuration fingerprint change invalidates; no automatic retry.

- [x] **Step 3: Write RED restore tests**

`restoreLatest` reads only encrypted final data. Use stored `generatedAt` and current ledger with `.empty` evidence to rebuild report/proposal/input. Return `.current(report)`, `.stale(metadata)`, or `.none`; corrupt storage is an explicit error. A revision/formula/digest mismatch never displays old body as current.

Deleting only the OpenAI Key cancels generation but does not delete or hide a verified current/stale local report. Only complete local deletion clears both.

- [x] **Step 4: Implement actor and verify**

Use one retained `Task<AdvisorReport, Error>` with `defer` identity-safe clearing. Check `Task.checkCancellation()` before Keychain/network, after Provider, after validation, and after save. Rebuild the current input with the original `generatedAt` before finalize and again around persistence.

Run service, Provider, domain, store, and full tests; obtain two-stage review. Commit `feat: generate and restore cloud advisor report`.

### Task 7: Add observable controller and app runtime lifecycle

**Files:**
- Create: `Sources/Prism/Features/Analysis/AdvisorAnalysisController.swift`
- Modify: `Sources/Prism/App/AppBootstrap.swift`
- Modify: `Sources/Prism/App/PrismApp.swift`
- Modify: `Sources/Prism/Services/Privacy/CompleteLocalDataDeletionService.swift`
- Create: `Tests/PrismTests/AdvisorAnalysisControllerTests.swift`
- Modify: `Tests/PrismTests/AppBootstrapTests.swift`
- Modify: `Tests/PrismTests/CompleteLocalDataDeletionTests.swift`

- [x] **Step 1: Write RED controller-state tests**

Keep independent state so connection/generation errors never erase a report:

```swift
@MainActor @Observable
final class AdvisorAnalysisController {
    private(set) var keyStatus: AdvisorKeyStatus
    private(set) var connectionStatus: AdvisorConnectionStatus
    private(set) var generationStatus: AdvisorGenerationStatus
    private(set) var latestReport: AdvisorReport?
    private(set) var staleMetadata: AdvisorReportMetadata?

    func refreshKeyStatus() async
    func saveKey(_ draft: String) async
    func deleteKey() async
    func testConnection() async
    func generate() async
    func cancelGeneration() async
    func restoreLatest() async
    func shutdown() async
}

enum AdvisorKeyStatus: Equatable { case loading, configured, missing, locked, failed }
enum AdvisorConnectionStatus: Equatable { case idle, testing, succeeded, failed(AdvisorUserError) }
enum AdvisorGenerationStatus: Equatable { case idle, generating, failed(AdvisorUserError) }

enum AdvisorUserError: Equatable {
    case missingKey, invalidKey, permissionDenied, rateLimitedOrQuota
    case timeout, networkUnavailable, serviceUnavailable, refusal
    case incompleteResponse, invalidResponse, staleData, secureStorage, cancelled
}
```

Test all states, API Key never retained/exposed after save, delete cancels but preserves report, connection failure preserves report, generation failure preserves prior report, restore current/stale, and shutdown waits for cancellation.

- [x] **Step 2: Add AppBootstrap runtime**

Add `advisorReportURL`, development/formal key selection, `AdvisorRuntime`, and `makeAdvisorRuntime` overloads. `SharedAppContext` owns Controller and isolated failure/preparing state. Advisor initialization occurs after ledger load/onboarding but never auto-generates.

Store identity replacement, retry, app shutdown, and complete deletion call `await advisorController.shutdown()` before releasing runtime.

- [x] **Step 3: Extend complete deletion exactly**

Add `KeychainAdvisorReportKeyProvider.defaultService` and `KeychainOpenAIAdvisorCredentialStore.service` to `PrismKeychainServices.all`. Storage-root deletion already covers `advisor-latest.enc` and development key. Test the exact service set and prove no in-flight task recreates storage after deletion.

- [x] **Step 4: Verify, review, and commit**

Run Controller, Bootstrap, deletion, Keychain, repository, service, and full tests. Commit `feat: coordinate cloud advisor lifecycle` after review.

### Task 8: Build the settings and analysis MVP UI

**Files:**
- Create: `Sources/Prism/Features/Settings/CloudAdvisorSettingsView.swift`
- Create: `Sources/Prism/Features/Analysis/AdvisorAnalysisPresentation.swift`
- Create: `Sources/Prism/Features/Analysis/AdvisorAnalysisCard.swift`
- Create: `Sources/Prism/Features/Analysis/AdvisorReportView.swift`
- Modify: `Sources/Prism/Features/Analysis/AnalysisView.swift`
- Modify: `Sources/Prism/Views/SettingsView.swift`
- Modify: `Sources/Prism/Views/ContentView.swift`
- Modify: `Sources/Prism/App/PrismApp.swift`
- Create: `Tests/PrismTests/AdvisorAnalysisPresentationTests.swift`
- Modify: `Tests/PrismTests/SettingsTests.swift`

- [x] **Step 1: Write RED presentation tests**

Cover combined states with this priority:

1. current verified report;
2. generating with prior report retained;
3. stale metadata;
4. last generation/connection error;
5. ready;
6. missing key.

Map stable errors to concise Chinese copy without raw Provider text. Include disclosure that manual generation sends a deidentified aggregate to OpenAI, `store:false` does not override all platform retention policy, and cancellation may not prevent accepted API usage.

- [x] **Step 2: Build Cloud Advisor settings**

Create a dedicated Settings tab “云分析” containing `SecureField`, save/delete/test actions, fixed Provider/model, configured status, BYOK fee ownership, current-Mac report storage, and OpenAI data-policy link. Clear the draft immediately after save and never display the full stored Key.

- [x] **Step 3: Build Analysis card and report sections**

Insert the card after the deterministic analysis header. Render missing-key, ready, generating/cancel, success, stale, and error/retry states. Report sections are conclusion, support, counterevidence, advantages, risks, gaps, scenario, category plans, triggers, and review conditions.

Plan actions only open the existing `ActionPlanConfirmationView` when the current deterministic proposal contains the exact referenced task; otherwise disable with “数据已变化”. Never mutate ledger data from model output.

- [x] **Step 4: Wire navigation and lifecycle**

Pass the shared Controller through `ContentView` to `AnalysisView`; restore on Advisor runtime preparation. Use `SettingsLink` from the missing-key card. Do not schedule generation on launch, scene activation, timers, or app close.

- [x] **Step 5: Verify, review, and commit**

Run presentation, settings, analysis, controller, and full tests. Perform log-based arm64 app launch and interaction smoke tests; screenshots remain waived. Obtain spec then UI/code-quality review. Commit `feat: add cloud advisor MVP interface`.

### Task 9: Current product documentation and MVP release evidence

**Files:**
- Modify: `README.md`
- Modify: `docs/COMMERCIAL_ROADMAP.md`
- Modify: `docs/TESTING.md`
- Modify: `docs/legal/PRIVACY.md`
- Modify: `docs/legal/EULA.md`
- Modify: `docs/release/developer-id-runbook.md`
- Modify: `docs/release/phase-d-intelligence-gate.md`
- Create: `docs/release/evidence/2026-07-13-openai-advisor-mvp-log-smoke.md`
- Modify: `docs/compliance/intelligence-sources.md`
- Modify: `docs/superpowers/specs/2026-07-10-prism-personal-finance-design.md`
- Modify: `docs/superpowers/specs/2026-07-11-holdings-intelligence-daily-brief-design.md`
- Modify: `docs/superpowers/specs/2026-07-11-developer-id-distribution-design.md`
- Modify: `docs/superpowers/specs/2026-07-12-official-news-only-security-design.md`
- Modify: `docs/superpowers/specs/2026-07-12-local-financial-advisor-design.md`
- Modify: `docs/superpowers/plans/2026-07-11-first-run-onboarding.md`
- Modify: `docs/superpowers/plans/2026-07-11-holdings-intelligence-daily-brief.md`
- Modify: `docs/superpowers/plans/2026-07-11-developer-id-distribution.md`
- Modify: `docs/superpowers/plans/2026-07-12-official-news-only-security.md`
- Modify: `docs/superpowers/plans/2026-07-12-advisor-provider.md`

- [x] **Step 1: Update active product/privacy/legal copy**

State cloud-only manual OpenAI analysis, exact deidentified fields, BYOK billing, Keychain isolation, `store:false` boundary, current-Mac encrypted latest report, no automatic generation, no news joint analysis, and permanent excluded capabilities. Remove current claims of local AI/no-cloud fallback.

Do not rewrite historical design records. Add a visible superseded header that points to the approved cloud spec and this plan.

- [x] **Step 2: Record exact tests and residual gates**

Document focused counts, full Debug/Release, sanitizer results, performance gates, arm64-only package/signature, and log smoke result. Keep screenshots, full history/export, automatic generation, news joint analysis, Account/debt work, legal review, Developer ID/notarization, and commercial release as open gates.

- [x] **Step 3: Run final verification**

```bash
swift test
swift test -c release
swift test --sanitize=address
swift test --sanitize=thread
./script/run_performance_gates.sh
./script/package_release.sh --local
file dist/release/Prism.app/Contents/MacOS/Prism
lipo -archs dist/release/Prism.app/Contents/MacOS/Prism
codesign --verify --deep --strict --verbose=2 dist/release/Prism.app
git diff --check
```

Run residual scans over active code/docs for Ollama/local-model claims, raw API Key paths, `store:true`, automatic Advisor scheduling, Candidate prose fields, and unencrypted report storage.

- [x] **Step 4: Final independent review and commit**

Require product-scope, privacy/security, and code-quality reviews with zero Critical/Important findings. Commit `docs: record OpenAI advisor MVP evidence`.

The resulting build is a high-quality personal Beta MVP, not a commercial-release claim.
