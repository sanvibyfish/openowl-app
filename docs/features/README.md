# 功能文档索引

## 状态说明

| 状态 | 标识 | 说明 |
|------|------|------|
| 待评审 | 🔵 Draft | 初稿，待讨论确认 |
| 已确认 | 🟢 Ready | 已确认，可进入开发 |
| 进行中 | 🟡 In Progress | 正在开发中 |
| 已完成 | ✅ Done | 已上线（需添加完成日期） |
| 已搁置 | ⏸️ On Hold | 暂时搁置 |

## 文档列表

| 编号 | 名称 | 状态 | 链接 |
|------|------|------|------|
| 001 | libghostty 集成指南 | ✅ Done | [001-libghostty-integration.md](001-libghostty-integration.md) |
| 002 | 终端分屏系统 | ✅ Done | [002-terminal-split.md](002-terminal-split.md) |
| 003 | Git 变更面板 | ✅ Done | [003-git-changes.md](003-git-changes.md) |
| 004 | 文件浏览器 | ✅ Done | [004-file-explorer.md](004-file-explorer.md) |
| 005 | 本地部署服务 | ⏸️ Archived | [archive/FEAT-005-local-deployment.md](../archive/FEAT-005-local-deployment.md) |
| 006 | 项目管理侧边栏（Space Sidebar） | ✅ Done | [006-project-sidebar.md](006-project-sidebar.md) |
| 007 | UI 设计系统（REQ-011 Zed 风格 token） | 🟡 In Progress | [007-ui-design-system.md](007-ui-design-system.md) |
| 008 | 检视面板 + Tab 行 + 终端卡片（原 Right Dock） | ✅ Done | [008-right-dock.md](008-right-dock.md) |
| 009 | 文件日志系统 (AppLogger) | ✅ Done | [009-app-logger.md](009-app-logger.md) |
| 010 | 进程资源异常监控 | 🟡 In Progress | [010-resource-monitor.md](010-resource-monitor.md) |
| 011 | Ghostty 风格终端 AppleScript 控制 | ✅ Done | [011-terminal-applescript.md](011-terminal-applescript.md) |
| 012 | Teammates 面板（Claude swarm 实时视图） | ⏸️ Archived | [archive/FEAT-012-teammates.md](../archive/FEAT-012-teammates.md) |
| 013 | 命令面板（⌘⇧P）与命令注册表 | ✅ Done | [013-command-palette.md](013-command-palette.md) |

## 分类

### 终端 (Terminal)

- [001-libghostty-integration.md](001-libghostty-integration.md) — libghostty 集成方式、C API 桥接、Metal 渲染
- [002-terminal-split.md](002-terminal-split.md) — 多标签 + 二叉树分屏、焦点导航、窗格拖拽
- [011-terminal-applescript.md](011-terminal-applescript.md) — Ghostty 风格对象模型、稳定 ID、surface configuration 与原生 Pane 自动化

### Git

- [003-git-changes.md](003-git-changes.md) — Changes 检视面板（暂存/提交/远程操作/History）与主卡片 diff tab

### 文件系统 (File System)

- [004-file-explorer.md](004-file-explorer.md) — NSOutlineView 文件树、模糊搜索、Git 状态标注

### 部署 (Deployment) — 已下架

- v1.0.8 移除本地部署功能。设计文档归档于 [archive/FEAT-005-local-deployment.md](../archive/FEAT-005-local-deployment.md)，方便未来恢复参考。

### 已下架功能 (Removed)

- v1.1.7 移除 Teammates 面板（Right Dock 第三 tab + Claude/Codex/Pi 会话扫描器）。设计文档归档于 [archive/FEAT-012-teammates.md](../archive/FEAT-012-teammates.md)，方便未来重新评估。

### 基础设施 (Infrastructure)

