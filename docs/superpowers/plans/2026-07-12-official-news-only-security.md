# Official-News-Only Security Boundary Implementation Plan

> **SUPERSEDED（仅限 Ollama 保留项与测试）。** 官方资讯 allowlist 工作仍有效；本地模型与 narrative 已移除，当前云端顾问不接收资讯。请以 [云端 MVP 计划](2026-07-12-openai-cloud-advisor-mvp.md) 和 [设计](../specs/2026-07-12-openai-cloud-advisor-mvp-design.md) 为准。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove arbitrary custom RSS/Atom inputs from Prism Beta and enforce an exact reviewed-source allowlist before DNS or HTTP work.

**Architecture:** `IntelligencePreferences` becomes the single official-source configuration model and performs an idempotent legacy preference cleanup. `RSSAtomNewsProvider` delegates immutable catalog comparison to `OfficialNewsSources` and rejects every non-catalog or mutated descriptor before network dependencies are invoked. Existing encrypted intelligence data remains schema-compatible and expires under current retention rules.

**Tech Stack:** Swift 6.3, SwiftUI, Observation, Foundation, Swift Testing, SwiftPM, CryptoKit-backed existing storage, macOS 15+

---

## File map

- `Sources/Prism/Features/Settings/IntelligencePreferences.swift`: official-source switches, Ollama settings, retention settings, and legacy custom-source preference deletion.
- `Sources/Prism/Features/Settings/IntelligenceSettingsView.swift`: official source, Ollama, retention, and cache UI only.
- `Sources/Prism/Services/Intelligence/OfficialNewsSources.swift`: reviewed catalog and exact immutable descriptor comparison.
- `Sources/Prism/Services/Intelligence/RSSAtomNewsProvider.swift`: fail-closed catalog authorization before DNS/HTTP.
- `Tests/PrismTests/IntelligenceSettingsTests.swift`: preference migration and official-only configuration tests.
- `Tests/PrismTests/RSSAtomNewsProviderTests.swift`: pre-network rejection tests for custom and forged sources.
- `Tests/PrismTests/DistributionArchitectureTests.swift`: production-source contract proving the custom-feed UI/API is absent.
- `docs/legal/PRIVACY.md`, `docs/legal/EULA.md`, `docs/compliance/intelligence-sources.md`, `docs/release/phase-d-intelligence-gate.md`, `docs/TESTING.md`: current product boundary and evidence.

### Task 1: Remove custom-source persistence and UI

**Files:**
- Modify: `Tests/PrismTests/IntelligenceSettingsTests.swift`
- Modify: `Tests/PrismTests/DistributionArchitectureTests.swift`
- Modify: `Sources/Prism/Features/Settings/IntelligencePreferences.swift`
- Modify: `Sources/Prism/Features/Settings/IntelligenceSettingsView.swift`

- [ ] **Step 1: Replace the custom-feed save test with a failing migration test**

Add a test that first stores a valid encoded user source under the legacy key, initializes preferences, and proves the key is removed and configured sources are catalog-only:

```swift
@Test("Legacy custom feeds are discarded and never enter configured sources")
@MainActor
func discardsLegacyCustomFeeds() throws {
    let fixture = try IntelligenceDefaultsFixture()
    defer { fixture.remove() }
    let source = try NewsSourceDescriptor(
        sourceID: "user.rss.legacy",
        displayName: "Legacy",
        feedURL: #require(URL(string: "https://example.com/feed.xml")),
        homepageURL: #require(URL(string: "https://example.com")),
        termsURL: #require(URL(string: "https://example.com/terms")),
        sourceKind: .userSupplied,
        languages: ["en"],
        licenseID: "LEGACY",
        permittedUse: .personalOnly,
        attributionText: "Legacy",
        minimumRefreshSeconds: 21_600,
        maximumEntriesPerResponse: 50,
        isEnabled: true
    )
    fixture.defaults.set(
        try JSONEncoder().encode([source]),
        forKey: IntelligencePreferences.StorageKey.customSources
    )

    let preferences = IntelligencePreferences(defaults: fixture.defaults)

    #expect(fixture.defaults.object(
        forKey: IntelligencePreferences.StorageKey.customSources
    ) == nil)
    #expect(preferences.configuredSources.allSatisfy {
        $0.sourceKind == .officialBuiltIn
    })
    #expect(Set(preferences.configuredSources.map(\.sourceID))
        == Set(OfficialNewsSources.all.map(\.sourceID)))
}
```

