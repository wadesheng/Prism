# 顾问报告使用 Markdown、HTML 与 JSON 导出

单份 Advisor Report 提供相互独立的 Markdown 和 HTML 导出选项，两者由同一份已验证报告确定性生成，实施顺序先 Markdown、后 HTML。HTML 是无 JavaScript、无外部字体/样式/资源请求的单文件离线文档；资讯来源只作为普通链接，不会在打开时自动访问。完整历史使用版本化 JSON，现有完整可读账本 JSON 也纳入顾问历史；JSON 只包含已验证报告、本地渲染内容、请求/语义摘要、审计元数据、账户名称快照和被引用资讯的最小证据快照，不保存或导出 API Key、HTTP 请求体、原始响应、未验证 Candidate 或服务端自由文本。CSV 不承载嵌套报告、引用和审计结构，本轮不单独实现 PDF。
