# FEAT-013: 命令面板（⌘⇧P）与命令注册表

> 状态：✅ Done | 创建日期：2026-11-08 | 完成日期：2026-11-08

---

## 1. 功能概述

REQ-011 T6。一份命令注册表 `AppCommand.all` 同时生成菜单栏的 Terminal / View 菜单和 ⌘⇧P 命令面板：标题、快捷键、可用条件、执行动作只写一次。命令面板是浮在主窗口上方的搜索框，列出 Spaces（切换）和当前可用的命令（执行），模糊匹配沿用 Quick Open。

## 2. 用户流程

1. 按 ⌘⇧P（终端、编辑器、文本框有焦点时都可以），或点状态栏右侧 `⇧⌘P Commands`，或菜单 View › Command Palette…。面板在窗口顶部下方 112pt 出现（140ms：上移 4pt、0.98 → 1 缩放、淡入）。
2. 输入关键字：两组结果 **Spaces**（全部 Space，包括侧栏隐藏的不活跃仓库 / checkout；顺序：Home、主 checkout、worktree）和 **Commands**（只列当前可用的命令，右侧显示快捷键）。匹配到的字符高亮。
   - 输入为空：Spaces 在前，组内保持侧栏 / 菜单顺序。
   - 有输入：组内按得分排序，得分最高的那一组排在前面，所以 ↵ 总是执行最佳匹配。例：输入 `split` 只剩 Commands 组，第一行是 Split Right。
   - 前缀 `>` 只搜命令，`#` 只搜 Spaces。
3. ↑ / ↓ 移动选中（循环），↵ 或点击执行。Space 行 = 切到该 Space 并把终端放到卡片前面（同 ⌃1–9）；命令行 = 执行该命令。
4. Esc、点面板外关闭（100ms 淡出）。关闭后键盘焦点回到打开前的位置（终端 pane 或编辑器）；如果执行的命令自己移动了焦点（分屏、切 Space、Quick Open），以命令为准。

开启“减弱动态效果”时出现 / 消失都只是淡入淡出。

### 2.1 命令清单

| 命令 | 菜单 | 快捷键 | 可用条件 |
|------|------|--------|---------|
| New Tab（面板：New Terminal Tab） | Terminal | ⌘T | 有活动 Space，且终端有焦点或文件 tab 在前 |
| Close Tab | Terminal | ⌘W | 文件 tab 在前：有文件 / diff tab；否则终端有焦点 |
| Split Right / Split Down | Terminal | ⌘D / ⇧⌘D | 终端有焦点 |
| Maximize Pane（放大时 Restore Pane） | Terminal | ⇧⌘↩ | 终端在前 |
| Find...（面板：Find in Terminal） | Terminal | ⌘F | 终端在前 |
| Focus Left / Right / Up / Down（面板：Focus Pane …） | Terminal | ⌘← ⌘→ ⌘↑ ⌘↓ | 终端有焦点且当前 tab 多于一个 pane |
| Terminal（面板：Show Terminal） | View | — | 总是 |
| Files / Changes（面板：Toggle Files / Changes Panel） | View | ⇧⌘E / ⇧⌘G | 总是 |
| Quick Open（面板：Quick Open File） | View | ⌘P | 总是 |
| Command Palette… | View | ⇧⌘P | 总是（面板里不列它自己） |
| Toggle Sidebar | View | ⌃⌘S | 总是 |
| Markdown Preview（面板：Toggle Markdown Preview） | View | ⇧⌘V | Markdown 文件 tab 在前（不是 diff），文本已读入，不是大文件模式；见 [FEAT-004](004-file-explorer.md) §3.9 |
| Jump to Agent Needing You | View | ⇧⌘J | 有 agent pane 在等你（REQ-005）；跳到等得最久的那个（Space → tab → pane，终端在前）。没人等时禁用，⇧⌘J 照常交给终端 |
| Create Worktree | 仅面板 | — | 活动 Space 是项目或其 worktree，根项目已有分支前缀且没有正在创建的 worktree；建在根项目上 |
| Remote Access Settings | 仅面板 | — | `RemoteAccess.isEnabled`（1.2.0 关闭，不出现）；打开 Settings 并停在 Remote access 页 |
| Settings | 仅面板 | ⌘,（Settings 窗口自带） | 总是 |

“终端有焦点”= 终端在卡片前面且 first responder 是 `TerminalNSView`（菜单）。在命令面板里只要求终端在前——面板关闭时会把键盘还给原来的位置，命令是用户明确选的，不存在“抢文本框快捷键”的问题。

## 3. 技术实现

### 3.1 注册表 `App/AppCommand.swift`

- `AppCommand`：`id`、`title`（菜单）、`paletteTitle`、`systemImage`（面板行图标）、`shortcut`、`menu`（`.terminal` / `.view` / nil = 仅面板）、`group`（同一菜单里不同 group 之间插分隔线）、`isEnabled(AppCommandState)`、`perform(AppCommandContext)`。`AppCommand.all` 的顺序就是菜单顺序。
- `AppCommand.Shortcut`：`key`（NSMenuItem key equivalent）+ `modifiers`；`display` 按菜单顺序 ⌃⌥⇧⌘ 生成（状态栏提示也读它）；`matches(characters:flags:)` 忽略 caps lock / numeric pad 位。
- `AppCommandState`：可用条件依赖的全部值（`front`、`terminalFocused`、`hasSpace`、`editorHasClosableTab`、`activeTabPaneCount`、`isPaneMaximized`、`canCreateWorktree`、`canToggleMarkdownPreview`），规则因此是纯函数。
- `AppCommandContext`：命令作用的 store（workspace、editor、inspector、projects、palette）和 SwiftUI 的 `OpenSettingsAction`。`state(terminalHasKeyboard:)` 从 store 读出状态；`closeCurrentTerminal()` 是 Close Tab 与 ⌘W 键盘路径共用的关闭逻辑。

