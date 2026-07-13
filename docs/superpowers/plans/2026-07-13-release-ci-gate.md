# Release CI Gate Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make manual internal releases reuse the successful `master` CI result for the exact checked-out SHA, then run only release-specific tests before arm64 packaging and publication.

**Architecture:** Add a least-privilege `actions: read` gate to the existing Release job and fail closed unless the exact `master` push SHA has a completed successful `ci.yml` run. Replace the duplicate full-suite Release test invocation with two focused release-automation and distribution suites; keep packaging, archive verification, authenticated tag checks, and GitHub Release creation unchanged.

**Tech Stack:** GitHub Actions, GitHub REST API through `gh`, Bash 3.2-compatible shell, SwiftPM, Swift Testing, arm64 macOS runners.

---

## File map

- Modify `.github/workflows/release.yml`: add `actions: read`, require a successful exact-SHA `master` CI run, and run only release-specific test suites.
- Modify `Tests/PrismTests/GitHubAutomationArchitectureTests.swift`: lock permissions, CI-gate identity/status/order, focused test commands, authentication, and fail-closed mutations.
- Modify `docs/TESTING.md`: record the successful master CI, failed full-suite Release attempts, final Release run, tag, asset, ZIP verification, and duplicate-version result.
- Existing `docs/superpowers/specs/2026-07-13-release-ci-gate-design.md`: approved design; no implementation edits expected.

### Task 1: Specify the exact-SHA successful CI gate

**Files:**
- Modify: `Tests/PrismTests/GitHubAutomationArchitectureTests.swift`
- Modify: `.github/workflows/release.yml`

- [ ] **Step 1: Add failing permission and gate contracts**

Extend `releaseWorkflowViolations(in:)` so the Release job permissions must be exactly:

```swift
require(
    directMapping(at: ["jobs", "internal-release", "permissions"], in: lines)
        == ["actions": "read", "contents": "write"],
    "release permissions"
)
require(
    permissionMappings.filter { $0.values.contains("write") }
        == [["actions": "read", "contents": "write"]],
    "write scope"
)
```

Locate exactly one step named `Require successful master CI` below `jobs.internal-release.steps`. Require its direct environment mapping to be:

```swift
[
    "GH_TOKEN": "${{ github.token }}",
    "MASTER_SHA": "${{ steps.metadata.outputs.master_sha }}",
]
```

Require the step run block to contain all of these exact security properties:

```swift
let ciGateRequirements = [
    "/actions/workflows/ci.yml/runs?branch=master&event=push&status=success&head_sha=$MASTER_SHA&per_page=100",
    "--arg sha \"$MASTER_SHA\"",
    #".head_sha == $sha"#,
    #".head_branch == \"master\""#,
    #".event == \"push\""#,
    #".status == \"completed\""#,
    #".conclusion == \"success\""#,
    "unable to find a successful master CI run for the exact release SHA",
    "printf 'ci_run_id=%s\\n'",
    "printf 'ci_run_url=%s\\n'",
]
```

Add mutations that remove `actions: read`, replace `$MASTER_SHA` with another SHA, accept `pull_request`, accept `in_progress`, accept `failure`, remove `GH_TOKEN`, or move the gate after the package step. Every mutation must first assert that its fixture changed the source and then produce at least one violation.

- [ ] **Step 2: Run the focused test and confirm RED**

Run:

```bash
swift test -c release --filter GitHubAutomationArchitectureTests.releaseWorkflow --no-parallel
```

Expected: FAIL because the current workflow has only `contents: write` and no successful-CI gate step.

- [ ] **Step 3: Add the minimal authenticated CI gate**

In `.github/workflows/release.yml`, change job permissions to:

```yaml
    permissions:
      actions: read
      contents: write
```

After `Validate release metadata and availability` and before any test or package step, add:

