# libghostty 集成指南

## 概述

libghostty 是 Ghostty 终端模拟器的核心库，提供完整的终端功能：VT 解析、PTY 管理、Metal GPU 渲染。

## 集成方式 (参考 cmux 实践)

### 1. 添加 Ghostty 为 git submodule

```bash
git submodule add https://github.com/ghostty-org/ghostty.git ghostty
```

### 2. 编译 GhosttyKit xcframework

需要 Zig 编译器 (`brew install zig`)。

```bash
cd ghostty
zig build -Demit-xcframework=true -Dxcframework-target=universal -Doptimize=ReleaseFast
# 输出: macos/GhosttyKit.xcframework
```

cmux 的做法：
- `scripts/setup.sh` 自动化子模块初始化 + xcframework 构建
- 构建产物按 ghostty commit SHA 缓存到 `~/.cache/cmux/ghosttykit/`
- 项目根目录创建 symlink: `ln -sfn <cached_path> GhosttyKit.xcframework`

### 3. Xcode 配置

- Bridging Header: 只需一行 `#import "ghostty.h"`
- 链接: GhosttyKit.xcframework + 系统框架 (Metal, MetalKit, AppKit)
- 资源: 打包 `ghostty-resources` 到 app `Contents/Resources`，并在 `ghostty_init` 前设置 `GHOSTTY_RESOURCES_DIR`
- 设置 `TERM=xterm-ghostty` 环境变量

### 4. 初始化流程

```
ghostty_init(argc, argv)
  ↓
ghostty_config_new() → ghostty_config_load_default_files() → ghostty_config_finalize()
  ↓
ghostty_app_new(&runtime_cfg, config)    ← 需要提供 runtime callbacks
  ↓
ghostty_surface_new(app, &surface_cfg)   ← 创建终端 surface（自动启动 PTY + shell）
```

### 5. Runtime Callbacks (Swift → C function pointers)

```swift
var runtime = ghostty_runtime_config_s()
runtime.wakeup_cb = { userdata in ... }           // 通知主线程更新
runtime.action_cb = { userdata, action in ... }    // 处理终端动作
runtime.read_clipboard_cb = { userdata, ... }      // 读剪贴板
runtime.write_clipboard_cb = { userdata, ... }     // 写剪贴板
runtime.close_surface_cb = { userdata in ... }     // 关闭请求
```

### 6. 渲染

- libghostty 内部使用 Metal 渲染，直接绘制到 CAMetalLayer
- Swift 端只需提供 NSView + CAMetalLayer
- 不需要 app-level display link — 依赖 Ghostty renderer 自己的 wakeup
- `ghostty_surface_draw()` 触发渲染
- `ghostty_surface_set_size(surface, width, height)` 处理 resize

### 7. 输入

键盘事件通过 `ghostty_surface_key(surface, &event)` 传递，但要按 cmux / Ghostty AppKit 的输入链路处理，避免 IME 乱码：
- `keyDown` 不直接把 `event.characters` 写入 PTY，而是先 `interpretKeyEvents`
- `insertText` 在 `keyDown` 期间只做累积；有累积文本时直接走 `ghostty_surface_text` 写入 PTY，避免 modifier 状态污染文本输入
- `setMarkedText / unmarkText` 同步 `ghostty_surface_preedit`，并维护 `hasMarkedText`
- `flagsChanged` 在 preedit 阶段跳过，避免组合输入被 modifier 中断
- `ghostty_input_key_s.consumed_mods` 需要基于 translation mods 计算，避免 Option/布局翻译错误

openOwl 当前实现已按以上流程修复（参考 `openOwl/Ghostty/GhosttyTerminal.swift` 与 `openOwl/Ghostty/GhosttyInput.swift`）。

**ESC fallback 路由**

Right Dock 切换或 SwiftUI 重建后，first responder 可能暂时落在 `NSHostingView` 或普通容器视图，而不是可见的 `TerminalNSView`。此时 AppDelegate 的 local monitor 可以把 ESC 转发到当前 workspace 的 focused pane，但必须遵循 responder 分类：

