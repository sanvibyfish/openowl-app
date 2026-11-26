# REQ-012: 原生 iOS 远程 App

> 状态：🔵 Draft | 优先级：P1 | 创建日期：2026-11-26
> 正文：https://claude.ai/artifact/7LYTMCK1BFhVDiGRPw3Lvs
> 备份：R2 待指定 openOwl 私有桶，key `requirements/REQ-012-ios-remote-app.html`
> 设计稿：https://claude.ai/artifact/AwYZYw6dYDL8cCPS7wiRNC

## 摘要

在 iPhone 上接管 Mac 上 openOwl 正在跑的终端 pane（常跑 Claude Code / Codex）：看实时画面、打字、看 agent 状态。桌面是唯一真相源。承接 [REQ-010](REQ-010-remote-session.md) 路线 A。

- 路线 B（`openowl` CLI，SSH + TUI）2026-11-26 用户判定失败：手机终端 App 自己按快照重建画面，花屏 / 字宽错位。停止投入，iOS App 能接替后下线
- 连接走 Tailscale，Mac 只在 Tailscale 地址上监听；扫码配对一次，之后凭 Keychain 里的设备凭证直连
- 手机用 SwiftTerm 渲染：先发当前屏快照作种子，再推 pty 原始输出字节流（累计字节序号，切点在 ground）
- Mac 端改动：ghostty fork 加输出 tap、补全 `format_vt`；`RemoteControlServer` 加网络监听、配对、`stream`；Settings › Remote access 改成二维码 + 已配对设备
- 不做：TailscaleKit、TLS、后台保活、第一版推送、scrollback、编辑器 / Git

## 关键决策

| # | 决策 | 理由 |
|---|------|------|
| 1 | 走 Tailscale；Mac 登录官方 Tailscale，手机用官方 App 或 Surge Tailscale 策略（规则 `IP-CIDR,100.64.0.0/10`） | Surge 的 Tailscale 策略只管出站，Mac 不能被连入；不嵌 TailscaleKit（独立设备、单独登录、后台挂起断节点、多带 Go 运行时） |
| 2 | `NWListener` 只绑 `tailscale ip -4`，Tailscale 断开 / 重连时重绑 | 不暴露到局域网 |
| 3 | herdrup 式扫码配对一次（Tailscale 地址 + 一次性 token → 长期设备凭证存 Keychain），Mac 可撤销，不弹确认框；不另做 TLS | 取代 REQ-010「配对码 → device token」；WireGuard 已加密 |
| 4 | SwiftTerm 渲染，快照种子 + 字节流，切点在 ground；覆写 send 丢 DA / DSR 回复；锁精确版本 | spike 三方字宽 0 不一致、种子与字节流逐格一致；1.99.x 是 2.0 预览 |
| 5 | 沿用 size ownership + 青色横幅 Take back；Pin desktop size 时只看；resize 后以 Mac 新快照为准 | 不依赖 SwiftTerm 本地 reflow |
| 6 | 按键条（自定义 `inputAccessoryView`）+ 独立输入框，中文输完整再发 | 未上屏拼音不进 pty；SwiftTerm 组字不显示预编辑文字 |
| 7 | 不保活；切后台断开并归还尺寸，回前台 + `NWPathMonitor` 重连 | 审核指南 2.5.4 |
| 8 | 第一版无推送，只有 App 内横幅 | 推送路线待定 |
| 9 | TestFlight / App Store，用户自己处理 | — |
| 10 | agent 状态复用 REQ-005（工作中 / 等你操作 / 刚做完 / 空闲），`list` 已带 `agentState` / `agentTask` | 与桌面 Agents 区一致 |

## 待定项

| 项 | 现状 |
|----|------|
| 首页做 agent 收件箱（等你操作 → 工作中 → 刚做完，点进直接接管） | 建议做，等用户确认 |
| 推送 | CloudKit 订阅（无需自建服务，无先例需实测）或 Cloudflare Worker 无状态中转 APNs（`.p8` 不能放进 Mac App） |
| 滚动历史 | 重连后只有当前屏，以后按需拉 |
| R2 备份 | 暂不备份，待指定桶 |

## 里程碑（单人粗估）

| 阶段 | 内容 | 估时 |
|------|------|------|
| M0 | fork 输出 tap + 快照补全 + `stream` 协议 | 3–5 天 |
| M1 | Tailscale 监听 + 扫码配对 + 设备管理 | 2–3 天 |
| M2 | iOS 骨架：配对、连接、agent 列表 / 全部终端、接管页（SwiftTerm、输入、按键条、输入框） | 5–8 天 |
| M3 | 后台 / 重连、App 内提醒、横竖屏 | 2–4 天 |
| M4 | TestFlight | 1–2 天 |
| M5 | CLI 下线（`Tools/openowl`、`scripts/install-cli.sh`、Settings SSH 相关、unix socket、文档） | 0.5–1 天 |

## 关联

- 代码：`openOwl/Remote/RemoteControlServer.swift`、`openOwl/Remote/RemoteAccessReadiness.swift`、`openOwl/Ghostty/GhosttyApp.swift`、`openOwl/App/SettingsView.swift`；fork `ghostty/src/termio/Termio.zig`、`ghostty/src/apprt/embedded.zig`、`ghostty/include/ghostty.h`
- Spike：`Spikes/swiftterm-mirror/`（提交 `ba59dff`）
- 文档：[REQ-010](REQ-010-remote-session.md)、[REQ-005](REQ-005-terminal-notifications.md)、[FEAT-002 远程会话](../features/002-remote-sessions.md)

## 更新记录

| 日期 | 变更 |
|------|------|
| 2026-11-26 | 初稿：承接 REQ-010 路线 A；已定决策 1–10、SwiftTerm spike 结论、Mac / iOS 改动评估、协议增量、里程碑 M0–M5 |