Extend `DistributionArchitectureTests` to read both production files and require absence of the removed entry points:

```swift
#expect(!preferencesSource.contains("makeCustomSource"))
#expect(!preferencesSource.contains("testAndAddCustomSource"))
#expect(!settingsSource.contains("自定义 RSS / Atom"))
#expect(!settingsSource.contains("测试并添加"))
```

- [ ] **Step 2: Run the focused tests and verify RED**

Run:

```bash
swift test --filter 'IntelligenceSettingsTests|DistributionArchitectureTests'
```

Expected: migration expectation fails because the legacy value is decoded and retained; architecture expectations fail because production APIs and UI still exist.

- [ ] **Step 3: Implement the minimal official-only preferences and UI**

In `IntelligencePreferences`:

```swift
enum StorageKey {
    static let enabledOfficialSourceIDs = "intelligence.enabledOfficialSourceIDs"
    static let customSources = "intelligence.customSources" // migration cleanup only
    // existing Ollama and retention keys remain unchanged
}

init(defaults: UserDefaults = .standard) {
    // existing official/Ollama/retention validation
    defaults.removeObject(forKey: StorageKey.customSources)
    // assign only existing official/Ollama/retention state
}

var configuredSources: [NewsSourceDescriptor] {
    OfficialNewsSources.all.map { source in
        Self.copy(
            source,
            enabled: source.permittedUse == .commercialDisplay
                && enabledOfficialSourceIDs.contains(source.sourceID)
        )
    }.sorted { $0.sourceID < $1.sourceID }
}
```

Remove `CryptoKit`, `IntelligencePreferencesError`, `customSources`, `makeCustomSource`, `testAndAddCustomSource`, `removeCustomSource`, and `persistCustomSources`. In `IntelligenceSettingsView`, remove the five custom-source `@State` properties, the `customSources` section call and view, `testAndAddCustomSource()`, and custom-source-specific error branches. Preserve official sources, Ollama, retention, cache clearing, status/error presentation, and `prepareRuntime()`.

- [ ] **Step 4: Run the focused tests and verify GREEN**

Run:

```bash
swift test --filter 'IntelligenceSettingsTests|DistributionArchitectureTests|SettingsTests'
```

Expected: all selected tests pass; legacy preference is absent and UI contract contains no custom-feed entry.

- [ ] **Step 5: Commit Task 1**

```bash
git add Sources/Prism/Features/Settings/IntelligencePreferences.swift \
  Sources/Prism/Features/Settings/IntelligenceSettingsView.swift \
  Tests/PrismTests/IntelligenceSettingsTests.swift \
  Tests/PrismTests/DistributionArchitectureTests.swift
git commit -m "feat: limit beta settings to reviewed news sources"
```

### Task 2: Reject non-catalog descriptors before network access

**Files:**
- Modify: `Tests/PrismTests/RSSAtomNewsProviderTests.swift`
- Modify: `Tests/PrismTests/OfficialNewsSourcesTests.swift`
- Modify: `Sources/Prism/Services/Intelligence/OfficialNewsSources.swift`
- Modify: `Sources/Prism/Services/Intelligence/RSSAtomNewsProvider.swift`

- [ ] **Step 1: Write failing catalog and pre-network rejection tests**

Add an exact-match catalog test:

```swift
@Test("Only an exact immutable reviewed descriptor is authorized")
func exactReviewedDescriptor() throws {
    let reviewed = try #require(OfficialNewsSources.all.first(
        where: { $0.permittedUse == .commercialDisplay }
    ))
    #expect(OfficialNewsSources.isExactReviewedSource(reviewed))
    let forged = try NewsSourceDescriptor(
        sourceID: reviewed.sourceID,
        displayName: reviewed.displayName,
        feedURL: #require(URL(string: "https://example.com/rebound.xml")),
        homepageURL: reviewed.homepageURL,
        termsURL: reviewed.termsURL,
        sourceKind: reviewed.sourceKind,
        languages: reviewed.languages,
        licenseID: reviewed.licenseID,
        permittedUse: reviewed.permittedUse,
        attributionText: reviewed.attributionText,
        minimumRefreshSeconds: reviewed.minimumRefreshSeconds,
        maximumEntriesPerResponse: reviewed.maximumEntriesPerResponse,
        isEnabled: true
    )
    #expect(!OfficialNewsSources.isExactReviewedSource(forged))
}
```

