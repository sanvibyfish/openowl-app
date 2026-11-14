# REQ-011: Zed 风格界面重构

> 状态：🔵 Draft | 优先级：P1 | 创建日期：2026-11-08
> 正文：https://claude.ai/artifact/VMebyHgaRxWeZrEhduC7Q6
> 备份：R2 待指定 openOwl 私有桶，key `requirements/REQ-011-zed-ui-redesign.html`
> 设计稿：https://claude.ai/artifact/UptuNM3GdYhUfxktzdLHER

## 摘要

把左侧 48pt Project Rail + 会话列表、右侧 Dock + Rail 换成 Zed / Herdr 式布局：
- 宽侧栏 `SpaceSidebar` 列出 Home 和活跃仓库：仓库为组标题，其下主 checkout 与 worktree 平级
- 顶部一行 tab 同时放终端 tab 和文件 / diff tab（两组并排，中间竖线分隔）
- 终端、文件、diff 都显示在带边框的卡片里；右上角 Files / Changes 展开 340pt 检视面板
- 状态栏加 Remote、资源占用、⌘⇧P；新增命令面板
- 远程接管在桌面可见：卡片横幅、侧栏 / tab 图标、状态栏计数、Settings › Remote access

终端内核、Git 服务、文件监听、编辑器引擎（CodeEdit）、AppleScript 对象模型、远程控制协议都不改。不做原生 iOS、GPUI。Agents 区原先不做，2026-11-13 用户决定恢复，按 [REQ-005](REQ-005-terminal-notifications.md) 实现。

## 关键决策

| # | 决策 | 理由 |
|---|------|------|
| 1 | 终端 tab 仍由 `TerminalWorkspaceStore` 持有，文件 / diff tab 由新的 `EditorStore` 持有，Tab 行并排画两组 | AppleScript 依赖终端 tab 模型；不建第三份合并列表 |
| 2 | 编辑器状态从 `FileExplorerView` 的 `@State` 抽到 `EditorStore` | 编辑器要显示在主卡片里，不能再只活在 Dock 中 |
| 3 | 单击打开临时 tab，双击 / 编辑 / ⌘S 固定 | 与 Zed、VS Code 一致 |
| 4 | 磁盘变更用横幅（Reload / Keep mine / Show diff）替代“第二次 ⌘S 覆盖” | 冲突可见，不靠记忆 |
| 5 | 远程接管状态由 `GhosttyAppManager.remoteOwners` 发布，删除 NSTextField 徽标 | SwiftUI 侧栏、tab、状态栏都要读到 |
| 6 | 菜单与命令面板共用 `AppCommand` 注册表 | 单一命令定义 |
| 7 | 远程接管（R1）可先于其他任务在现有界面上线 | 远程需求紧急，且不依赖新布局 |
| 8 | 项目 namespace 也显示 tab 行并允许 ⌘T | 新布局每个 Space 都有 tab |

待确认项（正文 §11）2026-11-08 用户决定“先按建议改，后面再调整”，暂定如下：

| 项 | 暂定 |
|----|------|
| ⌘1–9 | 切当前 Space 的 tab；⌃1–9 切 Space |
| Home | 侧栏只放一个 Home，多个 free terminal 改用 tab |
| Claude 故障提示 | 状态栏右侧琥珀色 chip，右键 Open status page / Dismiss |
| 亮色主题 | 保留 Appearance 设置，token 提供亮色对应值（暗色为基准） |
| 关闭脏 tab | 保存 / 不保存 / 取消 |
| Markdown 预览（T7） | 已定：系统 `AttributedString(markdown:)`（`.full`）解析，按 `presentationIntent` 建块后用 SwiftUI 原生视图渲染；不加依赖、不用 WKWebView |
| R2 备份 | 暂不备份，待指定桶 |

## 关联

- 代码：`App/ContentView.swift`、`Features/Sidebar/*`、`Features/Terminal/TerminalWorkspaceView.swift`、`Features/FileExplorer/FileExplorerView.swift`、`Features/Git/GitChangesView.swift`、`App/RightDockStore.swift`、`Ghostty/GhosttyTerminal.swift`、`Remote/RemoteControlServer.swift`、`Shared/Constants.swift`
- 文档：命令面板见 [FEAT-013](../features/013-command-palette.md)；Markdown 预览见 [FEAT-004](../features/004-file-explorer.md) §3.9；替代 [FEAT-006](../features/006-project-sidebar.md)、[FEAT-007](../features/007-ui-design-system.md)、[FEAT-008](../features/008-right-dock.md) 的界面部分；远程接管见 [REQ-010](REQ-010-remote-session.md)、[FEAT-002 远程会话](../features/002-remote-sessions.md)

