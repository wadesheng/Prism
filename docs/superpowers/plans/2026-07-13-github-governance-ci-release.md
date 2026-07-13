# GitHub Governance, CI, and Release Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make remote `master` the canonical branch, add arm64 macOS CI, and provide a manual versioned workflow that creates a tag, an internal ad-hoc ZIP, and a GitHub Release.

**Architecture:** Keep CI and Release as separate least-privilege workflows. Extend the existing packaging script so all package names come from the canonical `Info.plist`, test workflow source shape with Swift Testing, then bootstrap remote `master`, merge the configuration through a PR, and verify one real `v0.1.0` internal release without claiming enforced branch protection.

**Tech Stack:** GitHub REST API and `gh` CLI, GitHub Actions, GitHub-hosted `macos-15` arm64 runners, SwiftPM/Swift Testing, Bash, `codesign`, `ditto`, `PlistBuddy`, Git.

---

## File map

- Create `.github/workflows/ci.yml`: PR and `master` arm64 Release test/build workflow plus post-push PR-association audit.
- Create `.github/workflows/release.yml`: manual, version-validated internal Release workflow with tag and ZIP creation.
- Create `.github/pull_request_template.md`: required scope and verification prompts.
- Create `CONTRIBUTING.md`: branch naming, PR-only convention, Free-plan limitation, CI and Release instructions.
- Create `Tests/PrismTests/GitHubAutomationArchitectureTests.swift`: executable source-shape contract for both workflows and repository governance documents.
- Modify `Tests/PrismTests/DistributionArchitectureTests.swift`: require dynamic package versions and a ZIP in local mode.
- Modify `script/package_release.sh`: derive the archive name from `Info.plist` and archive local packages.
- Modify `README.md`: document remote CI, internal Release artifacts, and the non-enforced PR-only convention.
- Modify `docs/TESTING.md`: record local and remote automation verification commands and evidence boundaries.

### Task 1: Specify dynamic local Release archives

**Files:**
- Modify: `Tests/PrismTests/DistributionArchitectureTests.swift`
- Modify: `script/package_release.sh`

- [ ] **Step 1: Add failing source contract assertions**

Extend `DistributionArchitectureTests.arm64Only()` after the existing architecture assertions:

```swift
#expect(package.contains("CFBundleShortVersionString"))
#expect(package.contains("CFBundleVersion"))
#expect(package.contains("Prism-$SHORT_VERSION-$BUILD_VERSION.zip"))
#expect(package.contains("archive_app"))
#expect(package.contains("Release archive: $ARCHIVE"))
#expect(!package.contains("Prism-0.1.0-1.zip"))
```

- [ ] **Step 2: Run the focused test and confirm it fails**

Run:

```bash
swift test --filter DistributionArchitectureTests.arm64Only
```

Expected: FAIL because local packaging still uses a fixed archive name and does not expose dynamic version reads.

- [ ] **Step 3: Read and validate the canonical bundle versions**

In `script/package_release.sh`, after required file validation and before `ARCHIVE` is assigned, add:

```bash
SHORT_VERSION="$(/usr/libexec/PlistBuddy \
  -c 'Print :CFBundleShortVersionString' "$INFO_PLIST" 2>/dev/null)" \
  || fail "Info.plist is missing CFBundleShortVersionString"
BUILD_VERSION="$(/usr/libexec/PlistBuddy \
  -c 'Print :CFBundleVersion' "$INFO_PLIST" 2>/dev/null)" \
  || fail "Info.plist is missing CFBundleVersion"
[[ "$SHORT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$ ]] \
  || fail "CFBundleShortVersionString is not a supported version"
[[ "$BUILD_VERSION" =~ ^[1-9][0-9]*$ ]] \
  || fail "CFBundleVersion must be a positive integer"
ARCHIVE="$RELEASE_DIR/Prism-$SHORT_VERSION-$BUILD_VERSION.zip"
```

Remove the fixed `Prism-0.1.0-1.zip` assignment. Call `archive_app` after either local or signed bundle verification so every successful mode creates a ZIP. Keep the second `archive_app` after notarization so the final ZIP contains the stapled ticket. Print `Release archive: $ARCHIVE` for every mode.

- [ ] **Step 4: Run the focused contract test**

Run:

```bash
swift test --filter DistributionArchitectureTests.arm64Only
```

Expected: PASS.

- [ ] **Step 5: Run the real local packaging path**

