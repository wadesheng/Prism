# 云端顾问使用显式单 Provider 与固定模型

Prism 初始不选择云端顾问 Provider，用户必须显式选择固定的 `openai.responses` / `gpt-5.6-sol` 或 `deepseek.chat-completions` / `deepseek-v4-pro`；任一时刻至多一个 Provider 生效，不开放自定义模型或失败后的自动回退。OpenAI Provider 允许设置一个可选 HTTP 或 HTTPS API 根地址：留空时使用官方 `https://api.openai.com/v1`，自定义时只接受不含用户名、密码、查询参数或片段的 HTTP/HTTPS 根地址，并从中派生 `/responses` 与 `/models`；自定义地址通过有界模型列表确认固定模型存在，官方默认地址仍使用 `/models/gpt-5.6-sol` 单模型详情。DeepSeek 地址仍固定。为支持用户指定的任意 HTTP 主机，应用包允许 App Transport Security 明文加载，但设置页与确认流程必须明确 HTTP 不加密 API Key 和分析数据。Prism 不自动发现、选择或回退到兼容代理，也不验证自定义主机是否由 OpenAI 运营。

修改 OpenAI API 根地址只允许发生在分析、连接测试和凭证操作均空闲时，并立即撤销既有连接成功状态、OpenAI Provider 使用确认与每日自动分析授权；之后必须重新测试连接、查看发送预览并确认新的数据接收边界。两个 API Key 使用主 SQLite 数据库中的独立记录并在 Provider 或地址切换时保留。每个 Provider 的首次手动使用确认、数据处理披露、资讯云端许可和报告审计身份仍分别绑定。这样避免未经新确认把 API Key 与财务数据发送给另一主机，同时保留统一报告历史与可逆的用户选择。原先采用独立本机 Keychain 项的存储决定已由 ADR 0046 取代。