```yaml
      - name: Require successful master CI
        id: ci-gate
        env:
          GH_TOKEN: ${{ github.token }}
          MASTER_SHA: ${{ steps.metadata.outputs.master_sha }}
        run: |
          set -euo pipefail
          CI_RESPONSE="$(mktemp "$RUNNER_TEMP/prism-ci-runs.XXXXXX")"
          gh api \
            "/repos/$GITHUB_REPOSITORY/actions/workflows/ci.yml/runs?branch=master&event=push&status=success&head_sha=$MASTER_SHA&per_page=100" \
            >"$CI_RESPONSE"
          CI_RUN_RECORD="$(jq -r --arg sha "$MASTER_SHA" '
            [.workflow_runs[]
              | select(
                  .head_sha == $sha
                  and .head_branch == "master"
                  and .event == "push"
                  and .status == "completed"
                  and .conclusion == "success"
                )]
            | sort_by(.created_at)
            | last
            | if . == null then empty else [.id, .head_sha, .html_url] | @tsv end
          ' "$CI_RESPONSE")"
          if [[ -z "$CI_RUN_RECORD" ]]; then
            echo "::error::unable to find a successful master CI run for the exact release SHA"
            exit 1
          fi
          IFS=$'\t' read -r CI_RUN_ID CI_HEAD_SHA CI_RUN_URL <<< "$CI_RUN_RECORD"
          if [[ ! "$CI_RUN_ID" =~ ^[1-9][0-9]*$ || "$CI_HEAD_SHA" != "$MASTER_SHA" || "$CI_RUN_URL" != https://github.com/* ]]; then
            echo "::error::successful CI run metadata is malformed or mismatched"
            exit 1
          fi
          {
            printf 'ci_run_id=%s\n' "$CI_RUN_ID"
            printf 'ci_run_url=%s\n' "$CI_RUN_URL"
          } >> "$GITHUB_OUTPUT"
```

- [ ] **Step 4: Run the focused gate contract**

Run:

```bash
swift test -c release --filter GitHubAutomationArchitectureTests.releaseWorkflow --no-parallel
```

Expected: PASS with one selected test and zero issues.

- [ ] **Step 5: Commit the gate**

```bash
git add .github/workflows/release.yml Tests/PrismTests/GitHubAutomationArchitectureTests.swift
git commit -m "ci: require successful master CI before release"
```

### Task 2: Replace duplicate full-suite Release tests with focused verification

**Files:**
- Modify: `Tests/PrismTests/GitHubAutomationArchitectureTests.swift`
- Modify: `.github/workflows/release.yml`

- [ ] **Step 1: Add a failing exact-command contract**

Update the existing Release serialization test and `releaseWorkflowViolations(in:)` so the unique step is named `Run release-specific tests` and its complete command list is exactly:

```swift
[
    "set -euo pipefail",
    "swift test -c release --filter GitHubAutomationArchitectureTests --no-parallel",
    "swift test -c release --filter DistributionArchitectureTests --no-parallel",
]
```

Assert that the Release workflow contains no unfiltered command matching exactly `swift test -c release` or `swift test -c release --no-parallel`. Add mutations that remove either filter, substitute a product test suite, add a third Swift test command, or move the focused step before `Require successful master CI`; all must be rejected.

- [ ] **Step 2: Run the focused contract and confirm RED**

Run:

```bash
swift test -c release --filter GitHubAutomationArchitectureTests.releaseTestCommand --no-parallel
```

Expected: FAIL because the current Release workflow still runs the unfiltered full suite.

- [ ] **Step 3: Implement the focused Release test step**

Replace the current Release test step with:

```yaml
      - name: Run release-specific tests
        run: |
          set -euo pipefail
          swift test -c release --filter GitHubAutomationArchitectureTests --no-parallel
          swift test -c release --filter DistributionArchitectureTests --no-parallel
```

Do not change `ci.yml`; its `master` job continues to run the complete serialized suite.

- [ ] **Step 4: Run focused and complete local verification**

Run:

```bash
swift test -c release --filter GitHubAutomationArchitectureTests --no-parallel
swift test -c release --filter DistributionArchitectureTests --no-parallel
swift test -c release --no-parallel
```

Expected: both focused suites pass; the complete suite passes with 108 suites and zero issues.

- [ ] **Step 5: Validate workflow source and shell syntax**

Run the repository's existing YAML/run-block parser checks, then extract every active `run: |` block from both workflows and validate each with `/bin/bash -n`. Run:

```bash
git diff --check
```

Expected: both workflows parse, every run block passes Bash syntax, and `git diff --check` exits 0.

- [ ] **Step 6: Commit the focused verification**

```bash
git add .github/workflows/release.yml Tests/PrismTests/GitHubAutomationArchitectureTests.swift
git commit -m "ci: reuse master tests for internal releases"
```

### Task 3: Deliver the gate through a Pull Request

**Files:**
- Remote branch and Pull Request state only.

- [ ] **Step 1: Push the feature branch without force**