Run:

```bash
./script/package_release.sh --local
test -s dist/release/Prism-0.1.0-1.zip
ditto -x -k dist/release/Prism-0.1.0-1.zip /tmp/prism-release-plan-check
./script/verify_release_bundle.sh --local /tmp/prism-release-plan-check/Prism.app
```

Expected: all commands exit 0; verification reports `release bundle verification passed (--local)` and the binary contains only arm64.

- [ ] **Step 6: Commit the packaging change**

```bash
git add Tests/PrismTests/DistributionArchitectureTests.swift script/package_release.sh
git commit -m "build: archive versioned local releases"
```

### Task 2: Add the arm64 CI workflow

**Files:**
- Create: `.github/workflows/ci.yml`
- Create: `Tests/PrismTests/GitHubAutomationArchitectureTests.swift`

- [ ] **Step 1: Add a failing CI source-shape test**

Create `Tests/PrismTests/GitHubAutomationArchitectureTests.swift` with a shared repository-root helper and this first test:

```swift
import Foundation
import Testing

@Suite("GitHub automation architecture")
struct GitHubAutomationArchitectureTests {
    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    @Test("CI builds pull requests and master as arm64 with read-only permissions")
    func ciWorkflow() throws {
        let source = try String(
            contentsOf: root.appending(path: ".github/workflows/ci.yml"),
            encoding: .utf8
        )
        for required in [
            "pull_request:", "branches: [master]", "push:", "workflow_dispatch:",
            "contents: read", "pull-requests: read", "runs-on: macos-15",
            "swift test -c release", "swift build -c release --arch arm64",
            "lipo -archs", "refs/heads/master", "commits/$GITHUB_SHA/pulls",
            "9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0",
        ] {
            #expect(source.contains(required), "Missing CI contract: \(required)")
        }
        #expect(!source.contains("pull_request_target"))
        #expect(!source.contains("contents: write"))
    }
}
```

- [ ] **Step 2: Run the focused test and confirm it fails**

Run:

```bash
swift test --filter GitHubAutomationArchitectureTests.ciWorkflow
```

Expected: FAIL because `.github/workflows/ci.yml` does not exist.

- [ ] **Step 3: Create the least-privilege CI workflow**

Create `.github/workflows/ci.yml` with:

```yaml
name: CI

on:
  pull_request:
    branches: [master]
  push:
    branches: [master]
  workflow_dispatch:

permissions:
  contents: read

concurrency:
  group: ci-${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  build:
    name: arm64-release
    runs-on: macos-15
    timeout-minutes: 30
    steps:
      - name: Check out source
        uses: actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0 # v7.0.0
      - name: Record toolchain
        run: |
          set -euo pipefail
          swift --version
          sw_vers
          uname -m
      - name: Run Release tests
        run: swift test -c release
      - name: Build arm64 Release executable
        run: swift build -c release --arch arm64
      - name: Verify executable architecture
        run: |
          set -euo pipefail
          bin_path="$(swift build -c release --arch arm64 --show-bin-path)/Prism"
          test -x "$bin_path"
          file "$bin_path"
          test "$(lipo -archs "$bin_path")" = "arm64"

  master-governance-audit:
    name: master-pr-association
    if: github.event_name == 'push' && github.ref == 'refs/heads/master'
    runs-on: ubuntu-latest
    timeout-minutes: 5
    permissions:
      contents: read
      pull-requests: read
    steps:
      - name: Require an associated merged pull request by convention
        env:
          GH_TOKEN: ${{ github.token }}
        run: |
          set -euo pipefail
          count="$(gh api \
            -H 'Accept: application/vnd.github+json' \
            "/repos/$GITHUB_REPOSITORY/commits/$GITHUB_SHA/pulls" \
            --jq '[.[] | select(.base.ref == "master" and .merged_at != null)] | length')"
          if [[ "$count" -lt 1 ]]; then
            echo '::error::master was updated without an associated merged PR. Private GitHub Free cannot enforce PR-only protection.'
            exit 1
          fi
```

- [ ] **Step 4: Run the focused CI contract test**

Run:

```bash
swift test --filter GitHubAutomationArchitectureTests.ciWorkflow
```

Expected: PASS.

- [ ] **Step 5: Commit the CI workflow**

```bash
git add .github/workflows/ci.yml Tests/PrismTests/GitHubAutomationArchitectureTests.swift
git commit -m "ci: build and audit master updates"
```

