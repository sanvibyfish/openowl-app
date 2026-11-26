# REQ-010: 远程会话接管（出门用手机继续同一会话）

> 状态：📝 方案待确认（未开发）| 优先级：P1 | 创建日期：2026-10-28
>
> 一句话：**桌面是唯一的真相源，手机是它的远程终端。** 用户在 openOwl 里干到一半出门，手机上能看到同一个 pane 的画面、接着敲、收通知。

### 两条客户端路线（共用同一个桌面侧核心）

| | **路线 B：SSH + TUI（v1，推荐）** | **路线 A：原生 iOS 客户端（v2）** |
|---|---|---|
| 客户端形态 | 任意 SSH 客户端（手机上 Blink / Termius）+ `openowl` 命令行 / TUI 管理页 | 自建 SwiftUI + libghostty-vt + Metal |
| 客户端工作量 | ≈1 周（CLI + TUI + attach 中继） | ≈2–3 周（Metal 渲染器是主要不确定性） |
| 渲染/字体/输入法 | 白送（客户端 App 自己的终端） | 自己做（IME、字体、滚动都要写） |
| 保真度 | 全屏快照重放（~8fps），无图片 | 同左，后续可演进 |
| 认证/传输 | 复用 macOS Remote Login（sshd），零自研 | 自研配对 + TLS pin + WS |
| 分发 | 不需要（用户已有的 SSH 客户端） | TestFlight / App Store |

**结论：先做 B（见 §6.12），桌面侧的控制协议与快照/输入通路一次做对；A 将来只是把同一份 JSON 协议从 unix socket 搬到 WS/TLS 之上。**

---

## 1. 需求概述

在 macOS 上跑着的 openOwl，把**已经在运行的 pane**（承载 Claude Code / Codex / shell / 构建）的状态与输入通道，开放给同一用户的 iPhone / iPad：

- 看：当前画面 + 最近回滚、pane 标题、工作目录、前台进程、等待输入/已完成状态
- 敲：文本输入、语义按键（Esc/Tab/Ctrl/方向键）、粘贴
- 通知：某个 pane 在等输入 / 跑完 / 出错
- 恢复：断线、切后台、切网络（LAN ↔ Tailscale）后能回到同一会话

**不做**：云端 agent、移动端代码编辑器、多人协作、手机主导的会话创建（见 §4 非目标）。

## 2. 背景与动机

### 2.1 用户故事来源

> "我们 openOwl 做到一半，出门 app 也能很好地继续工作。"

不是要"远程桌面"，也不是要"再开一个云端 agent"，而是要**同一份工作现场的无缝延续**：出门前 `claude` 正在改代码，路上要看它在问什么、回一句继续。

### 2.2 技术现状（2026-10-28 已核实）

| 事实 | 影响 |
|---|---|
| openOwl 的每个 pane 就是本进程内的一个 `ghostty_surface_t` | **不需要 tmux、不需要 PTY broker**：会话本来就在我们手里 |
| libghostty 的 embedder API **不暴露 PTY 字节流**（只有 `surface_text` / `read_text` / 渲染到 Metal） | 手机拿不到原始输出流，只能拿"快照"或自持 PTY |
| 内部 embedder 的 xcframework 在 1.4 **只有 macOS slice** | iOS 端不能用内部 API |
| `zig build -Demit-lib-vt=true` 产出 `ghostty-vt.xcframework`，含 **ios-arm64 / ios-arm64-simulator / macos-arm64_x86_64** | ✅ iOS 端可以用 `libghostty-vt` 做真正的终端渲染 |
| `libghostty-vt` 提供 terminal（new/resize/vt_write/scroll_viewport）、render state（行/单元格迭代器、**dirty row** 迭代、图片）、snapshot | 手机端可以做到像素级正确的终端，而不是文本预览 |
| 核心有 `ScreenFormatter(.emit = .vt)`（`src/Surface.zig:2327` copy 路径在用），但未暴露给 embedder | 需要在我们 fork 里补一个 ~40 行的 C API（见 §6.3） |
| macOS 无法接管"别人的"已运行进程（无 reptyr 等价物，SIP 挡 ptrace） | 明确边界：只能接管**我们自己启动的 pane**（这正是本需求的全部范围） |
| Claude Code 有 `--bg` / `attach` / `logs` / `agents --json`；Codex 有共享 local app-server daemon（`~/.codex/ipc/ipc.sock`） | 可作为将来"会话发现"的补充入口，但不是本方案的底座 |
| Orca（`stablyai/orca`）的移动端做法：桌面为 source of truth、一次性配对码换 device token、LAN 直连或云 Relay、手机端是 scrollback hydration + 流 + Live mode、Chat UI 只是同一会话的另一种视图 | 我们的取舍与之对齐，但**不做 Chat UI**（openOwl 不内建 AI） |

## 3. 用户故事

