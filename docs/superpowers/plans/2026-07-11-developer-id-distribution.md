# Developer ID Distribution Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Produce a versioned, branded, Hardened Runtime macOS app bundle with deterministic local validation and parameterized Developer ID notarization.

**Architecture:** Keep SwiftPM as the build system and add a distribution-only layer under `Distribution/`. A single packaging script assembles the Release binary, static metadata, generated icon and minimal entitlements; a separate verifier fails closed for local versus distributable artifacts. Signing credentials remain external through a Keychain identity and `notarytool` profile.

**Tech Stack:** SwiftPM, Bash, SVG, `sips`, `iconutil`, `codesign`, `ditto`, `notarytool`, `stapler`, `spctl`, `plutil`.

---

### Task 1: Fail-closed release bundle verifier

**Files:**
- Create: `script/verify_release_bundle.sh`
- Create: `Distribution/Info.plist`
- Create: `Distribution/Prism.entitlements`

- [ ] **Step 1: Write the failing verifier**

Create an executable shell verifier that accepts `--local APP_PATH` or `--distribution APP_PATH`, checks the exact bundle ID `com.wadesheng.Prism`, version `0.1.0`, build `1`, macOS `15.0`, finance category, `Prism.icns`, executable permissions, Hardened Runtime, strict code signature, and forbidden entitlements. Distribution mode additionally requires a `Developer ID Application:` authority, a timestamp, a stapled ticket and Gatekeeper acceptance.

```bash
case "$MODE" in
  --local|--distribution) ;;
  *) fail "usage: $0 [--local|--distribution] APP_PATH" ;;
esac
assert_plist CFBundleIdentifier com.wadesheng.Prism
assert_plist CFBundleShortVersionString 0.1.0
assert_plist CFBundleVersion 1
assert_plist LSMinimumSystemVersion 15.0
assert_plist LSApplicationCategoryType public.app-category.finance
```

- [ ] **Step 2: Run the verifier against the current bundle**

Run: `./script/verify_release_bundle.sh --local dist/Prism.app`

Expected: FAIL because the current `Info.plist` has no version, category or icon and the signature lacks Hardened Runtime.

- [ ] **Step 3: Add canonical metadata and empty Developer ID entitlements**

`Distribution/Info.plist` must declare the exact values from the design and `CFBundleIconFile=Prism.icns`. `Distribution/Prism.entitlements` must contain an empty `<dict/>`; do not add App Sandbox, network, JIT, library-validation, automation, device or `get-task-allow` keys.

- [ ] **Step 4: Validate the static files**

Run: `plutil -lint Distribution/Info.plist Distribution/Prism.entitlements`

Expected: both files report `OK`.

### Task 2: Deterministic original app icon

**Files:**
- Create: `Distribution/Artwork/PrismAppIcon.svg`
- Create: `script/generate_app_icon.sh`
- Generate: `Distribution/Prism.icns`

- [ ] **Step 1: Add the original scalable mark**

Create a 1024×1024 SVG with a deep indigo rounded-square base, a centered multi-facet prism, a warm incoming ray and restrained cyan/violet outgoing rays. Keep all visible shapes at least 20 px wide at source size, use no text and do not use SF Symbols.

- [ ] **Step 2: Add the deterministic iconset generator**

The script must render these exact files through `sips` and compile them with `iconutil`:

```text
icon_16x16.png       16      icon_16x16@2x.png   32
icon_32x32.png       32      icon_32x32@2x.png   64
icon_128x128.png     128     icon_128x128@2x.png 256
icon_256x256.png     256     icon_256x256@2x.png 512
icon_512x512.png     512     icon_512x512@2x.png 1024
```

Use a temporary directory, remove it on exit, and atomically replace `Distribution/Prism.icns` only after `iconutil` succeeds.

- [ ] **Step 3: Generate and inspect the icon**

Run: `./script/generate_app_icon.sh`

Run: `sips -g pixelWidth -g pixelHeight Distribution/Prism.icns`

Expected: `pixelWidth: 1024`, `pixelHeight: 1024`; `iconutil -c iconset` must recover all ten PNG representations.

### Task 3: Reproducible local Release package

**Files:**
- Create: `script/package_release.sh`
- Modify: `script/build_and_run.sh`
- Modify: `README.md`

- [ ] **Step 1: Implement local packaging mode**

