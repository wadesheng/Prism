# Account、顾问报告历史、资讯联合分析与每日自动分析

> **Status:** Ready for agent

## Problem Statement

Prism 当前已经能记录 Asset、生成本地确定性分析和 Daily Brief，并由用户手动请求一份只保留最近结果的云端顾问报告，但用户无法表达 Asset 存放在哪个财务 Account，也无法可靠记录两个 Account 之间的现金 Transfer。顾问能力没有完整历史、备份和可读导出，不能把经过许可的官方资讯事实与匿名资产敞口联合分析，也不能在用户持续授权后每天自动运行。

这些缺口使多银行、多证券账户用户难以理解账户分布、机构集中度和 Cash Above Target，也使顾问报告无法形成长期、可迁移、可审计的个人历史。用户需要这些能力，但不能以银行/券商直连、金融账号采集、逐项持仓上传、无界存储、隐式 API 费用或提示注入风险为代价。

## Solution

在 Asset 之上增加可选的 Account 和可复用 Institution，并增加不可变、可作废的账户间现金 Transfer。账户总额从下属 Asset 派生，本地确定性引擎计算 Account Concentration、Account Distribution、Cash Above Target 和 Possible Duplicate Accounts；云端只接收闭合的匿名聚合证据。

把当前容量 1 的顾问报告存储升级为独立加密的 Advisor Report History，完整保存最多 5,000 份已验证报告，支持本地搜索、备份、恢复、永久删除，以及 Markdown、离线 HTML 和版本化 JSON 导出。报告长期保存本地名称快照和被引用资讯的最小证据快照，但不保存原始 HTTP 请求、响应或未验证候选。

联合分析复用当天 Daily Brief 的最多 20 条事实，并增加独立、fail-closed 的 Cloud-Eligible News 许可门禁。资讯只以最小字段进入现有严格 Structured Outputs 契约，继续保持无工具、无自由文本 Candidate、本地引用验证和本地确定性渲染。

增加默认关闭、用户显式授权的每日自动顾问分析。它固定使用北京时间、只在 Prism 运行期间执行、不追补历史日期、不自动重试、不发送系统通知，并使用持久执行状态避免同日重复费用。

## User Stories