1. **出门接续**：在家用 openOwl 跑 `claude` 改 bug，出门后手机打开 app，看到同一个 pane 的画面，回一句"继续"，再关掉。
2. **被动监控**：跑长构建/长 agent 任务时出门，手机上收到"等待输入/已完成"，扫一眼最近输出判断要不要处理。
3. **多 pane 巡检**：5 个 pane 并行跑 agent，手机列表页按"等待输入 / 运行中 / 已完成"分组，点进任一个。
4. **网络切换**：家里 WiFi → 4G，`LAN 直连` 切到 `Tailscale`，不需要重新配对，重连后画面自动补齐。
5. **安全落地**：旁人拿到手机也进不去（配对 token + 设备授权）；远端不能读桌面剪贴板。

## 4. 范围与非目标

**范围内（v1）**

- 配对（一次性 6 位码 / 二维码）、设备授权列表（桌面可撤销）
- 会话列表（所有 pane，含标题、cwd、前台进程、状态）
- 单会话 attach：快照流 + 输入 + 语义按键 + 粘贴
- 断线重连与快照补齐
- 本地通知（app 在前台/最近后台）
- 局域网 + Tailscale 两种可达方式

**非目标（明确不做，避免范围膨胀）**

- ❌ 云端托管 agent / 手机侧独立跑 agent
- ❌ 手机侧代码编辑器、Git 操作、文件编辑（只做"读 + 回"）
- ❌ 手机改变终端尺寸（见 §6.6 决策）
- ❌ 多人同时看同一会话（v1 单客户端，协议预留）
- ❌ APNs 推送与云 Relay（v2，取决于是否要 App Store 分发与"桌面关掉也能收通知"）

## 5. 功能描述

### 5.1 配对（一次性）

- 桌面：设置里开 "Remote Access"，显示 6 位配对码 + 二维码（内含 `host名 / 地址列表 / TLS 指纹 / code`），5 分钟过期
- 手机：扫码或手输码 → 交换 token（32 字节，存 Keychain；桌面侧存 `~/Library/Application Support/com.openowl.app/remote-devices.json`，0600）
- 桌面"设备"列表可撤销；撤销即失效 token

### 5.2 会话列表

每个 pane 一行：标题（OSC 0/2 或进程名）、cwd、前台进程（复用 `ghostty_surface_foreground_pid`）、状态徽标：

- `等待输入`（前台是 agent 且最近输出停在提示符/问题，v1 用近似规则：前台进程不是 shell 且最近 N 秒无输出且最后一行匹配交互式提示）
- `运行中`（有输出）
- `已退出`（`SHOW_CHILD_EXITED` / 进程消失）

> 状态判定 v1 允许"近似"，先把通路做对，判定规则后续单独迭代。

### 5.3 终端视图

- **画面**：来自桌面快照（见 §6.3），手机侧用 `libghostty-vt` 维护终端状态并渲染
- **只读/可控**：默认"看"，点一次输入框或按按钮进入可输入（避免误触）；键盘条提供 Esc / Tab / ⇧Tab / Ctrl / ↑↓←→ / Enter
- **滚动**：`ghostty_terminal_scroll_viewport`（本地滚动，不动桌面视口）；"回到最新"按钮
- **回滚**：进入时请求最近 200 行；上滑分页拉取更多（协议 `history` 分页，桌面侧用 selection 区间格式化）
- **尺寸**：手机 attach 后**由手机决定 cols×rows**（按手机屏宽 + 字号算），桌面侧按比例缩放显示该 pane（见 §6.6）
- **输入完整性（手机就是用来干活的）**：文本、中文输入法组字、语义键、硬件键盘（iPad 妙控键盘）、粘贴、长按选择 + 复制、滚动回看

### 5.4 通知

- v1：app 前台/近期后台时，用本地通知 + 页内提示
- 触发：`等待输入`、`已退出`、构建/agent 完成（可复用的判定见 5.2）
- v2（可选）：APNs —— 需要一个小 relay 服务 + 用户登录，属于独立产品决策

### 5.5 断线与恢复

- WS 断线后指数退避重连；重连流程：握手 → `attach` → **全量快照** → 恢复增量
- 桌面 pane 关闭时手机收到 `session_closed`，列表页标灰
- 手机切后台 > 30s：断开流，回前台重新 attach（省电、省流量）

## 6. 技术方案

### 6.1 总体架构

```
┌──────────── iPhone / iPad ────────────┐
│ openOwl Mobile (SwiftUI)              │
│  Hosts / Sessions / Terminal          │
│  libghostty-vt (xcframework, iOS)     │
│  RemoteClient (WS) ── OpenOwlRemoteKit│
└──────────────┬────────────────────────┘
               │ ① 局域网 Bonjour + TLS(pin)
               │ ② Tailscale / 私网地址
               │ ③ (v2) 云 Relay
┌──────────────▼────────────────────────┐
│ openOwl Desktop                        │
│  RemoteSessionServer (NWListener+WS)   │
│  PairingStore / DeviceStore            │
│  SnapshotPump (per pane, 节流)         │
│  InputRouter / NotifyHub               │
│        │ in-process                    │
│  libghostty surface (pane) ← 真相源    │
└────────────────────────────────────────┘
```