- 当前可见 Terminal 已是 first responder 时，local monitor 直接调用 Terminal 的 ESC key-equivalent 入口，避免事件随后被 `NavigationSplitView` 抢先消费
- 当前可见且仍挂在 key window 上的 `NSTextField`、field editor / `NSTextView`、`NSOutlineView` / `NSTableView` / `NSCollectionView` 后代属于真实输入区域，阻止 terminal fallback
- 普通命令按钮、`NSHostingView`、非交互容器后代、window、空 first responder，以及已经隐藏或从 key window 拆卸的旧 responder 允许 terminal fallback
- 转发前仍需确认目标 pane 可见且可接受终端键盘输入，避免隐藏或 stale terminal 收到按键

该策略由 `TerminalFallbackResponderPolicy` 集中实现，并由 `TerminalKeyboardRoutingTests` 覆盖。
ESC/Ctrl+C 的 fallback 结果以及 terminal 原生 ESC 路径会写入 `openowl.log` 的 `keyboard-routing` 标签，便于定位间歇性焦点漂移。

**Kitty keyboard 协议状态恢复**

TUI 可通过 Kitty keyboard protocol 启用增强按键编码。若前台程序异常退出而没有 pop 模式，遗留的 flag stack 会让 shell 后续按键显示为 `9;1:3u` 一类 CSI-u 文本。

Ghostty shell integration 收到明确的 `prompt_start` 时，会重置当前 active screen 的整个 Kitty keyboard flag stack。该边界表示 shell 已重新开始绘制 prompt；清理不发生在 `end_command`、focus 切换或 pane reattach 时，避免仍在输出或仍活跃的 TUI 被提前关闭增强键盘模式。此操作不会清屏、清除 scrollback 或重启 shell。

### 8. 剪贴板 (Copy/Paste)

终端的复制粘贴需要处理 macOS 事件路由和 ghostty 内部状态的交互：

**事件路由**

macOS 有两条路径将 Cmd+C/V 送到终端视图：

1. **`performKeyEquivalent`** — NSView hierarchy 深度优先遍历，所有子视图都会被调到
2. **Edit 菜单** — key equivalent 匹配后通过 responder chain 发送 `copy:` / `paste:` action

关键注意点：
- `performKeyEquivalent` 遍历所有 NSView，包括 `opacity(0)` 的隐藏视图。多个 TerminalNSView（分屏/多 tab）都会被调到，必须用 `activeSurface` + `isEffectivelyVisible` 过滤
- 非终端 tab（如 Deployment 的 TextField）时，终端视图必须 return false 放行事件
- 不能在 `performKeyEquivalent` 中调 `makeFirstResponder` — 会触发 `onFocus` → `@Published` 状态变更 → SwiftUI 重建视图
- Right Dock / SwiftUI 状态切换可能临时清空 firstResponder。ESC 与 Ctrl+C 在没有文本输入控件占焦点、且当前 firstResponder 为空或是 stale TerminalNSView 时，由 AppDelegate local monitor 转发给 workspace 当前 focused pane；若 TextField/TextView/OutlineView 占焦点则必须放行

**粘贴实现**

走 libghostty 自己的 paste 管道：`ghostty_surface_binding_action("paste_from_clipboard")`，失败时兜底 `ghostty_surface_paste_text`。

> 1.3.x 时代这里写的是「必须用 `ghostty_surface_text` 直接注入，不能用 `paste_from_clipboard`，因为异步完成会让 `state` 指针 use-after-free」。**这条已经作废**：1.4 把 `read_clipboard_cb` 的返回值改成 `ghostty_clipboard_read_result_e`，只有返回 `STARTED` 时 core 才把 state 留着（`embedded.zig` 里 `if (result != .started) alloc.destroy(state_ptr);`），异步完成后由 `complete_clipboard_request` 释放。也就是说异步完成现在是官方支持的语义，`paste_from_clipboard` 可以安全使用。

```swift
// 粘贴：交给 libghostty 的 paste 管道（bracketed paste + paste 保护 + 图片/5522 支持）
let action = "paste_from_clipboard"
if !ghostty_surface_binding_action(surface, action, UInt(action.utf8.count)) {
    let value = GhosttyAppManager.readPasteboardContent()
    guard !value.isEmpty else { return }
    value.withCString { ghostty_surface_paste_text(surface, $0, UInt(value.utf8.count)) }
}
```