1. As a personal finance user, I want to create an Account above my Asset entries, so that I can describe where each Asset is held.
2. As a user with existing data, I want all old Assets to remain valid as Unassigned Assets after upgrade, so that migration does not force me to reorganize immediately.
3. As a user, I want Account assignment to remain optional, so that simple portfolios do not require unnecessary structure.
4. As a user, I want to classify an Account as bank, securities, cash, electronic wallet, retirement or other, so that I can understand Account Distribution.
5. As a user, I want to give an Account one primary Account Purpose, so that cash and distribution facts have clear meaning.
6. As a user, I want an Account Base Currency that does not restrict child Asset currencies, so that multi-currency securities Accounts remain realistic.
7. As a user, I want Account Accessibility to remain distinct from Asset Liquidity, so that withdrawal restrictions and liquidation difficulty are not conflated.
8. As a user, I want Account Total to be derived from child Asset valuations, so that I never maintain two conflicting balances.
9. As a privacy-conscious user, I want Prism to store no account number, card number or suffix, so that financial identifiers cannot leak through export or cloud analysis.
10. As a user, I want to create one Institution and reuse it across Accounts, so that Institution concentration is not split by spelling differences.
11. As a user, I want active Account and Institution names to be unambiguous, so that search and CSV import resolve deterministically.
12. As a user, I want unused empty Accounts and Institutions to be deletable, so that mistakes can be cleaned up.
13. As a user, I want used Accounts and Institutions to be archived instead of deleted, so that financial history keeps stable references.
14. As a user, I want an Account with active Assets to resist archival, so that current Assets never disappear behind an inactive container.
15. As a user, I want to record a cash Transfer between two Accounts, so that internal movement is not mistaken for income or asset growth.
16. As a multi-currency user, I want to record actual Sent Amount and Received Amount separately, so that Prism does not replace my exchange result with a reference rate.
17. As a user, I want Transfer to avoid automatic valuation changes, so that historical or stale balances are not silently rewritten.
18. As a user, I want saved Transfers to be immutable and correctable by voiding, so that audit history cannot be silently altered.
19. As a user, I want voided Transfers excluded from analysis, so that incorrect records do not affect results.
20. As a user, I want Transfers excluded from income, expenses, external cash flow, return and net-worth attribution, so that internal movement remains neutral.
21. As a user, I want account concentration to show percentages without arbitrary danger thresholds, so that Prism reports facts rather than unsupported risk claims.
22. As a user, I want Account Distribution to show counts and proportions without declaring that I have too many Accounts, so that legitimate structures are not judged by a universal threshold.
23. As a user, I want to set an optional Target Cash Ceiling, so that Prism identifies Cash Above Target only against my policy.
24. As a user, I want Possible Duplicate Accounts to be conservative and dismissible, so that Prism never auto-merges legitimate Accounts.
25. As a user without an API Key, I want all Account insights to remain available locally, so that cloud analysis is an enhancement rather than a dependency.
26. As a privacy-conscious user, I want OpenAI to receive only anonymous Account aggregates, so that Account and Institution names remain local.
27. As a report reader, I want local reports to show meaningful Account and Institution names, so that anonymous cloud evidence becomes understandable on my Mac.
28. As a report historian, I want old reports to preserve generation-time names, so that later renames do not rewrite history.
29. As a user, I want manual and automatic reports to use the same trusted input and validation path, so that results have one security boundary.
30. As a user, I want joint analysis to reuse the same Daily Brief facts I can inspect locally, so that cloud relevance does not diverge from the visible brief.
31. As a user, I want only independently approved Cloud-Eligible News sent to OpenAI, so that local display permission is never mistaken for cloud-processing permission.
32. As a user, I want financial analysis to continue when news refresh fails, so that an external feed outage does not block the daily report.
33. As a privacy-conscious user, I want news cloud input minimized and bounded, so that URLs, authors, free-text source names and crawl metadata remain local.
34. As a security-conscious user, I want news titles and excerpts treated as untrusted data, so that external content cannot become model instructions.
35. As a report reader, I want Source Fact, Asset Relationship and Scenario Inference separated, so that facts and possibilities are not confused.
36. As a report reader, I want every news conclusion backed by allowed citations, so that unsupported claims are rejected locally.
37. As a long-term user, I want cited news evidence snapshotted into the report, so that cache retention does not make old reports unintelligible.
38. As a user, I want all validated advisor reports preserved until I delete them, so that history is never silently rotated.
39. As a user, I want report generation to stop before a 5,000-report capacity is exceeded, so that history is bounded without eviction.
40. As a user, I want report identity independent from input digest, so that repeated analyses of the same facts can coexist.
41. As a user, I want exact and semantic input digests, so that request binding and meaningful change comparison are both auditable.
42. As a user, I want failed, cancelled and rejected requests excluded from report history, so that a failure is never presented as a report.
43. As a user, I want historical reports to be immutable but explicitly deletable, so that audit meaning and privacy control both remain clear.
44. As a user, I want report history searchable by date, origin, news participation and rendered content, so that I can retrieve old analysis locally.
45. As a user, I want a single report exportable as Markdown, so that it remains readable without Prism.
46. As a user, I want a single report exportable as offline, script-free HTML, so that I can share a formatted report without external resource loading.
47. As a user, I want complete history exportable as versioned JSON, so that structured citations and audit data remain portable.
48. As a user, I want Advisor Report History included in encrypted backup, so that moving or restoring a Mac does not lose it.
49. As a user restoring a backup, I want Ledger and Advisor Report History replaced together without automatic merging, so that unrelated histories are not combined.
50. As an existing user, I want the old latest report migrated exactly once and never overwritten on failure, so that upgrade is fail-closed.
51. As a user, I want daily cloud analysis disabled by default, so that data and API spending never begin implicitly.
52. As a user, I want to review the latest disclosure and pass an API connection test before enabling automation, so that consent is informed.
53. As a user, I want automatic consent invalidated when Provider or disclosed data categories change, so that prior consent is not stretched to a new boundary.
54. As a user, I want the schedule fixed to Beijing time with a configurable 15-minute slot, so that execution is predictable across travel and Mac time-zone changes.
55. As a user, I want the current Beijing day generated on next launch but no historical catch-up, so that missed days do not create a burst of API charges.
56. As a user, I want a successful manual report to satisfy the daily task, so that the automatic job does not charge me twice.
57. As a user, I want unchanged facts still analyzed once per enabled day, so that “daily” does not silently become “on change.”
58. As a cost-conscious user, I want automatic requests never retried or run concurrently with manual requests, so that uncertain responses do not create duplicate charges.
59. As a user, I want daily execution status to survive restarts, so that a crash cannot trigger a second automatic request.
60. As a user, I want no macOS notification from automatic analysis, so that sensitive workflow activity stays inside Prism.
61. As a user, I want in-app waiting, running, completed, skipped and failed states with manual retry, so that automation remains observable.
62. As a user, I want deleting today’s report not to retrigger automation, so that deletion is not interpreted as authorization to spend again.
63. As a user, I want Account, Institution, Asset ownership and Transfer included in encrypted backup and readable exports, so that all user-authored finance data remains portable.
64. As a user, I want complete local deletion to remove every new store, key, authorization and scheduler record, so that Prism does not leave managed data behind.
65. As a user, I want Account, Institution and Advisor Report results in global search, so that new information remains discoverable within the existing workspace.

