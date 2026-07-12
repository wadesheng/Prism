# Local Advisor Contract and Safe Input Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a versioned local-advisor report contract and an explicit allowlist projection from deterministic analysis that cannot encode asset-level or other sensitive ledger fields.

**Architecture:** New Advisor domain values accept only stable ASCII IDs, bounded display-safe values, category aggregates, verified proposal references, and official-news fingerprints. `AdvisorInputBuilder` manually maps allowed fields from `DeterministicAnalysisReport`; it never encodes or stores that report, `AnalysisSnapshot`, `PortfolioAnalysisInput`, or stress canonical input.

**Tech Stack:** Swift 6.2, Foundation Codable, CryptoKit SHA-256, Swift Testing.

---

### Task 1: Bounded advisor input primitives

**Files:**
- Create: `Sources/Prism/Domain/Advisor/AdvisorAnalysisInput.swift`
- Create: `Tests/PrismTests/AdvisorAnalysisInputTests.swift`

- [ ] **Step 1: Write failing validation and canonicalization tests**

Cover stable ASCII IDs (1–128 bytes), bounded values (1–128 UTF-8 bytes), unique IDs, maximum 200 metrics, at most one allocation per `AssetCategory`, at most 100 goal facts, 20 official-news SHA-256 IDs, 24 proposal tasks, sorted canonical arrays, confidence in `0...0.8`, valid business date, nonnegative ledger revision, and Codable revalidation. Test duplicate IDs, unknown versions, oversized collections, invalid confidence, non-SHA news IDs, non-finite dates, and tampered canonical ordering.

- [ ] **Step 2: Verify RED**

Run: `swift test --filter AdvisorAnalysisInputTests`

Expected: compile failure because Advisor types do not exist.

- [ ] **Step 3: Implement validated value types**

Create version-one types with public immutable fields and validating `init(from:)`:

```swift
public enum AdvisorMetricUnit: String, Codable, Sendable {
    case money, ratio, months, count, days, text
}

public struct AdvisorMetric: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let value: String
    public let unit: AdvisorMetricUnit
}

public struct AdvisorAllocationFact: Codable, Equatable, Sendable {
    public let category: AssetCategory
    public let currentWeight: String
    public let minimumWeight: String?
    public let targetWeight: String?
    public let maximumWeight: String?
    public let status: String
    public let adjustmentToBoundary: String?
    public let adjustmentToTarget: String?
}

public struct AdvisorGoalFact: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: GoalKind
    public let priority: GoalPriority
    public let targetDate: FinancialDate
    public let fundingGap: String?
    public let suggestedMonthlyContribution: String?
    public let planStatus: String
}

public struct AdvisorProposalTaskReference: Codable, Equatable, Sendable {
    public let id: String
    public let category: AssetCategory
    public let priority: ActionPlanPriority
}

public struct AdvisorProposalReference: Codable, Equatable, Sendable {
    public let fingerprint: String
    public let sourceLedgerRevision: Int
    public let formulaVersion: String
    public let tasks: [AdvisorProposalTaskReference]
}
```

`AdvisorAnalysisInput` contains schemaVersion, sourceLedgerRevision, formulaVersion, reportingCurrency, generatedAt, metrics, allocations, goals, data-gap IDs, optional proposal, officialNewsItemIDs, maximumAllowedConfidence, sentFieldNames, and canonicalDigest. The initializer must calculate rather than accept `schemaVersion`, `sentFieldNames`, or digest; decoding recalculates and compares all derived fields. Use sorted-key JSON with millisecond dates and SHA-256. Compute the digest over a private canonical payload that excludes `canonicalDigest` itself, so construction is non-recursive and reproducible.

- [ ] **Step 4: Verify and commit**

Run focused tests and `git diff --check`; commit `feat: define bounded advisor input`.

### Task 2: Versioned advisor report contract

**Files:**
- Create: `Sources/Prism/Domain/Advisor/AdvisorReport.swift`
- Create: `Tests/PrismTests/AdvisorReportDomainTests.swift`

- [ ] **Step 1: Write failing domain tests**

Test a version-one report containing conclusion, cited support/counterevidence, advantages, risks, gaps, scenarios, proposal-bound category plans, triggers, review conditions, confidence, provider/model/prompt metadata, input digest, generated time, and validation status. Every statement must cite at least one metric or official-news ID; plan entries must cite one proposal task ID. Cover unknown/duplicate references, empty citations, duplicate IDs, excessive entries/text, confidence above input ceiling, invalid provider/model, unknown schema, tampered canonical ordering, and Codable revalidation.