**复制实现**

使用 `ghostty_surface_binding_action(surface, "copy_to_clipboard", len)` 触发 ghostty 内部复制流程，ghostty 通过 `write_clipboard_cb` 回调将选中文本写入 NSPasteboard。

```swift
// 复制：ghostty binding → write_clipboard_cb → NSPasteboard
let action = "copy_to_clipboard"
ghostty_surface_binding_action(surface, action, UInt(action.utf8.count))
```

注意：第三个参数是 action 字符串的**字节长度**，不是 0。

**Runtime Callbacks**

```swift
// 读剪贴板（ghostty 请求粘贴时调用）
runtime.read_clipboard_cb = { userdata, clipboard, state in
    // 异步完成以避免 ghostty_surface_key 重入
    // 但必须在 async 块内重新验证 surface（可能已被释放）
    DispatchQueue.main.async {
        guard let surface = manager.activeSurface else { return }
        // ... ghostty_surface_complete_clipboard_request(surface, ptr, state, false)
    }
    return true
}

// 写剪贴板（ghostty 执行复制时调用）
runtime.write_clipboard_cb = { _, clipboard, content, count, _ in
    // 查找 text/plain MIME → NSPasteboard.general.setString
}
```

### 9. 配置

读取 `~/.config/ghostty/config`（用户已有的 Ghostty 配置），支持：
- font-family, font-size
- theme, palette (16 色)
- background-opacity
- scrollback-limit
- cursor-style, cursor-color

## cmux 架构学习要点

### 项目结构
```
Sources/
  cmuxApp.swift                 # @main SwiftUI App 入口
  AppDelegate.swift             # AppKit delegate, 键盘路由, 分屏处理
  ContentView.swift             # 主窗口 (sidebar + workspace)
  TabManager.swift              # 中央状态管理 (ObservableObject)
  Workspace.swift               # 单个工作区 (panels + 分屏布局)
  GhosttyTerminalView.swift     # NSViewRepresentable 包装 ghostty surface
  GhosttyConfig.swift           # 读取 ghostty 配置
  Panels/
    Panel.swift                 # Panel 协议 (所有面板类型的抽象)
    TerminalPanel.swift         # 终端面板
    BrowserPanel.swift          # 浏览器面板 (WKWebView)
vendor/
  bonsplit/                     # 自定义分屏布局库
ghostty/                        # Ghostty 子模块
scripts/
  setup.sh                     # 构建自动化
```

### 关键设计模式

1. **SwiftUI + AppKit 混合架构**
   - SwiftUI 做声明式布局 (@main App, ContentView)
   - AppKit 做终端托管、键盘路由、窗口管理 (NSViewRepresentable)
   - 终端视图必须用 AppKit — 需要低级别 NSView 控制

2. **Panel 协议抽象**
   - 所有内容面板 (终端/浏览器/Markdown) 统一实现 Panel 协议
   - 属性: id, panelType, displayTitle
   - 方法: focus(), close()
   - 允许混合不同类型面板在同一分屏布局中

3. **Workspace 模型**
   - 每个 Workspace 包含 panels + bonsplit 布局 + git 状态 + 端口信息
   - TabManager (ObservableObject) 管理所有 workspace
   - ContentView 用 ZStack + visibility 保持所有 workspace 存活（类似 Electron 版的 display:none/block）

4. **Git 集成（浅层）**
   - 只显示 branch name + dirty 状态在侧边栏
   - 不执行 git 操作（commit/diff/merge 等）
   - Git 状态通过 shell 获取，存为 SidebarGitBranchState

5. **Session 持久化**
   - 退出时保存窗口/workspace/pane 布局和 cwd
   - 重启恢复布局但不恢复进程状态

6. **CLI/Socket API**
   - Unix socket 服务器，支持外部控制
   - 可通过 CLI 创建 workspace、发送按键、查询状态

## 关键文件参考