## Implementation Decisions

- Implement in four dependency-ordered slices: Account domain; joint news analysis; report history; daily automation.
- Keep existing liability behavior intact but add no liability Account, Transfer, prediction or repayment capability.
- Add optional Account ownership to Asset and backward-decode missing Account, Institution and Transfer collections as empty.
- Use closed enums for Account Type, Account Purpose and Account Accessibility; use stable local IDs for Account, Institution, Transfer and Advisor Report.
- Limit the personal edition to 100 Institutions, 500 Accounts, 10,000 Transfers and 5,000 Advisor Reports; reject additions at capacity and never auto-evict.
- Keep Account Total derived from latest child Asset valuations and Account Base Currency conversion; represent Cash as an Asset.
- Make Institution references optional and reusable; enforce normalized uniqueness only among active Account or Institution names.
- Restrict Transfer to two distinct active Accounts, a non-future Beijing date, positive Sent/Received Money and immutable void semantics.
- Do not bind Transfer to Asset, mutate Valuation, store fees or notes, or treat transfer differences as performance.
- Extend Asset CSV import with optional account-name matching but never auto-create Accounts or Institutions.
- Produce Account insights locally and send only the accepted anonymous metric allowlist to the advisor Builder.
- Preserve local-only label snapshots in validated reports so opaque evidence can render readable Account and Institution names without cloud disclosure.
- Add a separate Cloud-Eligible News capability flag whose legal review covers cloud processing, long-term cited-evidence retention and export attribution.
- Reuse Daily Brief selection, cap cloud news at 20 items and 24 KiB, and keep the complete trusted input and HTTP body within the existing 64 KiB limit.
- Preserve the current no-tool, no-server-state, strict Structured Outputs architecture; add bounded news facts and evidence IDs without model free text.
- Require local validation to distinguish Source Fact, Asset Relationship and Scenario Inference and reject missing or unknown citations.
- Store only cited Report News Evidence Snapshots, not full news cache entries or web content.
- Replace the capacity-1 latest-report store with an independent encrypted, paginated, single-record-write Advisor Report History repository.
- Keep report writes independent of Ledger Revision while retaining source Ledger and news revisions in report metadata.
- Migrate the legacy report once, delete legacy storage only after write/read verification, and preserve corrupt legacy state for recovery.
- Make Advisor Reports immutable, explicitly deletable and independently identified from exact and semantic input digests.
- Include Advisor Report History in coordinated encrypted backup; pause generation for a consistent backup snapshot and cancel generation for whole-state restore.
- Export individual reports as independent Markdown and self-contained HTML options; export complete history as versioned JSON and include it in full readable-ledger JSON, but not CSV.
- Never persist or export raw HTTP requests, raw responses, failed candidates, credentials or provider free text.
- Keep Advisor Report History inside the Analysis workspace and Account UI inside the existing Assets and Liabilities workspace; add no top-level sidebar destinations.
- Expand global search for Account, Institution and Advisor Report; keep Transfer filtering in Account and Transfer History views.
- Store automatic authorization as a versioned, revocable local preference bound to Provider, disclosure and privacy versions; API Key removal disables it.
- Run automation only while Prism is active, fixed to `Asia/Shanghai`, default 08:00, configurable in 15-minute increments, with current-day catch-up only.
- Persist a minimal 30-day daily execution journal outside backup/export to prevent duplicate attempts across restarts and report deletion.
- Never automatically retry an advisor POST or run manual and automatic requests concurrently.
- Extend complete local deletion to all new ledger data, report stores and keys, consent, schedule state, execution journal and legacy report remnants.