- 所有"真实状态"都在桌面：进程、PTY、渲染。手机端不复制任何业务状态。
- 共享协议层独立成 Swift Package（`OpenOwlRemoteKit`），macOS/iOS 共用 Codable 消息与版本协商。

### 6.2 数据通路取舍

| 方案 | 保真度 | 复杂度 | 结论 |
|---|---|---|---|
| **A. 快照重放**（VT/ANSI 快照，手机侧重放） | 中高（含样式/颜色；全屏 TUI 每次整屏重放） | 低 | ✅ **v1 采用** |
| B. 自持 PTY（pane 命令换成 `openowl-relay`，字节流归我们） | 最高（增量、完美） | 高（改 pane 架构，只对新 pane 生效） | 长期演进，v2 再评估 |
| C. agent 自己的 attach（`claude attach`） | 高（但仅限该 agent） | 低 | 不覆盖 shell/构建，不作为底座 |
| D. 渲染帧串流（IOSurface → H.264） | 最高 | 很高（码率、解码、输入映射） | 不做 |

选 A 的理由：快照复用 libghostty 自己的 formatter（含 SGR、光标、滚动区域、alt-screen 语义），不必重新发明；手机端 `libghostty-vt` 解析同一份 VT 即为"正确画面"。代价是整屏重放的开销 —— 用 §6.4 的节流与变化检测控制。

### 6.3 桌面侧：VT 快照来源（需要 fork 补 1 个 API）

核心已有 `ScreenFormatter` 支持 `.vt` 输出，但只用于 `copy_to_clipboard`。在 fork 里新增：

```c
// include/ghostty.h
// Formats a selection (or the whole screen) as VT/ANSI sequences.
// Returns a heap buffer the caller frees with ghostty_string_free.
GHOSTTY_API ghostty_string_s ghostty_surface_format_vt(
    ghostty_surface_t, ghostty_selection_s, bool include_scrollback);
```

- 实现：`src/apprt/embedded.zig` 中包装 `Surface.copySelectionToClipboards` 的格式化分支（约 40 行），复用 `clipboard_trim_trailing_spaces` 等既有配置
- 兜底（不补 patch 也能跑）：`ghostty_surface_read_text` 只给纯文本，先支持"无样式"模式用于联调
- 需要尺寸/光标口径：快照必须包含 cols/rows 与光标位置（formatter 的 `Extra` 里有）

### 6.4 SnapshotPump（桌面）

- 触发：libghostty 的 `wakeup_cb` / `tick()`，践行"合帧"：每帧最多推一次
- 节流：`120ms`（≈8fps）；无变化不推（对比上一份快照的 hash）
- 内容：`{cols, rows, vt, cursor, altScreen}`；体积控制：只发视口（默认），回滚走 `history` 分页
- 大输出场景：连续超阈值（>32KB/次）时降到 4fps 并在手机侧提示"输出过快，已降帧"

### 6.5 协议（v1）

WebSocket，JSON 文本帧（图片/大块二进制以后可换 binary frame）。

```
握手
  c→s  hello   {proto:1, token, deviceId, client:"ios/1.0"}
  s→c  welcome {proto:1, hostName, sessions:[…]}

会话
  c→s  attach  {sessionId}
  s→c  snapshot{seq, cols, rows, vt, cursor:{x,y,visible}, altScreen}
  s→c  frame   {seq, vt}                    // 增量重放用全量也可，见 6.4
  s→c  meta    {title?, cwd?, foreground?, status:"running|waiting|exited"}
  c→s  history {before:line, count}  → s→c history {vt, eof}
  c→s  input   {text}                       // 文本（等价 paste_text）
  c→s  key     {key:"escape|tab|enter|up|…", mods:["ctrl","shift"]}
  c→s  resize  {cols, rows}                 // 手机接管尺寸所有权（§6.6）
  s→c  size    {cols, rows, owner:"desktop|remote"}   // owner 变更时下发
  s→c  prompt  {kind:"paste_protection|clipboard_read", preview?, canRemember}
  c→s  prompt_answer {allow, remember}
  s→c  session_closed {}
  s→c  notify  {kind:"waiting|exited", …}
```

版本协商：`proto` 不匹配即拒绝并提示升级；消息加 `seq` 便于手机丢弃乱序帧。

### 6.6 尺寸模型：手机接管期间由手机定尺寸（已定）

手机是手机的尺寸，桌面是桌面的尺寸 —— 两者不可能同时"正确"。v1 采用 **size ownership（尺寸所有权）**：

