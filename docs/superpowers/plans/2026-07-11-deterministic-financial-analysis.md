# Deterministic Financial Analysis Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add versioned, reproducible financial-health, return, risk, goal, rebalancing and stress-test calculations that never depend on AI arithmetic.

**Architecture:** Keep every calculation in pure, Sendable domain services fed by immutable value inputs. Bind every published result to an `AnalysisSnapshot` containing the ledger revision, formula version, reporting currency, exchange-rate snapshot and reference date; UI presenters consume results but never recompute formulas.

**Tech Stack:** Swift 6.2, Foundation Decimal, Swift Testing, Swift Charts, SwiftUI, macOS 15+

---

### Task 1: Cash Flow, Financial Goals and Health Inputs

**Files:**
- Create: `Sources/Prism/Domain/Planning/CashFlowProfile.swift`
- Create: `Sources/Prism/Domain/Planning/FinancialGoal.swift`
- Create: `Sources/Prism/Domain/Analysis/FinancialHealthInput.swift`
- Test: `Tests/PrismTests/PlanningModelTests.swift`

- [x] **Step 1: Write failing validation and Codable tests for monthly income/expense, goal amount/date/priority and explicit reference dates**
- [x] **Step 2: Run `swift test --filter PlanningModelTests`; expect missing models**
- [x] **Step 3: Implement throwing, Codable models that reject negative money, currency mismatches, non-finite dates and invalid goal progress**
- [x] **Step 4: Run focused and full tests; expect pass**

### Task 2: Financial Health Engine

**Files:**
- Create: `Sources/Prism/Domain/Analysis/FinancialHealthEngine.swift`
- Test: `Tests/PrismTests/FinancialHealthEngineTests.swift`

- [x] **Step 1: Write failing tests for emergency-fund months, debt ratio, debt-service pressure, savings rate and unavailable denominators**
- [x] **Step 2: Run focused tests and verify missing engine failure**
- [x] **Step 3: Implement Decimal-only ratios with explicit `MetricValue.available/unavailable(reason:)`, formula identifiers and input references**
- [x] **Step 4: Run focused and full tests; expect pass**

### Task 3: Return and Risk Engines

**Files:**
- Create: `Sources/Prism/Domain/Analysis/ReturnEngine.swift`
- Create: `Sources/Prism/Domain/Analysis/RiskEngine.swift`
- Test: `Tests/PrismTests/ReturnEngineTests.swift`
- Test: `Tests/PrismTests/RiskEngineTests.swift`

- [x] **Step 1: Write failing golden tests for subperiod-linked TWR, dated-cash-flow XIRR, annualized volatility, maximum drawdown and HHI**
- [x] **Step 2: Verify missing engine failures**
- [x] **Step 3: Implement deterministic calculations with sorted inputs, duplicate-date policies, convergence bounds and explicit insufficient-data results**
- [x] **Step 4: Validate against independent fixture calculations and run full tests**

### Task 3A: Realized and Unrealized Profit/Loss

**Files:**
- Create: `Sources/Prism/Domain/Ledger/PositionTransaction.swift`
- Create: `Sources/Prism/Domain/Analysis/ProfitLossEngine.swift`
- Test: `Tests/PrismTests/ProfitLossEngineTests.swift`

- [ ] **Step 1: Write failing validation tests for manual buy/sell/fee transactions and golden tests for open cost, realized profit/loss and unrealized profit/loss**
- [ ] **Step 2: Define and version a deterministic analytics-only average-cost policy, explicitly separate it from tax accounting, and verify missing transaction history remains unavailable rather than fabricated**
- [ ] **Step 3: Implement same-currency Decimal calculations, stable transaction ordering, duplicate detection and self-validating Codable results**
- [ ] **Step 4: Validate partial sales, fees, oversells, zero positions, current valuations and randomized input order; run focused and full tests**

### Task 3B: Asset Risk Contribution