### 3.2 菜单 `App/AppDelegate.swift`

- `installTerminalMenu` / `installViewMenu` 用 `menuItems(for:)` 从注册表生成菜单项：action 统一是 `menuPerformCommand(_:)`，`representedObject` 存命令 id。View 菜单仍插到 SwiftUI 自带 View 菜单的顶部，`applicationDidBecomeActive` 幂等重装不变。
- `validateMenuItem` 按 id 找到命令，用 `context.state(terminalHasKeyboard: firstResponder is TerminalNSView)` 设置标题（Restore Pane）并返回 `isEnabled`。Debug 菜单不在注册表里，照旧。
- 键盘监听 `handleLocalKeyDown` 的按键行为不变，只多两处：Esc 先关命令面板，再关 Quick Open，最后才走终端回落；⌘⇧P（读注册表里的快捷键）在任何焦点下打开面板，不依赖 SwiftUI 可能重建掉的 View 菜单项。⌘W 改调 `AppCommandContext.closeCurrentTerminal()`。

### 3.3 面板

- `Features/Palette/CommandPaletteStore.swift`：`isPresented`、`query`（变化时选中归零）、`selection`（扁平行下标，`moveSelection` 循环）。`present()` 记下 key window 和 first responder（文本框记字段本身而不是共享的 field editor——面板自己的输入框也用它），`dismiss()` 把 first responder 还回去。纯函数：`parse`（前缀）、`sections`（过滤 + 排序，匹配器是 `FileExplorerStore.fuzzyMatch`）、`spaceItems(_:numbered:)`（⌃1–9 提示按侧栏 `SpaceSidebarModel.numberedSpaces` 的编号，侧栏隐藏的 Space 没有提示）、`commandItems`（可用命令，去掉 Command Palette 自己）。
- `Features/Palette/CommandPalettePanel.swift`：照 `QuickOpenPanel` 写，输入框复用 `QuickOpenField`（AppKit `NSTextField`，主动抢 first responder，↑ / ↓ / ↵ / Esc 走 `doCommandBy`；新增 `fontSize` 参数，面板用 15pt）。规格：最大宽 620、`overlay` 底、`chipBorder` 1pt 边、圆角 12、大阴影；输入行 48（放大镜、占位 “Run a command or jump to a space…”、`esc` kbd）；分组标题 12/500 muted；行高 34（18×18 图标块、标题、12pt faint 提示、kbd 快捷键），选中底色 `AppPalette.paletteSelected`（#263247）；底栏 34（“↑↓ to move · ↵ to run” / “> commands · # spaces”）。没有实现“在新 pane 中执行”，所以底栏不放 ⌘↵ 提示。
- `ContentView`：顶部 overlay，背板与面板是 ZStack 的两个独立子视图，面板带非对称 transition（插入：offset + scale + opacity，减弱动态效果时只 opacity；移除：opacity），动画按 `isPresented` 取 `AppMotion.paletteIn` / `paletteOut`。
- `openOwlApp` 创建 `CommandPaletteStore` 注入环境，并把它和 App 级 `@Environment(\.openSettings)` 交给 `AppDelegate`。
- `StatusBarView`：`⇧⌘P Commands` 提示改为按钮，点击打开面板。

## 4. 注意事项

- 新命令只加到 `AppCommand.all`；需要进菜单就给 `menu`，键盘监听里另有入口的（⌘T / ⌘W / ⌘D / ⌘F / ⌘ + 方向键 / ⇧⌘↩）要让 `isEnabled` 与监听里的守卫保持一致——菜单 key equivalent 被启用时会先于终端吃掉按键。
- 面板里 Space 的执行与 ⌃1–9 相同：`editor.focusTerminal()` 后 `projects.activate(namespace)`；有未保存文件时由 `ProjectStore` 的 context approver 决定能否切换。
- Esc 的优先级：命令面板 → Quick Open → 终端搜索（仅终端在前；文件 tab 在前时 Esc 交给编辑器）→ 终端回落。

## 5. 相关需求

- [REQ-011 Zed 风格界面重构](../requirements/REQ-011-zed-ui-redesign.md)（T6，验收 A11）
- [FEAT-008 检视面板 + Tab 行 + 终端卡片](008-right-dock.md)、[FEAT-004 文件浏览器（Quick Open）](004-file-explorer.md)

## 6. 更新记录

| 日期 | 说明 |
|------|------|
| 2026-11-13 | 侧栏只列活跃仓库后：Spaces 组仍列全部 Space（不活跃的仓库从这里也能到达），⌃1–9 提示改按侧栏编号；Space 行图标的 `.project` 改名 `.mainCheckout` |
| 2026-11-13 | REQ-005：新增 Jump to Agent Needing You（View 菜单，⇧⌘J），`AppCommandState.hasAgentNeedingYou`；`AppCommandContext` 新增 `agents` 与 `activatePane(_:)`（侧栏 Agents 行共用） |
| 2026-11-08 | REQ-011 T7：新增 Markdown Preview（View 菜单，⇧⌘V，面板 “Toggle Markdown Preview”），`AppCommandState.canToggleMarkdownPreview` |
| 2026-11-08 | 创建：REQ-011 T6 `AppCommand` 注册表生成 Terminal / View 菜单与 `validateMenuItem`；⌘⇧P 命令面板（Spaces / Commands、模糊匹配、`>` / `#` 前缀、焦点归还、140 / 100ms 动效）；状态栏提示可点击。新增 `AppCommandTests`、`CommandPaletteTests` |