### Task 3: Add the manual tag-and-Release workflow

**Files:**
- Create: `.github/workflows/release.yml`
- Modify: `Tests/PrismTests/GitHubAutomationArchitectureTests.swift`

- [ ] **Step 1: Add the failing Release workflow contract**

Add this test to `GitHubAutomationArchitectureTests`:

```swift
@Test("Release validates master version and publishes one internal arm64 artifact")
func releaseWorkflow() throws {
    let source = try String(
        contentsOf: root.appending(path: ".github/workflows/release.yml"),
        encoding: .utf8
    )
    for required in [
        "workflow_dispatch:", "version:", "release_notes:", "prerelease:",
        "contents: write", "runs-on: macos-15", "ref: master", "fetch-depth: 0",
        "CFBundleShortVersionString", "CFBundleVersion", "refs/tags/$TAG",
        "swift test -c release", "./script/package_release.sh --local",
        "043fb46d1a93c77aae656e7c1c64a875d1fc6a0", "if-no-files-found: error",
        "gh release create", "--target", "Prism-$VERSION-$BUILD_NUMBER.zip",
        "未经过 Developer ID 签名和 Apple notarization",
    ] {
        #expect(source.contains(required), "Missing Release contract: \(required)")
    }
    #expect(!source.contains("pull_request_target"))
    #expect(!source.contains("softprops/"))
}
```

- [ ] **Step 2: Run the focused test and confirm it fails**

Run:

```bash
swift test --filter GitHubAutomationArchitectureTests.releaseWorkflow
```

Expected: FAIL because `.github/workflows/release.yml` does not exist.

- [ ] **Step 3: Create the manual Release workflow**

Create `.github/workflows/release.yml` with a `workflow_dispatch` event containing required string input `version`, optional string input `release_notes`, and boolean input `prerelease`. Configure one `macos-15` job with `contents: write`, a 45-minute timeout, and checkout pinned to `actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0` using `ref: master` and `fetch-depth: 0`.

The metadata step must use strict Bash and write only validated values to `$GITHUB_OUTPUT`:

```bash
set -euo pipefail
VERSION="$INPUT_VERSION"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$ ]] \
  || { echo '::error::version must be a supported SemVer without a v prefix'; exit 1; }
PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Distribution/Info.plist)"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Distribution/Info.plist)"
[[ "$PLIST_VERSION" == "$VERSION" ]] \
  || { echo "::error::input version does not match Info.plist ($PLIST_VERSION)"; exit 1; }
[[ "$BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]] \
  || { echo '::error::CFBundleVersion must be a positive integer'; exit 1; }
TAG="v$VERSION"
set +e
git ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null 2>&1
tag_status=$?
set -e
[[ "$tag_status" -eq 2 ]] \
  || { echo '::error::tag exists or remote tag verification failed'; exit 1; }
set +e
release_check="$(gh api "/repos/$GITHUB_REPOSITORY/releases/tags/$TAG" 2>&1)"
release_status=$?
set -e
if [[ "$release_status" -eq 0 ]]; then
  echo '::error::release already exists'
  exit 1
fi
grep -Fq 'HTTP 404' <<<"$release_check" \
  || { echo '::error::unable to verify Release uniqueness'; exit 1; }
MASTER_SHA="$(git rev-parse HEAD)"
echo "version=$VERSION" >>"$GITHUB_OUTPUT"
echo "build_number=$BUILD_NUMBER" >>"$GITHUB_OUTPUT"
echo "tag=$TAG" >>"$GITHUB_OUTPUT"
echo "master_sha=$MASTER_SHA" >>"$GITHUB_OUTPUT"
echo "archive=dist/release/Prism-$VERSION-$BUILD_NUMBER.zip" >>"$GITHUB_OUTPUT"
```

Pass `INPUT_VERSION` and `GH_TOKEN` through the step `env` block. Follow with `swift test -c release`, `./script/package_release.sh --local`, a file-existence check, and a ZIP extraction into `$RUNNER_TEMP` followed by `verify_release_bundle.sh --local` and `lipo` checks.

Upload the ZIP before publishing with:

```yaml
- name: Upload verified internal artifact
  uses: actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0 # v7.0.1
  with:
    name: Prism-${{ steps.metadata.outputs.version }}-${{ steps.metadata.outputs.build_number }}-arm64-internal
    path: ${{ steps.metadata.outputs.archive }}
    if-no-files-found: error
    retention-days: 30
```