`./script/package_release.sh --local` must run `swift build -c release`, assemble `dist/release/Prism.app`, copy the static plist and icon, install the executable as mode `0755`, sign with identity `-` plus `--options runtime`, and call the local verifier.

```bash
swift build -c release
BUILD_BINARY="$(swift build -c release --show-bin-path)/Prism"
/usr/bin/codesign --force --sign - --options runtime \
  --entitlements "$ENTITLEMENTS" "$APP_BUNDLE"
"$VERIFY_SCRIPT" --local "$APP_BUNDLE"
```

Reject unknown arguments, missing tools, missing inputs and any artifact path outside `dist/release`. Do not use `--deep` while signing.

- [ ] **Step 2: Reuse the package from the run helper**

Keep existing debug modes unchanged. Add `--release` to `script/build_and_run.sh`; it calls `package_release.sh --local` and opens `dist/release/Prism.app` instead of rebuilding a debug bundle.

- [ ] **Step 3: Verify local bundle structure and launch**

Run: `./script/package_release.sh --local`

Run: `./script/verify_release_bundle.sh --local dist/release/Prism.app`

Run: `/usr/bin/open -n dist/release/Prism.app && pgrep -x Prism`

Expected: package and verifier exit 0; Prism remains running.

### Task 4: Developer ID signing, archive and notarization modes

**Files:**
- Modify: `script/package_release.sh`
- Create: `docs/release/developer-id-runbook.md`
- Create: `docs/legal/PRIVACY.md`
- Create: `docs/legal/EULA.md`

- [ ] **Step 1: Add signed packaging without stored credentials**

`--sign IDENTITY` must require the value to begin with `Developer ID Application:`, verify it appears in `security find-identity -p codesigning -v`, sign with `--options runtime --timestamp`, validate the authority and timestamp, then create `dist/release/Prism-0.1.0-1.zip` using `ditto -c -k --keepParent`.

- [ ] **Step 2: Add explicit notarization**

`--notarize IDENTITY KEYCHAIN_PROFILE` must perform signed packaging, submit the ZIP using `xcrun notarytool submit --keychain-profile "$KEYCHAIN_PROFILE" --wait`, staple and validate the app, recreate the ZIP so it contains the ticket, and run the distribution verifier. Empty values or ad-hoc identity must fail before network access.

- [ ] **Step 3: Document the operator workflow**

The runbook must show how to list identities, create a `notarytool` Keychain profile without exposing secrets, package, notarize, inspect logs, validate the ticket and test on a clean Mac. It must distinguish locally valid, signed but not notarized and distributable states.

- [ ] **Step 4: Add implementation-accurate legal drafts**

The privacy document must enumerate the three local encrypted stores, Keychain secrets, opt-in external sources, loopback-only Ollama and no cloud AI fallback. The EULA must state decision-support-only behavior, no fiduciary relationship, no specific-security recommendation or automated trading, user responsibility for source licenses, warranty limits, termination and governing-law review requirement. Both link support to `https://github.com/wadesheng/Prism/issues` and state that publisher legal review is required before release.

### Task 5: Commercial gate evidence and commit

**Files:**
- Modify: `docs/release/phase-d-intelligence-gate.md`
- Modify: `docs/COMMERCIAL_ROADMAP.md`
- Modify: `README.md`

- [ ] **Step 1: Run the full automated gate**

Run: `swift test`

Run: `swift build -c release`

Run: `./script/generate_app_icon.sh`

Run: `./script/package_release.sh --local`

Run: `./script/verify_release_bundle.sh --local dist/release/Prism.app`

Run: `git diff --check`

Expected: 583 or more tests pass, Release build succeeds, icon generation is reproducible, local package validation passes and diff check is silent.

- [ ] **Step 2: Record only proven evidence**

Check off version, icon, local Hardened Runtime, forbidden-entitlement and local bundle validation. Keep Developer ID identity, secure timestamp, notarization, stapling, Gatekeeper on a clean Mac, publisher legal approval and final privacy/support publication unchecked until directly observed.

- [ ] **Step 3: Request independent code review**

Review the complete diff against `docs/superpowers/specs/2026-07-11-developer-id-distribution-design.md`. Resolve all Critical and Important findings before committing.

- [ ] **Step 4: Commit the distribution foundation**

```bash
git add Distribution script README.md docs/legal docs/release docs/COMMERCIAL_ROADMAP.md docs/superpowers/plans/2026-07-11-developer-id-distribution.md
git commit -m "feat: add developer id distribution foundation"
```