- **owner = 最近一次 attach/聚焦的客户端**。手机 attach 时发 `resize {cols, rows}`（按手机可用宽高 + 字号算出，例如 48×32），桌面侧把它换算成像素调用 `ghostty_surface_set_size`
- 桌面侧该 pane 的 metal layer 按"surface 尺寸 → 容器尺寸"做等比缩放显示（`CATransform3D` 缩放容器层），所以桌面上看到的是**手机布局被放大**，不是错位
- 手机断开 / 桌面窗口重新获得焦点 → size ownership 交回桌面，按窗口尺寸重新计算并 reflow
- 后果（接受）：手机上 `claude`/`vim` 会按窄屏重新排布，桌面回来后再排一次；这是 tmux 多客户端同款行为
- **逃生阀**：设置里提供 "Pin desktop size" —— 打开后手机只缩放不 resize（给"某些 TUI 在窄屏下体验差"的场景）

实现要点：

- 桌面侧不能直接用 `bounds` 推尺寸，需要引入 `SurfaceSizeOwner`（`.desktop(bounds)` / `.remote(cols, rows)`）并让 `syncSurfaceSize` 走它
- reflow 期间要合并事件：切 owner 时先 `set_size` 再触发一次全量快照，避免手机看到中间态
- 窄屏兜底：cols < 20 时提示"建议横屏"，横屏优先（iPhone 横屏 ≈ 80 列，TUI 友好）

### 6.7 输入通路

- 文本：桌面侧 `ghostty_surface_text`（等价现在的 `sendText`），或 `paste_text`（带 paste 保护）
- 语义键：桌面侧构造 `ghostty_input_key_s` 送 `ghostty_surface_key`（复用现有 keycode 映射；手机只发语义 key id + mods）
- **中文输入法**：手机侧 `markedText`（拼音组字）不进终端，候选上屏后整段作为 `input` 文本发送；组字预览显示在手机自己的输入条里（不改终端画面），避免半成品字符污染 agent 的输入框
- **硬件键盘**：iPad 外接键盘的 `UIKey` 映射为语义键 + mods；`⌘` 类快捷键在手机端映射为 `ctrl`（终端语境里没有 ⌘）
- **选择与复制**：长按选择 → `libghostty-vt` selection → 复制到手机剪贴板（本地能力，不需要桌面参与）
- 剪贴板与确认：**远端 attach 期间，粘贴/读剪贴板确认转发到手机**（`prompt` 消息）；无人应答 10s → deny。避免"弹窗在桌面、人已出门"的死锁

### 6.8 传输、发现与安全

| 项 | 方案 |
|---|---|
| 发现 | Bonjour `_openowl._tcp`（同网段）+ 手填 `host:port`（Tailscale 场景；已定：**远程走 Tailscale**，v1 不做云 Relay） |
| 传输 | `Network.framework` + `NWProtocolWebSocket`（TLS），自签证书；配对二维码里带 SPKI 指纹，手机 pin 住 |
| 认证 | 配对码 → device token；每连接校验 token；桌面可撤销设备 |
| 授权粒度 | token 只允许：列会话、attach、输入；**不开放**文件系统、剪贴板读取、Git 操作 |
| 隐私 | 命名会话默认全部可见；提供"这个 pane 不参与远程"开关（§10 决策 4） |
| 局域网明文例外 | 不建议：同网段也可能有不受信设备，统一 TLS + pin |

### 6.9 iOS 客户端渲染

- `ghostty-vt.xcframework`（ios-arm64 + simulator，已验证可构建）→ `ghostty_terminal_new` + `ghostty_terminal_vt_write` 重放快照
- 渲染状态取 `ghostty_render_state_update` + 行/单元格迭代器；**先做全量重绘**，性能不足时再接 `dirty row` 迭代器
- 渲染器：Metal，单元格四边形批绘制 + `CTFont` 字形位图 atlas（等宽字体，v1 只支持单字体、无连字）；光标、选区 v1.5
- 备选（不作为目标）：WKWebView + xterm.js 可 1–2 天出可看界面，但字体/滚动/输入法体验与原生差距明显；作为"渲染器难产时的退路"

### 6.10 桌面侧改动清单

| 文件/新增 | 作用 |
|---|---|
| `openOwl/Remote/RemoteSessionServer.swift` | NWListener + TLS + WS 路由，握手/路由/限流 |
| `openOwl/Remote/PairingController.swift` | 配对码、二维码、设备列表与撤销 |
| `openOwl/Remote/SnapshotPump.swift` | 每 pane 快照节流、变化检测、history 分页 |
| `openOwl/Remote/InputRouter.swift` | text/key/prompt 应答 → surface |
| `openOwl/Remote/SessionRegistry.swift` | pane 元数据（title/cwd/foreground/status）与订阅 |
| `openOwl/Ghostty/GhosttyApp.swift` | 暴露 surface 查询、wakeup 钩子、prompt 转发 |
| `openOwl/Settings/*` | "Remote Access" 设置面板 |
| `ghostty` fork | `ghostty_surface_format_vt` |
| `Packages/OpenOwlRemoteKit`（新 SPM） | 协议模型、版本协商、编解码，macOS/iOS 共用 |

### 6.12 路线 B：SSH + TUI 会话管理（v1 实施路径）

目标：出门在外用手机 SSH 连回 Mac，先看到一个轻量管理界面（项目 / pane / 状态），选中一个 pane 就**接管它的终端**，继续干活。