- [006-project-sidebar.md](006-project-sidebar.md) — Space Sidebar（Home / 仓库标题下的主 checkout 与 worktree，只列活跃仓库）、隐藏标题栏、Worktree 右键操作、持久化
- [008-right-dock.md](008-right-dock.md) — 主列布局：Tab 行（终端 tab、Files / Changes 按钮）、终端卡片、卡片样式的检视面板（InspectorStore）
- [009-app-logger.md](009-app-logger.md) — 文件日志系统，写入 ~/Library/Logs/openOwl/，打包后可查看
- [010-resource-monitor.md](010-resource-monitor.md) — 当前用户进程的内存与 CPU 异常采样、系统通知和告警冷却
- [013-command-palette.md](013-command-palette.md) — `AppCommand` 注册表生成 Terminal / View 菜单，⌘⇧P 命令面板（Spaces / Commands）

## 依赖关系

```
006-project-sidebar ──→ 002-terminal-split
                    ──→ 003-git-changes
                    ──→ 004-file-explorer

002-terminal-split ──→ 001-libghostty-integration
011-terminal-applescript ──→ 001-libghostty-integration
                         ──→ 002-terminal-split
                         ──→ 008-right-dock
010-resource-monitor ──→ 009-app-logger
013-command-palette ──→ 008-right-dock
                    ──→ 004-file-explorer
```

## 更新记录