## 更新记录

| 日期 | 变更 |
|------|------|
| 2026-11-08 | 初稿 |
| 2026-11-08 | T1 完成：`AppPalette` 换成设计稿 token（亮色为推导值）、`AppMotion`、布局尺寸常量；状态栏改版（Remote、CPU / 内存、Claude 故障 chip、⌘⇧P 提示）。隐藏标题栏未做，随 T2 侧栏一起改 |
| 2026-11-08 | T2 完成：`SpaceSidebar` 替代 `ProjectRail` + `ProjectSessionList`（Home / 项目 / 缩进 worktree、右键菜单、远程手机图标、Settings / Remote access 底部行、220–360 可拖、⌃⌘S 收起）；窗口 `.hiddenTitleBar`，红绿灯垂直居中于 48pt 顶部行，主列顶部行暂时只做拖动窗口与“展开侧栏”（T3 放 tab 行）；free terminal 只剩一个 Home。设置窗口记住当前页（`openowl.settings.section`），“Remote access” 行借此直接打开该页。见 [FEAT-006](../features/006-project-sidebar.md) |
| 2026-11-08 | T3 完成：`TabStrip`（所有 Space 的终端 tab、`+`、Files / Changes 按钮与改动数，终端组后为 T4 预留文件 tab 位置）、`MainCard`（边框、焦点 / 远程光晕、36pt 头部、接管横幅移到头部下方，非焦点 pane 保留紧凑横幅）、`RightDockStore` → `InspectorStore`（`files` / `changes`，旧值 `git` 映射；340、280–560 夹取）；删除 `FreeTerminalTabBar`、`RightDockRail`、`RightDockView`、`RailChrome`；⌘T 在项目可用，⌘1–9 切当前 Space 的 tab，⌃1–9 切 Space，View 菜单 Files ⌘⇧E / Changes ⌘⇧G。过渡：编辑器 / diff 仍在面板内，显示时面板放宽到主列 55% 并在 Tab 行提供全屏按钮，T4 / T5 删除。见 [FEAT-008](../features/008-right-dock.md) |
| 2026-11-08 | T4 完成：`EditorStore`（编辑器状态与 tab 操作从 `FileExplorerView` 原样迁出，`openowl.fileExplorer.editorSessions.v1` 键与格式不变，context approver 与 ⌘Q 未保存名称随之迁移）+ `EditorCard`（面包屑头部、Edited、⌘S 提示、错误横幅、磁盘变更横幅）；主卡片按 `front` 切终端 / 编辑器，两者常驻；Tab 行文件 chip（语言标记、临时 tab 斜体、未保存圆点、双击固定）；关闭脏 tab 弹 Save / Don't Save / Cancel；Keep mine 授权下一次 ⌘S 覆盖（取代“第二次 ⌘S 覆盖”），磁盘再变则授权作废；⌘S / ⌘W 在文件 tab 在前时作用于编辑器，⌘T / ⌘1–9 切回终端；状态栏 `Ln X, Col Y · 语言 · UTF-8 · LF`；Files 面板只剩文件树 + 头部，删 editor-only 模式、`isFullscreen`、`filesShowsEditor` / `filesShowsTree`（启动时清除旧键）。Show diff 按钮待 T5。见 [FEAT-004](../features/004-file-explorer.md) §3.8、[FEAT-008](../features/008-right-dock.md) |
| 2026-11-08 | T5 完成：`DiffCard`（从 `GitChangesView` 原样迁出 diff 面板、commit 分段、图片 diff、`splitDiffByFile`；头部文件名 / 目录 · 分区 / +N −N / Open file / Stage file；只有 unified，原代码没有 side-by-side，所以不放 Unified / Split 开关）；`EditorTab.Kind.diff(DiffTarget)`，`EditorStore.openDiff` 以临时 tab 打开（diff 永远是临时 tab、不可固定、最多一个、不持久化）；`GitChangesView` 改为 Changes 检视面板（头部分支 · ↑N、Pull / Push / 刷新，提交框 `Commit N files`，Staged / Unstaged + 可折叠 History），点改动或 commit 文件打开 diff tab 并高亮，点 commit 关闭 diff tab（store 的唯一选择归 commit）；暂存后 diff 跟随文件；删 HSplitView 与 diff 开关、`gitShowsDiff` / `minWidthWithDetail` / `showsDetailForActiveTab`，启动时清除 `openowl.rightDock.git.showsDiff`；Files Open Changes 与磁盘变更横幅 Show diff 打开 diff tab（横幅打开的是 git diff，缓冲区对磁盘的 diff 没有来源）；⌘P / 树双击 / 终端 ⌘ 点击后焦点进编辑器。见 [FEAT-003](../features/003-git-changes.md) §3.6、[FEAT-008](../features/008-right-dock.md) |
| 2026-11-08 | T6 完成：`App/AppCommand.swift` 命令注册表（标题、快捷键、可用条件、执行动作），Terminal / View 菜单与 `validateMenuItem` 改为由它生成，原菜单项与快捷键不变，View 菜单新增 Command Palette…（⇧⌘P）；仅面板命令 Create Worktree（活动项目或其 worktree 的根项目）、Remote Access Settings、Settings。⌘⇧P 命令面板（`CommandPaletteStore` + `CommandPalettePanel`，照 `QuickOpenPanel` / `QuickOpenField` 写）：Spaces / Commands 两组、Quick Open 同款模糊匹配、有输入时得分最高的组在前、`>` 只搜命令、`#` 只搜 Spaces、140ms 出现 / 100ms 淡出（减弱动态效果时只淡入淡出）、关闭后焦点回到终端或编辑器；Esc 先关命令面板再关 Quick Open；状态栏提示可点击。没有实现“在新 pane 中执行”，底栏不放 ⌘↵ 提示。快捷键文字按 macOS 菜单顺序显示（⇧⌘P）。见 [FEAT-013](../features/013-command-palette.md) |
| 2026-11-08 | T7 完成：§11 Markdown 预览引擎定为系统 `AttributedString(markdown:)`。Markdown 文件 tab 头部 Source / Preview 分段控件 + ⇧⌘V（View › Markdown Preview、命令面板），模式按 tab 记、只在本次运行内有效、新 tab 从 Source 开始；`MarkdownPreview.swift` 把解析结果建成块（标题、段落、列表、代码块、引用、分隔线、GFM 表格、HTML 块按源码、图片只显示 alt）再用 SwiftUI 渲染（720 宽阅读排版，140ms 淡入淡出）；源码编辑器常驻在预览下面，撤销与光标保留；reload / 编辑后 150ms 去抖重渲染并保留滚动位置；链接走终端同一套 `GhosttyOpenURLPolicy`；状态栏 `Markdown · N words`。不渲染：任务列表复选框、行内 HTML、脚注、公式、代码高亮、行内代码边框。见 [FEAT-004](../features/004-file-explorer.md) §3.9 |
| 2026-11-13 | 侧栏改为仓库分组（用户确认）：仓库标题不可选（悬停 `+` = Create Worktree，右键仓库级操作），主 checkout（`house` + 分支 + “main” 标签）与 worktree 平级；只列有终端 tab 或含选中 Space 的仓库，不活跃 checkout 收进 “N more worktrees”，不活跃仓库进 “Spaces” 旁 `+` popover（Open Folder… + Inactive）；⌃1–9 只给 Home + 活跃 checkout 编号，命令面板 `#` 仍列全部。见 [FEAT-006](../features/006-project-sidebar.md) |
| 2026-11-13 | 侧栏去掉 “N more worktrees” 折叠：活跃仓库下列出全部 checkout（用户反馈） |
| 2026-11-13 | 侧栏主 checkout 去掉 “main” 标签，只用图标区分（用户反馈） |
| 2026-11-13 | 恢复 Agents 区（用户决定）：侧栏 Spaces 与 Settings 之间的 Agents 区、⇧⌘J、状态栏 `N working · N needs you`、tab chip 状态字形，状态按实测终端信号推导，见 [REQ-005](REQ-005-terminal-notifications.md)、[FEAT-006](../features/006-project-sidebar.md) |
| 2026-11-14 | 分屏的每个 pane 是独立卡片（用户决定，参考 Herdr）：终端标签不再有外层卡片，每个 pane 一张圆角卡片、自带 36pt 头部（图标 + pane 标题 + cwd + 放得下才显示的分支 + 作用于该 pane 的分屏按钮），卡片间 10pt，分割线热区在间距里；头部取代三点手柄作为拖拽源（单击聚焦、双击放大 / 还原、拖动重排）；焦点 pane 的卡片强调色边框 + 光晕，删除非焦点弱化遮罩；远程接管的青色边框与横幅落在被接管 pane 的卡片上；编辑器 / diff 仍用一张主卡片。见 [FEAT-002](../features/002-terminal-split.md)、[FEAT-008](../features/008-right-dock.md) §3.7 |