**传输层不自研**。用户已经在用**网易 UU 远程**，它自带「远程终端」功能（App Store 描述原文：*"移动端访问被控端命令行环境（终端 / PowerShell），执行运维命令、部署程序、排查问题，实时查看结果，更省流量"*），也就是手机 → 被控 Mac 的一条纯文本 shell 通道。这正是我们需要的传输层。

| 传输方式 | 地位 | 说明 |
|---|---|---|
| **UU 远程 → 远程终端** | ✅ v1 主路径 | 零开发、用户已付费/已装；在其 shell 里直接跑 `openowl` |
| macOS 远程登录 + ssh/mosh | 备选 | 不想依赖 UU 时用；文档给配置步骤即可，不是 v1 前置 |
| 本机 Terminal | 开发/自用 | 同一条代码路径，本地就能验完功能 |

**上机前置验证（必须在真机做一次，决定 `openowl` 是全屏 TUI 还是降级行模式）**

```bash
tput cols && tput lines   # 真实尺寸，还是固定 80x24
vim /tmp/x                # 能否进 alt-screen、方向键、:q
htop                      # 颜色 + 连续刷新
# 再验证：手机横竖屏切换后 tput cols 是否变化（SIGWINCH）；切走 App 再回来 shell 是否还活着
```

判定与降级：

- 三项全通过 → `openowl` 按标准全屏 TUI 实现（备用屏 + 光标定位）
- 行式/无 alt-screen → `openowl` 自动降级：不切备用屏、`\r\n` 逐行重绘，功能不减
- 尺寸固定 80×24 → 不做 size ownership（§6.6 回落到"按 80×24 渲染"）
- 会话不常驻 → 建议 Mac 侧用 `tmux` 兜底（`openowl` 本身就支持重复 attach，不依赖 tmux）

```
[手机 Blink/Termius] --ssh(+mosh 可选)--> [macOS sshd]
                                             │ 登录后跑 `openowl`
                                             ▼
                                   ~/Library/Application Support/com.openowl.app/control.sock (0600)
                                             │ JSON lines（与路线 A 同一套协议）
                                             ▼
                                   openOwl.app：SessionRegistry / SnapshotPump / InputRouter
                                             ▼
                                   libghostty surface（pane，真相源）
```

**CLI 子命令（`openowl`，随 app 安装到 `~/.local/bin`）**

| 命令 | 作用 |
|---|---|
| `openowl` | 直接接管桌面当前聚焦的 pane（列表里 `active` 的那个）；没有聚焦的 pane 才进入 TUI 管理页 |
| `openowl panel` | 直接进入 TUI 管理页 |
| `openowl ls` | 项目 / pane 列表（`--json` 供脚本用） |
| `openowl attach <name\|id>` | 接管某个 pane（tab 补全可用） |
| `openowl send <pane> <text>` | 投递文本（等价粘贴，走 paste 保护） |
| `openowl new [--project X] [--cwd D] [--cmd C]` | 新建 pane |
| `openowl status` | 前台进程 / 等待输入 / 已退出 汇总 |

**TUI 管理页**

- 入口：`openowl panel`，或接管中按 `Ctrl-A s`（切换会话）；`openowl` 只在桌面没有聚焦 pane 时才落到这里
- 两级：项目列表（侧边栏语义）→ pane 列表（标题 · cwd · 前台进程 · 状态徽标）
- 键位：`j/k` 移动、`⏎` 接管、`n` 新建、`r` 重命名、`o` 打开项目、`q` 退出、`?` 帮助
- 实现：Swift + ANSI 直绘（不引 ncurses），单文件 ~500 行；尺寸变化靠 `SIGWINCH`

**attach 中继（`openowl attach`）**

- `tcsetattr` raw 模式 + `\e[?1049h` 备用屏；退出时还原
- 每帧：`\e[H\e[2J` + 服务端下发的 VT 快照（8fps 节流，见 §6.4）；无变化帧不重绘
- 键输入：**原始字节直送 PTY**（`input_raw`），Ctrl-C/D/Z 由内核行规程处理；粘贴走 `paste_text`（过 paste 保护）
- 尺寸：客户端 `SIGWINCH` → `resize {cols, rows}`；这就是 §6.6 的 size ownership，只是 owner 换成 SSH 客户端
- 分离：`Ctrl-A d` 断开但会话继续（等价 tmux detach），退出 CLI；从面板接管的回到面板
- 切换：`Ctrl-A s` 断开并打开面板，选另一个 pane 接管；`Ctrl-A Ctrl-A` 发字面 `Ctrl-A`

**为什么这条路便宜**

- 渲染、字体、IME、滚动、OSC 52 剪贴板全部由用户的 SSH 客户端负责，我们不写
- 认证/加密由 sshd 负责；不需要配对码、TLS pin、Bonjour、TestFlight
- 客户端零安装：手机、iPad、另一台 Mac、Linux、甚至网页终端都能用
- 桌面侧的核心（`SessionRegistry` / `SnapshotPump` / `InputRouter` / 协议）与路线 A **完全复用**，A 只是把 transport 从 unix socket 换成 WS+TLS