| cmux 文件 | 作用 | openOwl 对标 |
|-----------|------|-------------|
| `GhosttyTerminalView.swift` | NSViewRepresentable 终端 | Ghostty/GhosttyTerminal.swift |
| `GhosttyConfig.swift` | 读 ghostty 配置 | Ghostty/GhosttyConfig.swift |
| `TabManager.swift` | 中央状态 | 待定 (可能用 SwiftUI @Observable) |
| `Workspace.swift` | 工作区模型 | Features/Sidebar/ProjectStore |
| `ContentView.swift` | 主布局 | App/ContentView.swift |
| `Panel.swift` | 面板协议 | 可借鉴做 Terminal/Git/Files 面板 |
| `vendor/bonsplit/` | 自定义分屏 | 可直接用或参考实现 |
| `scripts/setup.sh` | 构建自动化 | scripts/setup.sh |

## 注意事项

- libghostty 的 C API 目前不是公开稳定 API，可能随 Ghostty 版本变化（1.4 起官方把它标注为 "internal embedder API"，对外推荐 `libghostty-vt`）
- 需要 Zig 编译器来构建（不需要 Zig 开发经验，只是构建工具）
- cmux 使用 Ghostty fork (manaflow-ai/ghostty)，可能需要我们也 fork 一份
- 性能敏感路径不要加额外 allocation（cmux 特别强调 typing latency）
- Kitty keyboard 状态只能在 shell integration 的明确 `prompt_start` 边界恢复；不要在 focus、隐藏/显示或 reattach 生命周期中重置

## 版本升级：Ghostty 1.3.1 → 1.4.0（2026-10-28）

### 版本与分支

| 项 | 值 |
|---|---|
| 上游 tag | `v1.4.0`（2026-10-27 发布，含 3245 commits / 1236 files） |
| fork 分支 | `sanvibyfish/ghostty:openowl/1.4.0` = `v1.4.0` + 1 个自有 patch |
| 自有 patch | `terminal: reset stale kitty keyboard state at prompt`（OSC 1339 prompt start 时 `kitty_keyboard.reset()`，上游没有） |
| xcframework | `~/.cache/openowl/ghosttykit/<sha>-ReleaseFast`，当前 symlink 指向该 commit |

升级流程（下次升级照抄）：

```bash
cd ghostty
git fetch --tags https://github.com/ghostty-org/ghostty 'refs/tags/vX.Y.Z:refs/tags/vX.Y.Z'
git checkout -b openowl/X.Y.Z vX.Y.Z
git cherry-pick <自有 patch commit>        # 冲突时优先手抄，patch 语义见下
cd .. && ./scripts/setup.sh                # 重建 xcframework（按 commit SHA 缓存）
```

自有 patch 的语义（不要丢）：终端里跑的前台程序（如 opentui/tui 应用）退出时可能不 pop Kitty keyboard 协议栈，导致回到 shell 后按键编码仍是应用模式。修复把它挂到 OSC 133 的 `prompt_start` 边界上（而不是 `end_command`，因为那时输出可能还在继续）。

### 构建前置条件变化

- **zig 0.17.0**（`build.zig.zon` 的 `minimum_zig_version`；1.3.1 是 0.15.2）。升级后 1.3.1 就无法再重建，旧缓存仍可用
- **Metal Toolchain 组件**：Xcode 27 起 `metal` 编译器不在默认安装里，缺了会在编译 `src/renderer/shaders/shaders.metal` 时报 `cannot execute tool 'metal'`。修复：`xcodebuild -downloadComponent MetalToolchain`（约 839MB）。`scripts/setup.sh` 已加前置检查
- xcframework 产物路径从 `zig-out/macos/` 变为源码树 `ghostty/macos/GhosttyKit.xcframework`（setup.sh 本来就有 fallback）
- 链接库改名：`libghostty.a` → `ghostty-internal.a`，且 xcframework 里不带 `lib` 前缀，所以 `project.yml` 的 `OTHER_LDFLAGS` 改成直接引用 `.a` 路径（不再用 `-lghostty`）

### C API 变更（我们用到的那部分）