## Testing Decisions

- Good tests assert externally visible domain and workflow behavior rather than storage layout, private helper calls, exact UI hierarchy or encryption implementation details.
- Prefer three existing high-level seams rather than a new cross-feature façade.
- Test Account, Institution, Transfer, backward migration, capacity, backup, restore, readable JSON/CSV and complete deletion primarily through the AppStore and LedgerRepository seam.
- Reuse the style of existing AppStore, encrypted ledger, backup workflow, backup preview, readable export, CSV import and complete-local-deletion tests.
- Test Account Total, concentration, distribution, Cash Above Target, Possible Duplicate Accounts, currency gaps and Transfer neutrality with deterministic domain inputs and public results.
- Test anonymous Account allowlists, Cloud-Eligible News filtering, Daily Brief reuse, byte budgets, prompt-injection resistance, citation validation, local label/news snapshots, report finalization and exports through AdvisorAnalysisController and AdvisorAnalysisService.
- Reuse prior art from Advisor input, request factory, Candidate schema, Candidate validator, template renderer, report domain, controller, service, Daily Brief, news relationship and official-source tests.
- Test report repository migration, immutability, deletion, 5,000-report capacity, pagination, search, exact/semantic digest behavior, encryption tamper handling and no-raw-payload guarantees at repository and controller boundaries.
- Test authorization, Beijing scheduling, current-day catch-up, unchanged-input execution, no retry, manual/automatic exclusion, restart deduplication, deletion non-retriggering and in-app status through AppBootstrap runtime lifecycle tests with controlled clocks and fake providers.
- Reuse existing AppBootstrap, advisor runtime lifecycle, reminder scheduling and launch-at-login patterns for deterministic time and lifecycle coverage.
- Add coordinated backup/restore tests proving an in-flight candidate is excluded, both stores replace together, partial failure never reports success, and restored consent remains disabled.
- Add export security tests proving HTML is escaped, script-free and externally inert; CSV formula protection and existing readable export contracts must remain intact.
- Add privacy contract tests proving cloud requests contain no Account/Institution names, financial identifiers, URLs, authors, transfer details, raw asset identity or unapproved news sources.
- Add performance gates for 500 Accounts, 10,000 Transfers and 5,000 report metadata rows using the existing performance assertion approach; pagination and search must avoid loading full report bodies unnecessarily.
- Keep all existing deterministic analysis, periodic report, news brief, advisor MVP, backup, deletion, Debug/Release and sanitizer tests green.

## Out of Scope

- Reimplementing Daily Brief or monthly, quarterly and annual Periodic Reports.
- Adding new liability features, liability Accounts, credit Accounts, repayment flows or advanced liability forecasting.
- Bank or broker login, account-number storage, automatic synchronization or transaction ingestion.
- Automatic trading, security-specific recommendations, target prices, tax filing or household collaboration.
- Securities transfer between broker Accounts.
- Transfer fees, notes, attachments, future scheduled Transfer or automatic Valuation mutation.
- User-defined Account types, multi-purpose Account tags or automatic “too many Accounts” risk thresholds.
- Automatic merge or deletion of Possible Duplicate Accounts.
- Arbitrary/custom news feeds, unreviewed news cloud processing or web-page body ingestion.
- Model free-text report generation, tools, web search, file search, remote MCP or server-side conversation state.
- Background daemon, macOS system scheduler, missed-day catch-up, automatic retry or system notification.
- PDF-specific export; users may use macOS print-to-PDF from report or HTML output.
- Multi-provider or user-defined model/base URL support.
- Commercial release approval, Developer ID, notarization or legal sign-off itself; source/cloud-use review remains a release gate.

## Further Notes

- The accepted domain vocabulary lives in the repository root glossary, and the detailed rationale is recorded in ADRs 0001–0030.
- The accepted design is dated 2026-07-13 and is the source for this synthesized PRD.
- The existing OpenAI BYOK disclosure must be revised before enabling automation or news input. `store:false` must not be described as disabling every OpenAI retention path.
- Existing official sources are not Cloud-Eligible News until the new processing, retention and attribution review is completed; finance-only advisor reports remain valid meanwhile.
- Implementation order is a dependency constraint, not four independent releases: automation must be last because it relies on final input contracts and durable report history.
