# REQ-012: 原生 iOS 远程 App

> 状态：🔵 Draft | 优先级：P1 | 创建日期：2026-11-26
> 正文（架构实现）：https://claude.ai/artifact/7LYTMCK1BFhVDiGRPw3Lvs （源文件 `012-ios-remote-app-architecture.html`，会话 scratchpad）
> 设计稿：https://claude.ai/artifact/DdRgp6rx5Wb8czxSmYrVEP （源文件 `012-ios-remote-app-design.html`；画面来源 Design 画布 https://claude.ai/artifact/AwYZYw6dYDL8cCPS7wiRNC）
> 备份：R2 待指定 openOwl 私有桶，key `requirements/012-ios-remote-app-architecture.html`、`requirements/012-ios-remote-app-design.html`

## 摘要

在 iPhone 上接管 Mac 上 openOwl 正在跑的终端 pane（常跑 Claude Code / Codex）：看实时画面、打字、看 agent 状态。桌面是唯一真相源。承接 [REQ-010](REQ-010-remote-session.md) 路线 A；路线 B（`openowl` CLI，SSH + TUI）2026-11-26 判定失败，App 能接替后下线。

- 连接走 Tailscale，Mac 只在 Tailscale 地址上监听；扫码配对一次，之后凭 Keychain 里的设备凭证直连
- 手机用 SwiftTerm 渲染：先发 ground 处的快照作种子，再推 pty 原始字节流（累计字节序号）
- Mac 端：ghostty fork 加输出 tap、`format_vt` 补全终端状态并返回字节序号；`RemoteControlServer` 加 TCP 监听、`pair`、`stream`、`meta.size`、`list.agentSince`；Settings › Remote access 改成二维码 + 已配对设备
- 首页做 agent 收件箱（等你操作 → 工作中 → 刚做完），另有全部终端视图
- 不做：TailscaleKit、TLS、后台保活、第一版推送、滚动历史、完整 PC 键盘布局、编辑器 / Git

## 关键决策

| # | 决策 | 理由 |
|---|------|------|
| D1 | 走 Tailscale；Mac 登录官方 Tailscale，手机用官方 App 或 Surge Tailscale 策略（规则 `IP-CIDR,100.64.0.0/10,Tailscale`） | Surge 的 Tailscale 策略只管出站，Mac 不能被连入；不嵌 TailscaleKit |
| D2 | 只在 `tailscale ip -4` 的地址上监听，地址变化时重绑 | 不暴露到局域网 |
| D3 | herdrup 式扫码配对一次（地址 + 一次性 token → 长期设备凭证存 Keychain），Mac 可撤销，不弹确认；不做 TLS | 取代 REQ-010「配对码 → device token」；WireGuard 已加密 |
| D4 | SwiftTerm；快照种子 + 字节流，切点在 ground；覆写 `send` 丢 DA / DSR 回复；锁精确版本 | spike（`ba59dff`）字宽 0 不一致、种子 + 字节流逐格一致 |
| D5 | 沿用 size ownership + 青色横幅 Take back；Pin desktop size 时只看；尺寸变化后以 Mac 新快照为准 | 不依赖 SwiftTerm 本地 reflow |
| D6 | 第一版：系统键盘 + 自制按键条（左固定 Esc / ⌃ / ⇧Tab / Tab，中间可滑 ↑↓←→ 长按连发、⏎、⌃C、⌃R、1/2/3）+ 独立输入框；第二步：功能键面板（F1–F12、Home/End/PgUp/PgDn、Alt、符号，无字母区）+ 长按 ⌃ 的 agent 快捷面板 + 滑动方向键；不做完整 PC 布局 | 完整 PC 布局会替换系统键盘、丢中文输入法；未上屏拼音不能进 pty |
| D7 | 不保活；切后台断开并归还尺寸，回前台 + `NWPathMonitor` 重连 | 审核指南 2.5.4 |
| D8 | 第一版无推送，只有 App 内横幅 | 推送路线待定 |
| D9 | agent 状态复用 REQ-005 四态，`list` 已带 `agentState` / `agentTask` | 与桌面 Agents 区一致 |
| D10 | TestFlight / App Store，用户自己处理 | — |
| D11 | 首页做 agent 收件箱：按「等你操作 → 工作中 → 刚做完」排序，点一行直接接管；分段切到「全部终端」（2026-11-26 用户确认） | 手机上最常见的问题是「谁在等我」 |

## 待定项

| 项 | 现状 |
|----|------|
| 键盘细节四点 | 按键条在系统键盘收起时是否常驻；⌃ 粘滞方式；数字键固定还是按需；面板是否可自定义 |
| 手动输入地址 | 设计稿有入口，决策里没有；推荐第一版不做 |
| 收件箱附加信息 | 分支名、「要批准 Bash：…」、「用时」当前协议拿不到；推荐第一版只显示 `agentTask` 与时长 |
| 推送 | CloudKit 订阅或 Cloudflare Worker 中转 APNs |
| 滚动历史 | 第一版不做 |
| R2 备份 | 待指定 openOwl 私有桶 |

## 关联

- 代码：`openOwl/Remote/RemoteControlServer.swift`、`openOwl/Remote/RemoteAccessReadiness.swift`、`openOwl/Ghostty/GhosttyApp.swift`、`openOwl/Features/Terminal/RemoteTakeoverBanner.swift`、`openOwl/App/SettingsView.swift`；fork `ghostty/src/termio/Termio.zig`、`ghostty/src/apprt/embedded.zig`、`ghostty/include/ghostty.h`
- 删除清单（CLI 下线）：`Tools/openowl/`、`scripts/install-cli.sh`、unix socket 入口、Settings SSH 相关
- Spike：`Spikes/swiftterm-mirror/`（提交 `ba59dff`）
- 文档：[REQ-010](REQ-010-remote-session.md)、[REQ-005](REQ-005-terminal-notifications.md)、[FEAT-002 远程会话](../features/002-remote-sessions.md)

## 更新记录

| 日期 | 变更 |
|------|------|
| 2026-11-26 | 用户确认首页做 agent 收件箱（D11）；键盘调研结论写入 D6，四点细节待确认 |
| 2026-11-26 | 按需求文档标准重写：拆成架构实现文档（原链接）+ HTML 设计稿（新链接）；现状与改动点核对 `file:line`；补接口契约、五条关键流程图、任务拆分 T1–T10、验收 A1–A16 |
| 2026-11-26 | 初稿：承接 REQ-010 路线 A；已定决策、SwiftTerm spike 结论、Mac / iOS 改动评估、协议增量、里程碑 |