| 1.3.1 | 1.4.0 |
|---|---|
| `read_clipboard_cb(userdata, clipboard, state) -> bool` | `(userdata, clipboard, state, mimes, mimesLen, list) -> ghostty_clipboard_read_result_e`（STARTED / UNAVAILABLE / UNSUPPORTED） |
| `confirm_read_clipboard_cb(userdata, const char*, state, request)` | `(userdata, const ghostty_clipboard_confirm_s*, state, request)` |
| `ghostty_surface_complete_clipboard_request(surface, const char*, state, bool)` | `(surface, const ghostty_clipboard_complete_s*, state)` + 新增 `ghostty_surface_deny_clipboard_request` |
| `ghostty_clipboard_content_s {mime, data}` | `{mime, data, len}`（二进制安全，不要假设 NUL 结尾） |
| `ghostty_input_trigger_key_u.translated` | 删除（只剩 `physical` / `unicode`），我们没用到 |

新增可选 API：`ghostty_surface_paste_text`（走 libghostty 的 paste 链路，含 bracketed paste / paste 保护）、`ghostty_surface_foreground_pid`、`ghostty_surface_tty_name`、`ghostty_config_key_is_binding`、`GHOSTTY_ACTION_SELECTION_CHANGED`。

### openOwl 侧实现

- 新增 `openOwl/Ghostty/GhosttyClipboard.swift`：`NSPasteboard` ↔ MIME 桥接（`text/plain`、`text/uri-list`、UTType 映射、available mimes 只读声明的类型）+ `GhosttyAppManager.completeClipboardRequest` / `denyClipboardRequest` 的 C 结构体封送
- `GhosttyApp.swift` 的 4 个 runtime callback 全部迁到新签名；`write_clipboard_cb` 改用 `len` 而不是 `strlen`
- `openOwlTests/GhosttyClipboardTests.swift`：16 个单测覆盖 MIME 映射 / 纯文本与文件路径 / 表示顺序与去重 / available mimes

### 自有 patch 是否已被官方修复？

**没有。** 核对（`v1.4.0` tag 与 `upstream/main` @ `6ba144158`）：

- `FlagStack` 仍然只有 `current` / `set` / `push` / `pop`，**没有 `reset()`**\*
- `semanticPrompt()` 里没有任何 keyboard 状态清理
- 上游唯二重置 kitty keyboard 的地方都不是这个场景：`Screen.reset()`（RIS 全量重置）和 `Surface.childExited()`（子进程退出、surface 即将关闭时把编码恢复成普通键盘以便响应“按任意键关闭”）

所以 patch 保留。后续跟进点：盯 `src/terminal/kitty/key.zig` 是否出现 `reset()`，或 `Terminal.zig` 的 prompt 路径是否开始清理 keyboard 状态；一旦上游提供等效修复就删掉 patch。

### 1.4 增强落地