**诚实的限制**

- 全屏重绘：狂刷输出时会掉帧；需要时可做"整屏 diff 后再发"，或升级到 §6.2 的 B 方案（自持 PTY，增量字节流）
- 不支持图片 / Kitty graphics（手机终端本身基本也不支持）
- 没有推送通知：只能在 TUI 里看状态；通知要等路线 A 或 APNs
- 依赖 Mac 上的"远程登录"开启与网络可达（Tailscale 正好解决）

**安全**

- socket 文件 0600 + 校验对端 uid；任何命令都要在 app 内记审计日志（`AppLogger`）
- sshd 关密码登录、只留公钥；建议 `AllowUsers <you>` + 关闭端口转发以外的多余功能
- `openowl send` 等脚本接口默认只允许本机 uid；不提供"以 root 执行"路径

### 6.11 iOS 端改动清单（新 target）

`openOwlMobile/`（SwiftUI App）：`HostsView` / `PairingView` / `SessionsView` / `TerminalView`（libghostty-vt + `TerminalRenderer`）/ `KeyBar` / `NotificationCenterBridge`。

分发（已定）：**先 TestFlight**。因此 iOS 侧要就位 `NSLocalNetworkUsageDescription` + `NSBonjourServices`（`_openowl._tcp`），并遵守 TestFlight/App Store 的后台限制（不保活，回前台重连）。APNs 留到需要"桌面关掉也能收通知"时再做，届时才需要一个小 relay。

## 7. 里程碑与排期（单人估算）

**路线 B（v1，先做）**

| 阶段 | 内容 | 估时 | 可验收产物 |
|---|---|---|---|
| B0 | ✅ **已完成 2026-10-28**：fork 补 `ghostty_surface_format_vt`（VT/ANSI 快照，复用 `ghostty_surface_free_text` 生命周期）；`setup.sh` 支持 `LIBVT=1` 产出并缓存 `ghostty-vt.xcframework`（含 iOS slice）；`SurfaceSizeOwner` 待随 B1 落地 | 1 天 | ✅ 符号已进 `ghostty-internal.a`；libvt xcframework 已缓存 |
| B1 | ✅ **已完成 2026-10-28**：`RemoteControlServer`（unix socket 0600 + JSON 行协议）、会话列表、快照泵（8fps + 去重）、输入路由（raw / paste）、size ownership | 2–3 天 | ✅ `openowl ls` / `status` 可用；快照含 truecolor + 光标 |
| B2 | ✅ **已完成**：`openowl` 一进去就是**全屏面板**（按 tab 分组 + 选中 pane 的实时预览 + j/k/⏎/n/r/q；非 TTY 自动退化为表格）+ 4 条单测 | 2 天 | ✅ 终端里能看分组、看预览、选中、接管 |
| B3 | ✅ **已完成**：`openowl attach` 中继（raw 模式、备用屏、首帧清屏、`Ctrl-A d`、SIGWINCH→resize）+ 使用手册 `docs/features/002-remote-sessions.md` + `scripts/install-cli.sh` | 1–2 天 | ✅ 本地 E2E 通过（见下） |

**合计 B ≈ 1 周**（实际 2026-10-28 一天内完成 B0–B3 的本地可用版本）。已通过的本地 E2E：

- `openowl ls` 列出 pane（标题/cwd/前台进程/状态）
- `openowl send --enter "echo hello-from-remote"` 在 pane 内执行并留下输出
- `openowl attach` 镜像出带 truecolor 的整屏快照（含登录横幅、提示符、命令输出）
- **size ownership**：接管前 `stty size` = 43×112 → 接管中 24×80 → 断开后自动回到 43×112
- **alt-screen**：pane 内跑 `less /etc/hosts` 时快照呈现 alt-screen 内容
- 应用侧 473 tests / 42 suites 仍全绿；CLI 侧 4 条单测通过

**尚未验证（需要真机/手机）**：UU 远程「远程终端」的 TUI 质量（§6.12 的前置探测），以及手机上的实际手感。

**路线 A（v2，等 B 跑顺了再做，桌面侧核心复用）**

| 阶段 | 内容 | 估时 | 可验收产物 |
|---|---|---|---|
| A0 | `OpenOwlRemoteKit`（协议复用 B，transport 换 WS）+ 配对 + TLS pin | 2–3 天 | `wscat` 能连上并 attach |
| A1 | iOS 客户端：配对/会话列表/终端渲染（libghostty-vt + Metal）/键盘条 | 5–7 天 | 真机接管同一 pane |
| A2 | 健壮性：重连、后台恢复、本地通知、history 分页 | 3–4 天 | 切网恢复、通知触发 |
| A3（可选） | APNs / Relay、多 host、扫码配对 | 3 天+ | 桌面关掉也能收通知 |

**合计 A ≈ 2.5–3 周**。iOS Metal 渲染器仍是最大不确定性（降到"文本网格 + 属性着色"可压缩 3–4 天）。