Replace the personal-feed success test with a table-driven rejection test. Change the shared successful `request()` fixture to use `OfficialNewsSources.secPress`, because invented “official” descriptors are no longer authorized. Inject the existing counting HTTP client plus this counting resolver, then assert both remain unused for a user source, a forged same-ID URL, a changed license, and a disabled reviewed source:

```swift
private actor CountingFeedHostResolver: FeedHostResolving {
    private(set) var callCount = 0
    func resolve(host: String) async throws -> [String] {
        callCount += 1
        return ["93.184.216.34"]
    }
}

await #expect(throws: NewsProviderError.licenseNotPermitted) {
    _ = try await provider.fetch(try request(source: source))
}
#expect(await resolver.callCount == 0)
#expect(await client.requestCount == 0)
```

Add `source: NewsSourceDescriptor = OfficialNewsSources.secPress` to the request helper and pass that value into `NewsProviderRequest`. Keep the existing conditional-state and date fixture behavior unchanged.

- [ ] **Step 2: Run tests and verify RED**

Run:

```bash
swift test --filter 'OfficialNewsSourcesTests|RSSAtomNewsProviderTests'
```

Expected: compile failure for missing `isExactReviewedSource`, and current provider accepts a valid personal-only source far enough to invoke DNS.

- [ ] **Step 3: Implement exact immutable comparison**

Add to `OfficialNewsSources`:

```swift
public static func isExactReviewedSource(_ candidate: NewsSourceDescriptor) -> Bool {
    all.contains { reviewed in
        reviewed.sourceID == candidate.sourceID
            && reviewed.displayName == candidate.displayName
            && reviewed.feedURL == candidate.feedURL
            && reviewed.homepageURL == candidate.homepageURL
            && reviewed.termsURL == candidate.termsURL
            && reviewed.sourceKind == candidate.sourceKind
            && reviewed.languages == candidate.languages
            && reviewed.licenseID == candidate.licenseID
            && reviewed.permittedUse == candidate.permittedUse
            && reviewed.attributionText == candidate.attributionText
            && reviewed.minimumRefreshSeconds == candidate.minimumRefreshSeconds
            && reviewed.maximumEntriesPerResponse == candidate.maximumEntriesPerResponse
    }
}
```

Replace the provider permission logic before URL validation/resolution:

```swift
guard request.source.isEnabled,
      request.source.permittedUse == .commercialDisplay,
      OfficialNewsSources.isExactReviewedSource(request.source) else {
    throw NewsProviderError.licenseNotPermitted
}
```

Do not weaken existing HTTPS, DNS, redirect, response-size, or parser checks.

- [ ] **Step 4: Run tests and verify GREEN**

Run:

```bash
swift test --filter 'OfficialNewsSourcesTests|RSSAtomNewsProviderTests|HoldingsIntelligenceServiceTests'
```

Expected: all selected tests pass; rejected descriptors produce zero resolver and HTTP calls.

- [ ] **Step 5: Commit Task 2**

```bash
git add Sources/Prism/Services/Intelligence/OfficialNewsSources.swift \
  Sources/Prism/Services/Intelligence/RSSAtomNewsProvider.swift \
  Tests/PrismTests/OfficialNewsSourcesTests.swift \
  Tests/PrismTests/RSSAtomNewsProviderTests.swift
git commit -m "fix: authorize only exact reviewed news sources"
```

### Task 3: Align current legal, compliance, and release documents

**Files:**
- Modify: `docs/legal/PRIVACY.md`
- Modify: `docs/legal/EULA.md`
- Modify: `docs/compliance/intelligence-sources.md`
- Modify: `docs/release/phase-d-intelligence-gate.md`
- Modify: `docs/TESTING.md`

- [ ] **Step 1: Write a failing documentation contract test**

Add to `DistributionArchitectureTests`:

```swift
for path in ["docs/legal/PRIVACY.md", "docs/legal/EULA.md"] {
    let text = try String(contentsOf: root.appending(path: path), encoding: .utf8)
    #expect(!text.contains("用户自定义"))
    #expect(!text.contains("自定义来源"))
}
let privacy = try String(
    contentsOf: root.appending(path: "docs/legal/PRIVACY.md"), encoding: .utf8
)
#expect(privacy.contains("仅连接审核目录中的官方资讯来源"))
let compliance = try String(
    contentsOf: root.appending(path: "docs/compliance/intelligence-sources.md"),
    encoding: .utf8
)
#expect(compliance.contains("任意自定义 RSS/Atom 已从 Beta 移除"))
```

- [ ] **Step 2: Run the contract test and verify RED**

Run:

```bash
swift test --filter DistributionArchitectureTests
```

Expected: failure because current privacy/EULA/compliance documents still promise custom sources.

- [ ] **Step 3: Update authoritative current documentation**

Make these exact semantic changes:

- Privacy: replace user-custom-source language with “Beta 仅连接审核目录中的官方资讯来源；不发现局域网来源，不抓取网页正文，不静默回退其他来源”。
- EULA: remove the user's responsibility for custom-source rights; retain responsibility for enabled third-party market/news/Ollama terms.
- Compliance: replace the custom-subscription section with an official-only Beta boundary and record that arbitrary custom feeds were removed after DNS rebinding review.
- Release gate: record exact-catalog pre-network rejection evidence but leave the independent security-review item unchecked until Task 4 completes.
- Testing: add focused commands and explain the legacy preference migration and zero-network rejection assertions.

- [ ] **Step 4: Run documentation contracts and diff validation**

Run:

```bash
swift test --filter DistributionArchitectureTests
git diff --check
rg -n 'makeCustomSource|testAndAddCustomSource|自定义 RSS / Atom' \
  Sources/Prism docs/legal
```

Expected: tests and diff check pass; `rg` returns no production or current legal matches. Compliance and historical design documents may retain explicit supersession context.

- [ ] **Step 5: Commit Task 3**

```bash
git add Tests/PrismTests/DistributionArchitectureTests.swift docs/legal/PRIVACY.md \
  docs/legal/EULA.md docs/compliance/intelligence-sources.md \
  docs/release/phase-d-intelligence-gate.md docs/TESTING.md
git commit -m "docs: document reviewed news source boundary"
```

### Task 4: Independent review and release verification

**Files:**
- Modify only if review or verification exposes a defect.

- [ ] **Step 1: Run focused security suites**

```bash
swift test --filter 'IntelligenceSettingsTests|OfficialNewsSourcesTests|RSSAtomNewsProviderTests|SecureFeedURLPolicyTests|EncryptedIntelligenceRepositoryTests|OllamaBriefProviderTests|DistributionArchitectureTests'
```

Expected: all selected tests pass, including zero DNS/HTTP calls for rejected descriptors.

- [ ] **Step 2: Run full Debug and Release suites**

```bash
swift test
swift test -c release
```

Expected: all tests pass with zero failures.

- [ ] **Step 3: Run dynamic safety and performance gates**

```bash
swift test --scratch-path .build-asan --sanitize address
swift test --scratch-path .build-tsan --sanitize thread
./script/run_performance_gates.sh
```

Expected: ASan and TSan report no findings; all five isolated Release performance processes pass their thresholds.

- [ ] **Step 4: Request an independent security re-review**

Review scope: exact catalog comparison, pre-network guard ordering, legacy preference cleanup, absence of custom-source production paths, no new network outlet, cache compatibility, and current documentation. Fix every Critical or Important finding with a failing regression test before continuing.

- [ ] **Step 5: Rebuild and verify the local arm64 package**

```bash
./script/package_release.sh --local
file dist/release/Prism.app/Contents/MacOS/Prism
lipo -archs dist/release/Prism.app/Contents/MacOS/Prism
codesign --verify --deep --strict dist/release/Prism.app
```

Expected: package verifier passes; binary is Mach-O arm64 only; strict code-sign verification succeeds.

- [ ] **Step 6: Record final evidence and commit**

Update exact test/suite counts and the re-review outcome in `docs/TESTING.md` and `docs/release/phase-d-intelligence-gate.md`; only now mark the independent security-review item complete. Then run:

```bash
git diff --check
git status --short
git add docs/TESTING.md docs/release/phase-d-intelligence-gate.md
git commit -m "docs: record official source security evidence"
```

Expected: documentation commit succeeds; final worktree is clean. Developer ID, notarization, clean-Mac and deferred screenshot gates remain explicitly open.