| 日期 | 说明 |
|------|------|
| 2026-11-24 | 006：Agents 区行多时在区内滚动（最多侧栏高度 40%，行少按内容高度）；Remove Project / Archive Worktree 关闭该 Space 的终端 tab。REQ-005 §4.1：pane 进程退出（`SHOW_CHILD_EXITED`）与 Space 移除时去掉 agent 条目。完整 XCTest 565 tests / 54 suites 通过 |
| 2026-11-14 | 002 / 008：分屏的每个 pane 是独立卡片（参考 Herdr）——终端标签去掉外层卡片，pane 卡片自带头部（标题 / cwd / 分支 / 分屏按钮），头部取代三点手柄作为拖拽源，焦点与远程接管的边框、横幅落在各自卡片上，删除非焦点弱化遮罩；新增 `paneCardFrames(in:gap:)`。完整 XCTest 562 tests / 54 suites 通过 |
| 2026-11-13 | 006：Spaces 与 Settings 之间新增 Agents 区（REQ-005，每个 Claude Code / Codex pane 的状态、任务、时长，点行跳转，“Needs you · ⇧⌘J”）；013：新增 Jump to Agent Needing You（⇧⌘J）；007：新增 `agentTask`、`AppMotion.agentSpinPeriod` / `agentPulsePeriod`；009：新增默认关闭的 `agent-signal` tag。完整 XCTest 558 tests / 54 suites 通过 |
| 2026-11-13 | 006：侧栏改为仓库分组——仓库标题不可选（悬停 `+` Create Worktree、右键仓库级操作），主 checkout（`house` + 分支 + “main” 标签）与 worktree 平级；只列有终端 tab 或含选中 Space 的仓库，不活跃 checkout 收进 “N more worktrees”，不活跃仓库进 “Spaces” 旁 `+` popover；⌃1–9 只给 Home + 活跃 checkout 编号（`SpaceSidebarModel.numberedSpaces`）。013：命令面板仍列全部 Space，⌃ 提示跟随侧栏编号。完整 XCTest 539 tests / 52 suites 通过 |
| 2026-11-08 | 004：REQ-011 T7 Markdown 预览（Source / Preview 切换、⇧⌘V、系统 `AttributedString(markdown:)` 解析 + SwiftUI 渲染、状态栏字数）；013：新增 Markdown Preview 命令；007：新增 `AppMotion.viewMode`。完整 XCTest 535 tests / 52 suites 通过 |
| 2026-11-08 | 新增 013：REQ-011 T6 `AppCommand` 命令注册表（Terminal / View 菜单与 `validateMenuItem` 由它生成）+ ⌘⇧P 命令面板（Spaces / Commands、Quick Open 同款模糊匹配、`>` / `#` 前缀、关闭后焦点归还、140 / 100ms 动效），状态栏提示可点击；007：新增 `paletteSelected` token。完整 XCTest 522 tests / 51 suites 通过 |
| 2026-11-08 | 003：REQ-011 T5 diff 搬进主卡片的 diff tab（`DiffCard`，临时 tab、Open file、Stage file / Unstage file、+N / −N），`GitChangesView` 改为 Changes 检视面板（Staged / Unstaged + 可折叠 History），选择按路径跟随文件；004：`EditorTab.Kind.diff`、磁盘变更横幅 Show diff、⌘P / 双击 / 终端 ⌘ 点击后焦点进编辑器；008：`MainCard` 第三层 `DiffCard`、Tab 行 diff chip、`InspectorStore` 删 diff 详情宽度，状态 🟡 → ✅ Done。完整 XCTest 501 tests / 49 suites 通过 |
| 2026-11-08 | 004：REQ-011 T4 编辑器搬进主卡片——`EditorStore`（原 `FileExplorerView` 的 `@State` 与 tab 操作，session 键与格式不变）+ `EditorCard`；临时 tab（斜体，单击 / ⌘P / 终端 ⌘ 点击打开，双击 / 编辑 / ⌘S 固定，不持久化）、关闭 dirty tab 的 Save / Don't Save / Cancel、磁盘变更横幅（Reload from disk / Keep mine 取代“再按一次 ⌘S 覆盖”）、状态栏 Ln / Col；Files 检视面板只剩文件树。008：Tab 行文件组、`MainCard` 按 `front` 切终端 / 编辑器、`InspectorStore` 删全屏与 Files 编辑器开关。完整 XCTest 500 tests / 49 suites 通过 |
| 2026-11-08 | 008：REQ-011 T3 Right Dock 改为检视面板（`InspectorStore`，Files / Changes，340pt、280–560），新增 Tab 行（`TabStrip`）与终端卡片（`MainCard`），删除 Right Dock Rail / 头部，状态 ✅ Done → 🟡 In Progress（编辑器 / diff 待 T4 / T5 移入卡片）；002：⌘T 在项目可用、⌘1–9 切 tab、⌃1–9 切 Space、接管横幅移到卡片头部下方。完整 XCTest 497 tests / 48 suites 通过 |
| 2026-11-08 | 006：REQ-011 T2 `SpaceSidebar` 替代 Project Rail 与会话列表，窗口改隐藏标题栏（红绿灯在侧栏 48pt 顶部行），free terminal 收敛为唯一的 Home；008：同步 free terminal API。完整 XCTest 487 tests / 47 suites 通过 |
| 2026-11-08 | 007：REQ-011 T1 落地 Zed 风格 token（`AppPalette` 动态亮/暗色、`AppMotion`、布局尺寸）与状态栏改版，状态 🔵 Draft → 🟡 In Progress；010：状态栏显示 openOwl 进程树的 CPU / 内存；001：状态栏前台进程 chip 移除。完整 XCTest 493 tests / 46 suites 通过 |
| 2026-10-06 | 012：Teammates 面板整体移除（Right Dock 回到 Files / Git 两 tab，删除三个扫描器与 17 个单测），文档归档至 `docs/archive/FEAT-012-teammates.md`；004：修复 ⌘P Quick Open 在 Files tab 未打开时按下无反应，以及切换项目后仍展示旧项目结果的问题。完整 XCTest 428 tests / 36 suites 通过 |
| 2026-08-09 | 003/004：Git 阻止 unresolved conflicts 进入 commit/discard-all，Discard All 覆盖非 ignored 嵌套仓库，并保持仓库切换期间 command mutex 与详情错误 provenance；Files 保留部分 cut 失败项的移动语义，并在 rename/move 后重启 pending initial activation。完整 XCTest 419 tests / 35 suites 通过 |
| 2026-08-09 | 003/004：Right Dock Git 增加仓库级 draft 与异步 request ownership，修正 Stage/Discard/Unstage、冲突与路径解析边界；文件 rename/move/delete 与 editor URL state 原子同步，并保护 dirty/missing/collision 场景。完整 XCTest 416 tests / 35 suites 通过 |
| 2026-08-09 | 003：正确解析 Git porcelain v1 新旧 unborn branch header，仅显示真实分支名；空仓库 Git Graph 保持 `No commits yet` 空态且不产生 error banner，detached HEAD 行为不变 |
| 2026-08-09 | 003：Git Graph 改用 `git log -z` + `%x00` 的 7 字段 NUL 协议，避免合法提交标题与旧可见 record marker 碰撞，并保持空 refs、root parents 与分页解析正确 |
| 2026-08-09 | 003：Right Dock Git 以 `git rev-parse` 的真实 root 识别仓库，支持 terminal cwd / Files Open Changes 从外层仓库切换到 submodule 或嵌套仓库，同仓库普通子目录保持当前选择与 diff |
| 2026-08-09 | 004：项目切换同步清理旧 Git/Quick Open 数据，并以 captured project URL 门禁浅扫描提交，防止旧项目结果覆盖新项目 UI |
| 2026-03-16 | 创建索引，补全 001–006 功能文档 |
| 2026-05-07 | 加入 008 Right Dock + 独立 Terminals（实现完成） |
| 2026-05-10 | v1.0.8 下架本地部署，005 文档归档至 docs/archive/ |
| 2026-05-30 | 加入 009 文件日志系统 (AppLogger) |
| 2026-07-16 | 加入 010 进程资源异常监控 |
| 2026-07-24 | 006 项目侧边栏增加失效 worktree 残留目录的安全归档流程 |
| 2026-07-28 | 006/008：左侧改为 Muxy 风格 Project Rail，移除宽 NavigationSplitView 侧栏 |
| 2026-07-30 | 004/006：强化编辑器异步读取提交门禁与交互状态保持，并统一 worktree 归档并发 guard |
| 2026-07-31 | 004/006/008：同步 editor context preflight、持久化保护、Right Dock 常驻与 resize 中断语义 |
| 2026-08-21 | 009：移除 `AppExitMonitor` 与 exit.log 相关章节；补记 `[resize-diag]`/`[keyboard-routing]` 为 UserDefaults opt-in（此前照文档操作会等一个默认构建永不写入的输出），tag 清单补入 `[git]` 与 `[worktree]` |
| 2026-08-21 | 003：Discard All 契约更新为 `reset --hard HEAD`；修正分支管理描述（切换/创建未实现、删除无 UI 路径、Fetch 未接入）；状态与日志命令补齐 `--untracked-files=all` 与 `--all` 两个被漏写的 flag；补记 untracked 500 条截断与图片/二进制 diff；分区数由「三个」更正为实际的两个 |
| 2026-08-21 | 007：索引状态由 ✅ Done 更正为 🔵 Draft —— 文档本体是现状审查与差距分析的提案，无完成记录 |
| 2026-08-09 | 003：补充 Git Graph 分页串行化、刷新 generation 隔离、末行可点击空间、root commit 日志与文件详情，以及 commit diff 加载/空 patch/失败状态契约 |
| 2026-08-09 | 003：补充 commit 切换时折叠/文件选择/滚动状态隔离，以及 quoted UTF-8 路径的统一解码与回归验收 |
| 2026-08-09 | 003：Git Graph 支持展开 commit 修改文件、点击文件定位 diff、展开区域泳道对齐，以及右键复制完整 Commit ID |
| 2026-08-09 | 003：仓库切换原子清理旧 Git 状态，非 Git 目录失败后 refresh 不再恢复旧数据；Git Log 展开文件作为唯一入口，右侧 commit diff 移除重复文件侧栏并使用全宽布局 |
| 2026-08-09 | 加入 011 Ghostty 风格终端 AppleScript 控制（实现与验收完成） |