## 8. 风险与备选

| 风险 | 影响 | 对策 |
|---|---|---|
| 全量快照在狂刷输出时耗流量/耗电 | 手机发热、掉帧 | 8fps 上限 + hash 去重 + 超阈值降帧；长期走 B 方案（自持 PTY） |
| 全屏 TUI 每帧重放可能闪 | 观感差 | 手机端做双缓冲 + 仅在 `vt` 变化时交换帧；必要时本地 VT 解析后只重绘 dirty 行 |
| iOS 渲染器工作量被低估 | 排期失控 | 明确 v1 只做"等宽单元格 + 16 色/256 色/truecolor + 粗体/反显"，连字/图片/超链接延后；保留 xterm.js 退路 |
| fork 补 API 的维护成本 | 每次升级要 rebase | 补丁保持最小（单函数 + 不改核心逻辑），并在 `docs/features/001` 记录 |
| 自签 TLS + pin 的坑（证书轮换） | 连不上 | 配对时固定 SPKI；证书重建时手机提示重新配对 |
| App Store 政策（局域网权限、后台） | 上架延迟 | iOS 侧声明 `NSLocalNetworkUsageDescription` + Bonjour 服务类型；后台不保活，回前台重连 |
| 依赖 Tailscale | 用户装了才有远程能力 | 局域网为默认路径；文档写清"远程需要 Tailscale 或公网转发" |

## 9. 验收标准（可测）

1. 桌面开 Remote Access，手机扫码配对成功；桌面撤销设备后，手机 10s 内被断开
2. 手机列表显示所有 pane 的标题/cwd/前台进程，与桌面一致（含 `claude`、`vim`、`sleep`）
3. attach 后手机画面与桌面逐字符一致（含颜色、光标位置、alt-screen TUI 如 `vim`/`htop`）
3b. 手机 attach 后 pane 的 cols/rows 变为手机尺寸（`stty size` 验证），`vim`/`claude` 按窄屏重排；断开后桌面自动恢复原尺寸与布局
3c. 手机中文输入法可用：拼音组字过程中终端不出现半成品字符，上屏后整段进入 pane
4. 手机输入文本/语义键，桌面 pane 内实际生效（`cat` / `vim` 验证）
5. 桌面 pane 内 `seq 1 100000` 狂刷时，手机仍可交互（降帧生效，无内存暴涨）
6. 断网 30s 后恢复：自动重连并补齐到最新画面，不需要人工操作
7. LAN ↔ Tailscale 切换地址不需要重新配对
8. 远端触发剪贴板读取 → 手机出现确认；无人应答 10s 后 deny，desktop 无死锁
9. 关闭桌面 app：手机列表显示 host 离线；重开桌面后自动恢复
9b. 手机横屏时 pane 宽度 ≥ 70 列，`claude` 界面不塌
10. 全套单测（协议编解码/配对/节流/状态判定）+ 端到端脚本（测试客户端）全部通过

## 10. 决策记录

**已定（2026-10-28 用户确认）**

| # | 决策 | 结论 |
|---|---|---|
| 1 | 尺寸 | **手机就是手机的尺寸**：手机 attach 期间由手机决定 cols/rows，桌面按比例缩放显示（§6.6） |
| 2 | 远程可达 | **走 Tailscale**（局域网 Bonjour 为同网段快路径）；v1 不做云 Relay |
| 3 | 分发 | **先 TestFlight**（App Store later）；相应地做局域网权限声明、不保活、APNs 延后 |
| 4 | 桌面关闭 | 接受 v1 "桌面关掉就不可用"（常驻 headless host 属 v2） |
| 5 | 产品边界 | 手机端是**完整的终端工作环境**（输入、快捷键、中文输入法、粘贴、选择复制、滚动），但不做编辑器 / Git / Chat UI |

**仍按建议执行（如有异议再说）**

| # | 事项 | 采用方案 |
|---|---|---|
| 6 | TLS | 自签 TLS + 配对时固定 SPKI 指纹；局域网与 Tailscale 同一套协议，不区分加密强度 |
| 7 | fork 补 API | 加 `ghostty_surface_format_vt`（~40 行），补丁保持最小、可 rebase |
| 8 | 可见范围 | 所有 pane 默认可远程，另给每个 pane 一个"不参与远程"开关 |
| 9 | 多客户端 | v1 单客户端（size ownership 只有两个 owner），协议预留 clientId 以便 v2 多端 |

**v1 路线（2026-10-28 追加）**

| # | 决策 | 结论 |
|---|---|---|
| 10 | 客户端形态 | **v1 走路线 B：SSH + `openowl` CLI/TUI**（§6.12），原生 iOS 客户端推迟到 v2；桌面侧协议与通路一次做对，两边共用 |
| 11 | SSH 服务器 | 不自己写，直接用 macOS Remote Login；只允许公钥、禁密码 |
| 12 | 保真度取舍 | 接受"全屏快照重放 + 无图片"；若日后不够，再升级到自持 PTY（§6.2 方案 B） |
| 13 | v1 传输层 | **用 UU 远程的「远程终端」**（用户已有），不自己写 SSH/中继；macOS 远程登录 + mosh 作为备选 |
| 14 | 终端能力探测 | 运行时探测（`tput`/alt-screen/尺寸变化），自动选择全屏 TUI 或降级行模式，不要求用户配置 |