The final shell step must create the tag and Release at the tested master SHA with the archive attached. Use a temporary notes file when `release_notes` is non-empty, otherwise pass `--generate-notes`; pass `--prerelease` only when requested. Prefix either note path with this fixed warning:

```text
内部测试包：ad-hoc 签名，仅支持 Apple Silicon arm64；未经过 Developer ID 签名和 Apple notarization，不可作为公开商业发行包。
```

Create the Release with an array-based command ending in:

```bash
gh release create "$TAG" "$ARCHIVE" \
  --repo "$GITHUB_REPOSITORY" \
  --target "$MASTER_SHA" \
  --title "Prism $TAG" \
  "${notes_args[@]}" \
  "${prerelease_args[@]}"
```

- [ ] **Step 4: Run the focused Release contract test**

Run:

```bash
swift test --filter GitHubAutomationArchitectureTests.releaseWorkflow
```

Expected: PASS.

- [ ] **Step 5: Commit the Release workflow**

```bash
git add .github/workflows/release.yml Tests/PrismTests/GitHubAutomationArchitectureTests.swift
git commit -m "ci: publish versioned internal releases"
```

### Task 4: Document the branch and Release contract

**Files:**
- Create: `.github/pull_request_template.md`
- Create: `CONTRIBUTING.md`
- Modify: `README.md`
- Modify: `docs/TESTING.md`
- Modify: `Tests/PrismTests/GitHubAutomationArchitectureTests.swift`

- [ ] **Step 1: Add a failing governance documentation test**

Add a test that reads all four documents and asserts these exact concepts are present:

```swift
@Test("Repository documents state the PR convention and Free-plan enforcement boundary")
func governanceDocumentation() throws {
    let contributing = try String(
        contentsOf: root.appending(path: "CONTRIBUTING.md"), encoding: .utf8
    )
    let template = try String(
        contentsOf: root.appending(path: ".github/pull_request_template.md"),
        encoding: .utf8
    )
    let readme = try String(
        contentsOf: root.appending(path: "README.md"), encoding: .utf8
    )
    let testing = try String(
        contentsOf: root.appending(path: "docs/TESTING.md"), encoding: .utf8
    )
    #expect(contributing.contains("master"))
    #expect(contributing.contains("Pull Request"))
    #expect(contributing.contains("Private + GitHub Free"))
    #expect(contributing.contains("无法在服务端阻止直接 push"))
    #expect(template.contains("验证证据"))
    #expect(template.contains("隐私与数据边界"))
    #expect(readme.contains("arm64 内部测试包"))
    #expect(readme.contains("workflow_dispatch"))
    #expect(testing.contains("master-pr-association"))
    #expect(testing.contains("ad-hoc"))
}
```

- [ ] **Step 2: Run the focused test and confirm it fails**

Run:

```bash
swift test --filter GitHubAutomationArchitectureTests.governanceDocumentation
```

Expected: FAIL because the governance files and documentation sections are absent.

- [ ] **Step 3: Create contribution and PR guidance**

Write `CONTRIBUTING.md` with exact branch patterns, push commands, PR target `master`, squash-only merge policy, required CI evidence, Release workflow steps, and the statement that Private + GitHub Free cannot enforce PR-only server-side. State that direct pushes to feature and bugfix branches are allowed.

Write `.github/pull_request_template.md` with checkboxes for scope, tests, arm64 impact, privacy/data boundary, migration, and documentation. Do not imply that checking a box enforces branch protection.

- [ ] **Step 4: Update README and testing guidance**

Add a concise “GitHub CI 与内部 Release” section to `README.md` documenting PR CI, post-merge CI, manual `workflow_dispatch`, dynamic tag `v<version>`, and the arm64 internal ad-hoc ZIP boundary.

Add commands and expected remote job names to `docs/TESTING.md`: `arm64-release`, `master-pr-association`, package verification, and duplicate-version fail-closed behavior. Explicitly distinguish these gates from Developer ID/notarization.

- [ ] **Step 5: Run the documentation contract test**

Run:

```bash
swift test --filter GitHubAutomationArchitectureTests.governanceDocumentation
```

Expected: PASS.

- [ ] **Step 6: Commit governance documentation**