- [ ] **Step 2: Verify RED, then implement immutable validated types**

Use separate bounded types `AdvisorCitedStatement`, `AdvisorScenarioInterpretation`, `AdvisorPlanInterpretation`, `AdvisorAuditMetadata`, and `AdvisorEvidenceCatalog`. The evidence catalog is copied from the safe input and contains only sorted allowed metric IDs, official-news IDs, proposal-task IDs, the input digest, and confidence ceiling. Report construction validates every reference against that catalog; decoding revalidates the catalog and all references without needing the original sensitive report. No initializer permits unvalidated free-form plan IDs. Maximums: 20 entries per section, 4,096 UTF-8 bytes per statement, 120 reports in future history.

- [ ] **Step 3: Verify and commit**

Run `swift test --filter AdvisorReportDomainTests`; commit `feat: define validated advisor report`.

### Task 3: Explicit safe input projection

**Files:**
- Create: `Sources/Prism/Services/Advisor/AdvisorInputBuilder.swift`
- Create: `Tests/PrismTests/AdvisorInputBuilderTests.swift`

- [ ] **Step 1: Build a task-local deterministic fixture and failing tests**

Create a complete report with fixed assets, liabilities, valuations, transaction evidence, target, risk evidence, stress evidence, allocation policy, and optional `ActionPlanProposal`. Seed unmistakable secrets in asset names, security symbols, valuation source/note, liability name, goal name, UUID strings, and exchange-rate source.

Assert the builder projects stable aggregate IDs for balance, cash flow, health, returns, aggregate risk, concentration, allocations, anonymized goals, aggregate stress, quality counts, and data gaps. Assert proposal mapping excludes `allocationPolicyID` and binds only fingerprint/revision/formula/category/priority.

Encode canonical input and assert none of the seeded secrets or forbidden field names (`portfolioInput`, `canonicalInput`, `entityID`, `instrumentIdentifier`, `orderedTransactions`, `allocationPolicyID`) appear.

- [ ] **Step 2: Verify RED**

Run: `swift test --filter AdvisorInputBuilderTests`

Expected: compile failure because builder does not exist.

- [ ] **Step 3: Implement allowlist-only builder**

```swift
public struct AdvisorInputBuilder: Sendable {
    public func build(
        report: DeterministicAnalysisReport,
        proposal: ActionPlanProposal?,
        officialNewsItemIDs: [String],
        generatedAt: Date
    ) throws -> AdvisorAnalysisInput
}
```

Map only fields listed in the approved design and mapping audit. Format Decimal and Money using POSIX, nonlocalized canonical strings; never use Mirror, generic report encoding, JSON removal, or reflection. Goal IDs use `goal:<kind>:<ordinal>` after deterministic local sorting; UUID may break an otherwise exact local tie but must never be encoded. Allocation IDs use `allocation:<rawValue>`. Proposal task IDs use `proposal:<fingerprint>:<category>`.

Confidence is the minimum of completeness, freshness, and consistency ceilings: report complete/partial/degraded = 0.8/0.6/0.35; stale valuation caps freshness at 0.5 and critical missing valuation/FX at 0.35; optional gaps cap consistency at 0.6 and critical calculation/stress gaps at 0.5.

- [ ] **Step 4: Verify all availability branches**

Add tests for complete, partial, degraded, stale, missing optional evidence, no proposal, invalid proposal revision/formula, empty official news, and canonical input stability under equivalent source ordering.

- [ ] **Step 5: Run focused/full tests and commit**

Commit `feat: build privacy-safe advisor input`.

### Task 4: Security evidence, documentation, and independent review

**Files:**
- Modify: `README.md`
- Modify: `docs/TESTING.md`
- Modify: `docs/release/phase-d-intelligence-gate.md`

- [ ] Record the exact safe-field allowlist, forbidden-field negative tests, digest stability, confidence formula, and focused/full test counts. State that this batch does not yet call a model or expose Advisor UI.
- [ ] Run focused tests, full Debug and Release tests, `git diff --check`, and the relevant performance gate.
- [ ] For each task require specification review before code-quality review. Final review must inspect canonical JSON directly and report zero Critical or Important findings before the Provider plan begins.