**Files:**
- Create: `Sources/Prism/Domain/Analysis/RiskContributionEngine.swift`
- Test: `Tests/PrismTests/RiskContributionEngineTests.swift`

- [ ] **Step 1: Write failing tests for aligned per-asset return series, covariance, marginal contribution and component contribution to portfolio volatility**
- [ ] **Step 2: Define a versioned alignment policy that rejects stale, mixed-frequency or insufficient observations and keeps non-trading assets outside daily security-risk calculations**
- [ ] **Step 3: Implement deterministic Decimal aggregation with Double limited to documented dimensionless matrix operations, explicit unavailable reasons and self-validating Codable results**
- [ ] **Step 4: Verify contributions reconcile to portfolio risk within tolerance, zero-volatility and singular-covariance cases remain explicit, and no output becomes a security recommendation**

### Task 4: Goals, Rebalancing and Stress Tests

**Files:**
- Create: `Sources/Prism/Domain/Planning/GoalProjectionEngine.swift`
- Create: `Sources/Prism/Domain/Planning/RebalancingEngine.swift`
- Create: `Sources/Prism/Domain/Analysis/StressTestEngine.swift`
- Test: `Tests/PrismTests/GoalProjectionTests.swift`
- Test: `Tests/PrismTests/RebalancingTests.swift`
- Test: `Tests/PrismTests/StressTestTests.swift`

- [ ] **Step 1: Write failing tests for goal gap/monthly contribution, target-range drift, category-only adjustment amounts and combined market/FX/income/expense shocks**
- [ ] **Step 2: Verify failures because engines are missing**
- [ ] **Step 3: Implement pure engines with no security-level recommendations and no implicit rates**
- [ ] **Step 4: Run focused and full tests; expect pass**

### Task 5: Versioned Analysis Snapshot and Report

**Files:**
- Create: `Sources/Prism/Domain/Analysis/AnalysisSnapshot.swift`
- Create: `Sources/Prism/Domain/Analysis/DeterministicAnalysisReport.swift`
- Create: `Sources/Prism/Services/Analysis/AnalysisPipeline.swift`
- Test: `Tests/PrismTests/AnalysisPipelineTests.swift`

- [ ] **Step 1: Write failing tests proving reports bind ledger revision, formula version, reference date, rates and deterministic outputs**
- [ ] **Step 2: Verify missing pipeline failure**
- [ ] **Step 3: Implement snapshot construction, quality gates and report generation; data gaps remain explicit rather than fabricated**
- [ ] **Step 4: Encode/decode a golden report and verify byte-stable sorted JSON fixtures**

### Task 6: Analysis and Goal UI

**Files:**
- Create: `Sources/Prism/Features/Analysis/AnalysisView.swift`
- Create: `Sources/Prism/Features/Analysis/HealthMetricView.swift`
- Create: `Sources/Prism/Features/Analysis/StressScenarioView.swift`
- Create: `Sources/Prism/Features/Plans/GoalsView.swift`
- Modify: `Sources/Prism/Views/ContentView.swift`
- Test: `Tests/PrismTests/AnalysisPresentationTests.swift`

- [ ] **Step 1: Write failing presenter tests for available/unavailable metrics, severity, explanations and deterministic chart order**
- [ ] **Step 2: Implement pure presentation models**
- [ ] **Step 3: Build native analysis sections for health, allocation risk, stress scenarios and goal gaps with honest empty/error states**
- [ ] **Step 4: Run tests, build and runtime UI verification**

### Task 7: Phase B Reliability Gate

**Files:**
- Create: `docs/ANALYSIS_FORMULAS.md`
- Modify: `docs/TESTING.md`

- [ ] **Step 1: Document every formula, unit, unavailable condition, observation window and rounding point**
- [ ] **Step 2: Run all golden, boundary, random-order and Codable tests**
- [ ] **Step 3: Benchmark 10,000 transactions and 5,000 valuations; record latency and memory**
- [ ] **Step 4: Run full tests, independent build, UI smoke test and `git diff --check`**