```bash
git add .github/pull_request_template.md CONTRIBUTING.md README.md docs/TESTING.md Tests/PrismTests/GitHubAutomationArchitectureTests.swift
git commit -m "docs: define GitHub contribution and release workflow"
```

### Task 5: Run local verification before remote mutation

**Files:**
- No source changes expected.

- [ ] **Step 1: Run formatting and placeholder checks**

Run:

```bash
git diff master...HEAD --check
rg -n 'T[B]D|T[O]DO|pull_request_target|softprops/' .github CONTRIBUTING.md README.md docs/TESTING.md
```

Expected: `git diff --check` exits 0. The `rg` command finds no placeholders, `pull_request_target`, or third-party Release Action references.

- [ ] **Step 2: Run focused architecture tests**

Run:

```bash
swift test --filter 'DistributionArchitectureTests|GitHubAutomationArchitectureTests'
```

Expected: all focused tests pass.

- [ ] **Step 3: Run the full test suite**

Run:

```bash
swift test
swift test -c release
```

Expected: both suites exit 0 with no failures.

- [ ] **Step 4: Rebuild and inspect the local artifact**

Run:

```bash
./script/package_release.sh --local
test "$(lipo -archs dist/release/Prism.app/Contents/MacOS/Prism)" = "arm64"
codesign --verify --deep --strict --verbose=2 dist/release/Prism.app
test -s dist/release/Prism-0.1.0-1.zip
```

Expected: all commands exit 0.

### Task 6: Bootstrap remote master safely

**Files:**
- Remote repository settings only.

- [ ] **Step 1: Re-read the remote state immediately before writes**

Run:

```bash
gh api repos/wadesheng/Prism --jq '{default_branch,visibility,private,permissions}'
gh api repos/wadesheng/Prism/branches --paginate --jq '.[].name'
git status --short
```

Expected: repository is private, account has admin, remote branch is `main`, and the local worktree is clean.

- [ ] **Step 2: Push the existing local master as the bootstrap branch**

Run:

```bash
git push origin master:master
```

Expected: remote `master` is created at local `master` without modifying the feature branch.

- [ ] **Step 3: Verify exact master identity**

Run:

```bash
test "$(git rev-parse master)" = "$(gh api repos/wadesheng/Prism/git/ref/heads/master --jq '.object.sha')"
```

Expected: exit 0.

- [ ] **Step 4: Switch the default branch and merge settings**

Run:

```bash
gh api --method PATCH repos/wadesheng/Prism \
  -f default_branch=master \
  -F allow_squash_merge=true \
  -F allow_merge_commit=false \
  -F allow_rebase_merge=false \
  -F delete_branch_on_merge=true
```

Expected: returned repository JSON reports `default_branch: master` and the requested merge settings.

- [ ] **Step 5: Prove main has no unique history before deletion**

Run:

```bash
git fetch origin main master
git merge-base --is-ancestor origin/main origin/master
```

Expected: exit 0. If it fails, stop and preserve `main`; do not continue to deletion.

- [ ] **Step 6: Delete obsolete remote main and verify default state**

Run:

```bash
git push origin --delete main
gh api repos/wadesheng/Prism --jq '.default_branch'
gh api repos/wadesheng/Prism/branches --paginate --jq '.[].name'
```

Expected: default is `master`; `main` is absent.

### Task 7: Deliver configuration through a Pull Request

**Files:**
- Remote branch and Pull Request state only.

- [ ] **Step 1: Push the configuration branch**

Run:

```bash
git push -u origin codex/github-governance-ci-release
```

Expected: branch is present on GitHub and direct feature-branch push succeeds.

- [ ] **Step 2: Open the Pull Request against master**

Run:

```bash
gh pr create \
  --base master \
  --head codex/github-governance-ci-release \
  --title "ci: configure repository governance and releases" \
  --body-file /tmp/prism-github-automation-pr.md
```

The body file must summarize CI, internal Release, Private + Free enforcement limits, and the local verification results.

Expected: GitHub returns a Pull Request URL.

- [ ] **Step 3: Wait for PR CI**

Run:

```bash
gh pr checks --watch --fail-fast
```

Expected: `arm64-release` passes. `master-pr-association` is skipped on the PR event.

- [ ] **Step 4: Squash merge and delete the feature branch**

Run:

```bash
gh pr merge --squash --delete-branch
```

Expected: PR state is `MERGED`, remote feature branch is removed, and `master` advances by one squash commit.

