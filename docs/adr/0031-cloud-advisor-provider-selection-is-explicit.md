# 云端顾问使用显式单 Provider 与固定模型

Prism 初始不选择云端顾问 Provider，用户必须显式选择固定的 `openai.responses` / `gpt-5.6-sol` 或 `deepseek.chat-completions` / `deepseek-v4-pro`；任一时刻至多一个 Provider 生效，不开放自定义模型、Base URL、兼容代理或失败后的自动回退。两个 API Key 使用主 SQLite 数据库中的独立记录并在切换时保留，但切换只允许发生在分析、连接测试和凭证操作均空闲时，且会撤销每日自动分析授权；每个 Provider 的首次手动使用确认、数据处理披露、资讯云端许可和报告审计身份也分别绑定。这样避免未经新确认把财务数据发送给另一服务，同时保留统一报告历史与可逆的用户选择。原先采用独立本机 Keychain 项的存储决定已由 ADR 0046 取代。
