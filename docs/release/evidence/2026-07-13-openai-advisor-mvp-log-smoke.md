# 2026-07-13 OpenAI 顾问 MVP 手工日志 smoke 证据

## 证据性质

这是 `./script/build_and_run.sh --verify` 完成后的**单次手工**统一日志观察，不是该脚本的输出或可重复自动化门禁。`--verify` 本身只证明构建成功、应用被启动且 `pgrep` 在检查时找到 Prism 进程；它不读取统一日志，也不自动断言事件或 fault。

观察依赖当时这台 Mac 的本地账本、缓存、偏好和外部数据配置。不同账本或配置可能不会产生相同四项事件，因此本记录只能支持 2026-07-13 这一次启动，不能外推为每次启动保证。

## 时间窗与命令

- 日期：2026-07-13。
- 时间窗：最终启动完成后立即检查最近 10 分钟；为避免保存设备使用细节，没有记录精确墙钟起止时间。
- 事件观察：

```bash
/usr/bin/log show --style compact --last 10m \
  --predicate 'process == "Prism" AND subsystem == "com.wadesheng.Prism"'
```

- error/fault 筛选：

```bash
/usr/bin/log show --style compact --last 10m \
  --predicate 'process == "Prism" AND (messageType == error OR messageType == fault)'
```

这里只记录固定事件码、结果和错误归属，不保存财务值、账户/资产名称、证券代码、API Key、请求/响应正文或本地路径。

## 脱敏结果

在该单次时间窗内观察到以下 Prism 自有固定事件为 `succeeded`：

- `app_launched`
- `ledger_opened`
- `market_data_refreshed`
- `daily_brief_generated`

针对该时间窗的 error/fault 结果未观察到 Prism 应用自有 fault。另观察到系统 AppIntents / `com.apple.linkd.autoShortcut` 的 Code 4097；它属于系统环境日志，不是 Prism 自有事件或本次应用 fault，且未阻止构建、启动或进程存活。

## 结论边界

- 可声称：本次 2026-07-13 手工日志窗口观察到上述四项固定事件成功，且未观察到 Prism 自有 fault。
- 不可声称：`build_and_run.sh --verify` 自动验证了日志、业务功能、所有配置、长期稳定性或无 fault。
- 不可替代：截图/交互、真实 OpenAI 请求、Developer ID、公证、Gatekeeper、干净 Mac、法律或商业发布验收。