- [ ] **Step 5: Verify post-merge master CI**

Run:

```bash
run_id="$(gh run list --workflow ci.yml --branch master --event push --limit 1 --json databaseId --jq '.[0].databaseId')"
test -n "$run_id"
gh run watch "$run_id" --exit-status
```

Expected: the `push` run on `master` completes successfully; both `arm64-release` and `master-pr-association` pass.

### Task 8: Verify the first real internal Release

**Files:**
- Remote Actions, tag, Release, and artifact state only.

- [ ] **Step 1: Confirm version uniqueness before dispatch**

Run:

```bash
test -z "$(git ls-remote --tags origin refs/tags/v0.1.0)"
! gh release view v0.1.0 --repo wadesheng/Prism
```

Expected: tag and Release do not exist. If either exists, stop; never overwrite or move it.

- [ ] **Step 2: Dispatch the manual Release**

Run:

```bash
gh workflow run release.yml \
  --ref master \
  -f version=0.1.0 \
  -f prerelease=true \
  -f release_notes='Prism 0.1.0 Apple Silicon internal Beta.'
```

Expected: one Release workflow run is queued.

- [ ] **Step 3: Watch the exact Release run**

Capture the newest Release run database ID and watch it:

```bash
run_id="$(gh run list --workflow release.yml --branch master --limit 1 --json databaseId --jq '.[0].databaseId')"
test -n "$run_id"
gh run watch "$run_id" --exit-status
```

Expected: workflow exits 0 after tests, package verification, artifact upload, tag, and Release creation.

- [ ] **Step 4: Verify tag, Release metadata, and attachment**

Run:

```bash
gh release view v0.1.0 --repo wadesheng/Prism --json tagName,isPrerelease,targetCommitish,assets,url
test "$(gh api repos/wadesheng/Prism/git/ref/tags/v0.1.0 --jq '.object.sha')" = "$(gh api repos/wadesheng/Prism/commits/master --jq '.sha')"
```

Expected: `tagName` is `v0.1.0`, `isPrerelease` is true, one `Prism-0.1.0-1.zip` asset exists, and the tag points to the tested `master` commit.

- [ ] **Step 5: Prove duplicate releases fail closed**

Dispatch the same version a second time and watch its run as above.

Expected: the metadata validation step fails before package publication with `tag exists or remote tag verification failed` or `release already exists`; the original tag SHA and Release asset remain unchanged.

- [ ] **Step 6: Record final evidence**

Update `docs/TESTING.md` with the actual PR URL, workflow run URLs, tag SHA, Release URL, test counts, runner architecture, and the duplicate-version failure result. Do not include tokens, local financial data, API keys, request bodies, or local user paths.

- [ ] **Step 7: Deliver the evidence update through a docs PR**

Create `codex/github-automation-evidence`, commit only the evidence update, push it, open a PR to `master`, wait for CI, and squash merge it. Verify the resulting `master` CI succeeds.

### Task 9: Final repository audit

**Files:**
- No source changes expected.

- [ ] **Step 1: Verify repository settings and branches**

Run:

```bash
gh api repos/wadesheng/Prism --jq '{default_branch,private,allow_squash_merge,allow_merge_commit,allow_rebase_merge,delete_branch_on_merge}'
gh api repos/wadesheng/Prism/branches --paginate --jq '.[].name'
```

Expected: default is `master`, repository remains private, only squash is enabled, merged branches auto-delete, and no obsolete `main` remains.

- [ ] **Step 2: Reconfirm the Free-plan protection boundary**

Run:

```bash
gh api repos/wadesheng/Prism/branches/master/protection
```

Expected: HTTP 403 with the GitHub Pro/public-repository requirement. Record this as an accepted limitation, not a failed implementation.

- [ ] **Step 3: Verify clean local state and aligned master**

Run:

```bash
git switch master
git pull --ff-only origin master
git status --short
test "$(git rev-parse HEAD)" = "$(gh api repos/wadesheng/Prism/commits/master --jq '.sha')"
```

Expected: clean worktree and exact local/remote master identity.

- [ ] **Step 4: Report final outcome**

Report the default branch, PR and Release URLs, passing CI run URLs, tag and asset name, exact Free-plan limitation, and whether the initial internal Release was created. State explicitly that the ZIP is arm64 ad-hoc internal Beta and is not Developer ID/notarized.