- **`ghostty_surface_set_occlusion`（新增）**：之前只把 `metalLayer.isHidden = true`，那只挡住 WindowServer 合成，GPU 资源仍然被 renderer 线程占着。现在 `TerminalNSView.syncSurfaceOcclusion()` 把「宿主可见性（后台 tab / 被最大化的兄弟 pane / right dock 全屏）+ `window.occlusionState`」合并后上报，后台 pane 会被 Ghostty 1.4 park 掉（上游实测 20 个后台 tab 385MiB → 18MiB），同时驱动终端 mode 2033 可见性上报，让 TUI 在隐藏时停止重绘。窗口遮挡通过 `NSWindow.didChangeOcclusionStateNotification` 监听（AppKit 没有 per-view 的遮挡回调）
- **`paste_from_clipboard` binding（Cmd+V 最终实现）**：原来 Cmd+V 走 `ghostty_surface_text` 直接注入字节，绕过 bracketed paste（多行粘贴在 zsh/vim 里会逐行执行）、paste 保护和图片粘贴。现在点一次 Cmd+V 交给 libghostty 的 paste 管道：它按当前程序支持的 MIME 类型来取剪贴板（普通程序要 `text/plain`；开了 Kitty paste events / mode 5522 的程序只取 MIME 列表，随后用 kitty_read 要 `image/png` 之类），`paste_text` 只作为 action 不可用时的兜底
- **剪贴板确认弹窗（安全）**：`confirm_read_clipboard_cb` 从「自动 confirmed = true」改成真的弹 NSAlert（sheet 优先，无窗口时 modal）。paste 保护命中时显示内容预览 + Paste/Cancel；程序请求读剪贴板（`clipboard-read` 默认 ask，OSC 52 / Kitty read）时显示 Allow/Cancel；客户端带了凭据时（`can_remember`）多一个「Remember for this terminal」勾选框；拒绝走新增的 `ghostty_surface_deny_clipboard_request`
- **OSC 8 / 链接安全（安全）**：移植 Ghostty 1.4 的 `macos/sources/Helpers/UntrustedURL.swift` → `openOwl/Security/UntrustedURL.swift`，并把 `GHOSTTY_ACTION_OPEN_URL` 改成「宿主先认领（文件 → 我们的编辑器），没认领就自己按策略处理，**永远 return true**」。这样 libghostty 的兜底裸 opener（`internal_os.open`）再也不会拿到终端里的字符串。策略：控制符/双向覆盖字符/零宽字符直接拒；`http(s)` 必须有 host；`file` 走真实路径校验（应用包、脚本、可执行位、设备文件全部拒）；自定义 scheme 先弹窗显示目标 + 会启动哪个 App
- **`ghostty_surface_has_selection`（Copy 菜单校验）**：`TerminalNSView` 实现 `NSMenuItemValidation`，用 libghostty 的权威答案决定 Edit > Copy 是否可用，不再自己从 NSScrollView 推测
- **前台进程显示**：`ghostty_surface_foreground_pid` + `proc_pidpath` 得到前台进程名，供远程会话列表（`RemoteControlServer`）显示每个 pane 在跑什么。空闲 shell 不显示（zsh/bash/fish 等过滤掉）。单测覆盖 pid→名字解析与 shell 过滤。状态栏原先在路径/分支后的前台进程 chip（2s 轮询）已在 REQ-011 T1（2026-11-08）随状态栏改版移除

### ssh 与 terminfo（1.4 行为变化）

1.4 把 `ssh-env` / `ssh-terminfo` 从"纯 shell 脚本注入 TERM"改成了**依赖 `ghostty` CLI**：开启这两个 feature 后，zsh/bash/fish 的集成会定义

```zsh
function ssh() { "$GHOSTTY_BIN_DIR/ghostty" +ssh ... -- "$@" }
```

embedder 的 `GHOSTTY_BIN_DIR` 是 app 的 `Contents/MacOS`，里面没有 `ghostty` 可执行文件，于是 **ssh 直接坏掉**：

```
ssh:4: no such file or directory: /Applications/openOwl.app/Contents/MacOS/ghostty
```

结论：openOwl 注入 `GHOSTTY_SHELL_FEATURES` 时**只给 `cursor,sudo,title`**，不要 `ssh-env`/`ssh-terminfo`。副作用是连到没有 `xterm-ghostty` terminfo 的服务器时可能显示异常，处理方式：

```bash
TERM=xterm-256color ssh user@host        # 临时
# 或把 terminfo 装到远端（内置在 app 里）：
infocmp xterm-ghostty | ssh user@host 'tic -x -'   # 需要远端有 tic
```

已经跑着的旧 shell 里 `ssh` 仍是坏函数，`exec zsh`（或开新 tab）即恢复。

### 仍待处理

- `copy-on-select` 在 macOS 上的默认值从 `true` 变成 `none`，依赖「选中即复制」的交互要显式配 `primary`（openOwl 目前跟随上游默认）
- `GHOSTTY_ACTION_SELECTION_CHANGED` 没接：Copy 菜单校验用 `has_selection` 在菜单打开时查询即可，不需要维护选中状态副本
- 新配置项（`vt-window-resize-allowed`、`vt-xt-checksum-report`、`clipboard-write-limit-bytes`、`scrollback-limit-lines`）没做 UI 开关：前两个 1.4 默认就是安全侧（关），用户可直接写 `~/Library/Application Support/com.openowl.app/config` 覆盖