**进入方式（2026-10-30 用户确认）**

| # | 决策 | 结论 |
|---|---|---|
| 15 | `openowl` 默认行为 | SSH 进来直接接入桌面当前 pane，跟在电脑前一样继续用；面板改为 `Ctrl-A s` / `openowl panel` |
| 16 | 原生客户端 | 原生 iOS 客户端（路线 A）暂缓，先走 SSH |

## 11. 相关文档与参考

- `docs/features/001-libghostty-integration.md`（引擎版本、API 差异、occlusion/paste/clipboard 现状）
- `docs/releases/v1.1.9.md`（当前终端能力基线）
- 上游 `include/ghostty/vt/{terminal,render,snapshot,formatter}.h`（libghostty-vt C API）
- Orca 移动端设计与配对流程：`https://www.onorca.dev/docs/mobile`
- Claude Code 会话：`claude --bg` / `claude attach` / `claude agents --json`；Codex：`~/.codex/ipc/ipc.sock` + shared app-server daemon

## 12. 更新记录

| 日期 | 变更 |
|---|---|
| 2026-10-28 | 初稿：确定"桌面为真相源 + 快照重放 + libghostty-vt 渲染"路线，列出里程碑与待决策项 |
| 2026-10-28 | 评审修订：尺寸模型改为**手机主导（size ownership）**+ 桌面缩放渲染（§6.6）；补中文输入法/硬件键盘/选择复制；远程走 Tailscale、分发走 TestFlight；待决策项转为决策记录；v1 估时 3–3.5 周 |
| 2026-10-28 | 增加路线 B（§6.12）：**v1 = SSH + `openowl` CLI/TUI**，复用同一桌面侧协议；不写 SSH 服务器、不需要 iOS 客户端；B 约 1 周，A（原生客户端）降为 v2 |
| 2026-10-28 | 传输层改为**用户已有的 UU 远程「远程终端」**（v1 零传输开发，ssh/mosh 降为备选），并加入上机能力探测与降级策略；B0 完成（`ghostty_surface_format_vt` + `LIBVT=1` 构建 libvt xcframework） |
| 2026-10-28 | 产品形态修正：`openowl` 默认进入**全屏会话面板**（tab 分组 + 实时预览），子命令降为脚本接口；服务端新增 `preview`（纯文本尾行） |
| 2026-10-28 | B1–B3 完成并本地 E2E 验证：control socket、快照泵、raw 输入（fork 新增 `ghostty_surface_input_raw`）、size ownership、`openowl` CLI/TUI/attach、使用手册与安装脚本；真机（UU 远程终端）验证待做 |
| 2026-10-30 | `openowl` 默认改为**直接接管桌面当前聚焦的 pane**（无聚焦才开面板）；接管中新增 `Ctrl-A s` 切换会话（打开面板）；`openowl panel` 直接开面板；路线 A 暂缓（决策 15、16） |
| 2026-11-08 | 桌面侧接管可见化（REQ-011 R1）：`GhosttyAppManager.remoteOwners` 发布接管状态；被接管 pane 青色边框 + 横幅（Take back）替代原 NSTextField 徽标；已是焦点时点 pane、本地按键也收回尺寸；状态栏 `Remote · N attached`；Settings 改左侧分区并新增 Remote access 页（就绪检测、ssh/mosh 命令、最近 20 条接管记录）；落地 §6.6 的 Pin desktop size（`openowl.remote.pinDesktopSize`，打开后 attach 只看不改尺寸）。控制协议不变 |
| 2026-11-26 | 用户决定：**路线 B（`openowl` CLI）判定失败，停止投入，原生 iOS App 能接替后下线**；路线 A（原生 iOS 客户端）重启。连接走 Tailscale（Mac 端须登录官方 Tailscale；手机端可用官方 App 或 Surge 的 Tailscale 策略）；认证改为 herdrup 式**扫码配对一次**（Mac 显示含 Tailscale 地址 + 一次性 token 的二维码，手机换取长期设备凭证存 Keychain，Mac 端可撤销），取代原“配对码 → device token”。渲染方案（SwiftTerm / 自绘网格）、推送、首页是否带 agent 收件箱待定 |
| 2026-11-26 | 新增 [REQ-012 原生 iOS 远程 App](REQ-012-ios-remote-app.md)：**路线 A 由 REQ-012 承接**。渲染定为 SwiftTerm（快照种子 + pty 字节流），推送第一版不做，首页 agent 收件箱待用户确认；本文 §6.8 的 TLS / Bonjour、§6.9 的 libghostty-vt + Metal 方案由 REQ-012 取代 |