```bash
git push -u origin codex/release-ci-gate
```

Expected: direct feature-branch push succeeds.

- [ ] **Step 2: Create a ready Pull Request**

Create a PR from `codex/release-ci-gate` to `master`. The body must include:

- the repeated SQLite runner failure and absence of any `v0.1.0` residual state;
- the exact-SHA successful CI gate;
- `actions: read` as the only new permission;
- focused Release tests and unchanged full `master` CI;
- local complete-suite and workflow syntax evidence.

- [ ] **Step 3: Squash merge and delete the remote branch**

The user has explicitly allowed remote build completion to be skipped when difficult to verify. Confirm that GitHub created the PR CI run, but do not block on its completion. Squash merge through the PR and delete the remote feature branch.

- [ ] **Step 4: Verify merge identity and master CI trigger**

Confirm the PR state is `MERGED`, only `master` remains remotely, the merge commit is associated with the PR, and a `push` CI run exists with the exact merge SHA. Do not report a pending run as successful.

### Task 4: Verify the real internal Release and record evidence

**Files:**
- Modify: `docs/TESTING.md`
- Remote Actions, tag, Release, and artifact state.

- [ ] **Step 1: Wait for the exact master CI gate or use an already successful exact-SHA run**

The Release workflow must have a completed successful `ci.yml` push run for its checked-out master SHA. If the new merge CI is pending, wait only until it succeeds; if remote validation remains impractical, do not publish from a different SHA and report the block.

- [ ] **Step 2: Reconfirm version uniqueness and dispatch**

Confirm `refs/tags/v0.1.0` and Release `v0.1.0` remain absent. Dispatch:

```bash
gh workflow run release.yml \
  --ref master \
  -f version=0.1.0 \
  -f prerelease=true \
  -f release_notes='Prism 0.1.0 Apple Silicon internal Beta.'
```

- [ ] **Step 3: Verify successful publication**

Require the Release run to pass the exact-SHA CI gate, both focused suites, packaging, archive verification, artifact upload, and publication. Verify:

- tag `v0.1.0` points to the tested master SHA;
- Release is `draft=false`, `prerelease=true`;
- asset is exactly `Prism-0.1.0-1.zip`;
- the run records the successful gate CI URL.

- [ ] **Step 4: Download and inspect the Release asset**

Download to `/tmp`, not the repository. Require one `Prism.app`, no AppleDouble entries, no symlink/path traversal, thin arm64 executable, strict valid ad-hoc signature, Hardened Runtime, and successful `verify_release_bundle.sh --local`.

- [ ] **Step 5: Prove duplicate versions fail closed**

Record the original tag SHA, Release ID, asset ID, size, and digest. Dispatch `0.1.0` once more. Expected: metadata validation fails before the CI gate and packaging because the tag or Release already exists. Reconfirm every original identifier and digest is unchanged.

- [ ] **Step 6: Record evidence in `docs/TESTING.md`**

Add the PR URLs, successful master CI and Release run URLs, the two failed pre-gate Release attempts, tested/tag SHA, Release URL, asset name/digest, ZIP checks, and duplicate-version result. State that the asset is arm64 ad-hoc internal Beta, not Developer ID signed or notarized. Do not include tokens, local usernames, financial data, API request bodies, or user paths.

- [ ] **Step 7: Deliver evidence through a docs PR**

Create `codex/release-ci-gate-evidence` from updated master, commit only `docs/TESTING.md`, push, open a PR to `master`, and squash merge it. Confirm a master CI run is triggered; under the user's instruction, its completion is not a blocker for the evidence-only merge.

### Task 5: Final audit

**Files:**
- No source changes expected.

- [ ] **Step 1: Verify repository governance**

Confirm default branch `master`, private repository, squash-only merge, automatic branch deletion, no obsolete `main`, and no remote feature branches.

- [ ] **Step 2: Verify local/remote identity**

Fast-forward local `master`, require clean status, and require local HEAD, `origin/master`, and GitHub master API SHA to match exactly.

- [ ] **Step 3: Verify release identity**

Confirm `v0.1.0`, Release metadata, asset identity, exact master SHA, successful Release workflow, successful CI gate run, and duplicate fail-closed run.

- [ ] **Step 4: Run final implementation review**

Review the complete GitHub automation implementation and evidence for Critical, Important, and Minor issues. Resolve all Critical and Important findings before completion.
