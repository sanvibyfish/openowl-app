# FEAT-006: 项目管理侧边栏（Space Sidebar）

> 状态：✅ Done | 创建日期：2026-01-10 | 完成日期：2026-03-14 | 布局改版：2026-07-28、2026-11-08（REQ-011 T2）、2026-11-13（仓库分组）

---

## 1. 功能概述

项目导航 + free terminal（Home）入口。**2026-11-08 起（[REQ-011](../requirements/REQ-011-zed-ui-redesign.md) T2）UI 改为 Zed 风格宽侧栏 `SpaceSidebar`**（默认 260pt，可拖 220–360pt，可收起），替代 48pt 的 `ProjectRail` 与 210pt 的 `ProjectSessionList`。窗口改为隐藏标题栏，红绿灯落在侧栏顶部 48pt 行内。

能力不变：添加/移除项目、切换活跃项目、Git Worktree 管理、分支前缀自动检测、持久化 `~/.openowl/openowl.json`。Claude incident 提醒已移到状态栏（见 [REQ-006](../requirements/REQ-006-claude-status-sidebar.md)）。

## 2. 用户流程

1. **添加 / 重新打开项目**: 侧栏 “Spaces” 标签右侧 `+` 弹出 popover：第一项 “Open Folder…” 打开文件夹选择器，其下 “Inactive” 列出侧栏当前没列出的仓库，点一个即激活它
2. **两级列表**: 仓库是组标题（monogram + 项目名，12/500 muted，不可选中、没有选中背景），其下同一缩进列出它的 checkout：主 checkout（`house` 图标 + 当前分支 `lastBranch`，分支未知时显示项目名；只靠图标区分，不加文字标签）和各 worktree（分支图标 + 分支名）。主 checkout 与 worktree 平级
3. **只列活跃的仓库**: 列表 = Home + 至少有一个 checkout 开着终端 tab（`TerminalWorkspaceStore.hasTabs(for:)`）或包含当前选中 Space 的仓库。列出的仓库下面列出它的全部 checkout（主 checkout 和所有 worktree，包括没开终端的）。其他仓库只在 `+` popover 和命令面板 `#` 里
4. **切换 Space**: 点 Home、主 checkout 或 worktree 行，终端 / Git / 文件浏览器同步切换；选中背景以 `matchedGeometryEffect` 滑到新行（`AppMotion.selection`，减弱动态效果时改为淡入淡出）
5. **Home**: 列表第一行（monogram `~`），即唯一的 free terminal namespace；要多个 shell 就在 Home 里开 tab（⌘T）
6. **Worktree**: 悬停仓库标题显示 `+`（Create Worktree，`branchPrefix` 缺失或创建中时禁用；新 worktree 创建后自动选中，创建中标题右侧显示进度）
7. **右键菜单**: 仓库标题 Create Worktree / Copy Path / Reveal in Finder / Remove Project（只从列表移除，不删磁盘文件；连同它的 worktree 一起，这些 Space 里的终端 tab 全部关闭）；主 checkout 行 Copy Path / Reveal in Finder；worktree 行 Rename Branch… / Copy Path / Reveal in Finder / Archive Worktree（成功后关闭该 worktree 的终端 tab）；Home 行没有菜单
8. **远程接管**: 某个 Space 里任一 pane 被远程 `openowl` 客户端接管（`GhosttyAppManager.remoteOwners`）时，该行名字后显示青色手机图标
9. **Agents 区**（REQ-005，2026-11-13 起）: Spaces 列表下方、Settings 上方。每个跑着 Claude Code / Codex 的 pane 一行：状态字形（工作中 = accent 旋转弧，等你 = 呼吸的琥珀点，做完 = 绿勾，空闲 = 灰空心圈）、agent 名、“仓库 · 分支”（Home 的 pane 显示 “Home”）、下一行任务说明（agent 标题里的话题 / 任务，没有就不显示）、右侧在当前状态的时长（`now` / `4m` / `2h` / `3d`，15s 刷新）。排序：等你 → 工作中 → 做完 → 空闲，同状态内等得久的在前。点一行 = 切到那个 pane 的 Space、tab 和 pane，终端到前面。有 agent 在等时标题右侧显示琥珀色 “Needs you · ⇧⌘J” chip，点它等同 ⇧⌘J（跳到等得最久的）。没有 agent 时显示 “No agents. Claude Code and Codex panes show up here.”。行少时区块按内容高度；行多时最多占侧栏高度的 40%，超出部分在区内滚动（“Agents” 标题和 chip 不随之滚动），Spaces 列表占剩下的高度、自己滚动。状态怎么判断、什么时候行会消失见 [REQ-005](../requirements/REQ-005-terminal-notifications.md) §4
10. **底部**: “Settings” 打开设置窗口；“Remote access” 打开设置并定位到 Remote access 页，右侧显示 `Ready` 或 `N attached`（青色）。1.2.0 起 `RemoteAccess.isEnabled` 关闭，这一行不显示（见 [FEAT-002](002-remote-sessions.md)）
11. **顶部**: 红绿灯、owl 标志 + “openOwl”、搜索按钮（Quick Open，同 ⌘P）、收起侧栏按钮
12. **收起 / 展开**: 顶部按钮、View › Toggle Sidebar（⌃⌘S）；收起后主列顶部行给红绿灯留位，并显示“展开侧栏”按钮。动画 `AppMotion.sidebar`
13. **调宽**: 拖侧栏右边缘，220–360pt
14. **关闭 checkout**: `Cmd+W` 关掉某 checkout 最后一个终端（`.projectEmptied`）→ 选中态切回 Home，仓库没有任何 checkout 有 tab 或被选中时，整组从列表消失，回到 `+` popover

## 3. 技术实现

### 3.1 数据模型

```swift
struct ProjectItem: Identifiable, Hashable, Codable {
    let id: String           // UUID
    let path: String         // 标准化绝对路径
    var name: String         // 显示名（目录名）
    var worktreeOf: String?  // 父项目 ID（nil = 根项目）
    var worktreeBranch: String?
    var lastBranch: String?  // 最后已知分支
    var branchPrefix: String? // GitHub 用户名 / 自定义前缀
}
```

### 3.2 持久化

```json
// ~/.openowl/openowl.json
{
  "projects": [ ... ],
  "activeProjectId": "..."
}
```

- Pretty-printed + sorted keys，方便人工查看和调试
- Atomic 写入防止损坏
- 启动时从 UserDefaults 一次性迁移（旧版兼容）
- 路径验证: `isReasonableProjectPath()` 要求 ≥3 个路径组件
- 去重: `uniqued()` 基于标准化路径
- `openowl.json` 无法读取/解码时先改名隔离；隔离成功后异步提示备份路径，并以空项目列表继续启动
- 隔离失败时异步告警，将本 session 的 `ProjectStore` 标记为只读；后续 `persist()` 全部拒绝，原始 `openowl.json` 保持不变
- 测试宿主的默认 store 路径位于独立临时目录，避免单元测试读写真实 `~/.openowl/openowl.json`

### 3.3 Worktree 支持

```
ProjectStore
  ├── addWorktreeProject(parentID, path, branch)
  ├── removeWorktreeProject(id)  → 回退到父项目
  └── renameWorktreeProject(id, newBranch)

GitService
  ├── addWorktree(branch, dirName)  → ~/.openowl/workspace/projects/{name}/{slug}
  ├── listWorktrees()
  └── removeWorktree(path)
```

Worktree 目录统一存放在 `~/.openowl/workspace/projects/` 下。

归档 worktree 会先进入进度态并禁用重复点击。openOwl 先以父仓库的 `git worktree list --porcelain` 判断当前登记状态：

- 仍登记为 worktree **且目录仍存在**：检查未提交修改，再执行 `git worktree remove --force`。**未提交检查本身失败时 fail-closed** —— 提示用户并取消归档，绝不在「不知道有没有脏改动」的状态下走 `--force`（git 超时、`index.lock` 被占用、仓库损坏都会走到这条路径）。目录存在性是检查的前置条件：git 无法在不存在的工作目录下运行，少了这个前置判断，抛错会落进 fail-closed 分支，让下面那条「路径已不存在」的清理路径永远无法到达
- `git worktree remove --force` 本身失败时：git 会**先删除 worktree 登记（gitdir）再删目录**，所以目录删不掉时 worktree 实际已注销、只剩一个孤儿文件夹。openOwl 先清掉整棵目录树下 Finder 随手丢的 `.DS_Store`（不只根目录，`--force` 也会因它们失败）并重试一次；仍失败则**以实际登记状态而非 git stderr 文案为准**（文案随版本/语言变化）判断：若登记仍在说明 git 在丢弃任何东西之前就拒绝了，保持 fail-closed 抛出错误；若登记已消失说明 worktree 状态已被 git 丢弃，按下方「路径存在但未登记」路径处理，由用户决定是否移入废纸篓——绝不静默删整棵树。目录内只读文件/目录（如 CocoaPods `Pods/`）是常见触发原因
- 路径已经不存在：直接清理侧边栏中的失效记录
- 路径存在但未登记：不再调用 `git worktree remove`；提示用户选择将残留目录移到废纸篓或保留

归档入口（`WorktreeArchive.archive`）使用 `ProjectStore` 中按 worktree ID 记录的 in-flight guard。相同 worktree 的重复归档会在业务入口拒绝，菜单显示 `Archiving...` 并禁用；不同 worktree 可独立归档。成功、失败或用户取消后都会释放 guard，允许后续重试。

若归档目标是当前 active worktree，会在任何 `await`、创建 `GitService`、执行 Git 命令或移动文件前先调用 editor context preflight，并同步切到 parent。dirty buffer 保存失败时归档直接取消，不产生 Git/文件副作用；归档 in-flight 期间该 worktree 不可重新激活。

只有 Git 删除成功、路径确认不存在，或用户明确将残留目录移到废纸篓后，才会从 openOwl 项目列表移除。失败或选择保留时继续保留侧边栏条目，避免界面状态与磁盘/Git 状态不一致。

### 3.4 分支前缀

`branchPrefix` 用于 `BranchNameGenerator` 生成分支名（如 `sanvi/calm-vale`）。
- 自动检测: 解析 `git remote get-url origin` 提取 GitHub 用户名
- 回退: `NSFullUserName()` 转小写去空格
- 缓存在 ProjectItem 上，persist 后不再重复检测
- **触发点是 `activeProjectID` 的 `didSet`，不是各个调用点**。全类共 13 处赋值，其中最要紧的是隐式的那几处——删除项目会回落到另一个 root、删除 worktree 会回落到父项目。挂在调用点上必然漏掉它们，那些路径到达的项目会保持 `branchPrefix == nil`，「Create Worktree」永久禁用

### 3.5 项目隔离

切换 `activeProjectID` 时触发全局状态同步：
- 终端：只显示该项目的标签
- Git：切换到该项目的仓库
- 文件浏览器：切换到该项目的目录

### 3.6 Claude 异常提醒

已移到状态栏右侧琥珀色 chip（REQ-011 T1），见 [REQ-006](../requirements/REQ-006-claude-status-sidebar.md)。

### 3.7 布局（Space Sidebar）

```
openOwl/Features/Sidebar/
├── SpaceSidebar.swift     # 侧栏 UI + SpaceRow（Space 行模型、远程 namespace 映射）+ SpaceSidebarModel（分组 / 隐藏 / 编号）
├── WorktreeActions.swift  # WorktreeArchive / WorktreeAlert / createWorktreeReportingFailure / promptRenameWorktree
├── ProjectStore.swift     # 数据 / 持久化 + worktree 创建与归档的进行中状态
└── BookmarkStore.swift
openOwl/Features/Agents/
├── AgentStatusStore.swift # 信号 → per-pane agent 状态（REQ-005）
└── AgentsSection.swift    # 侧栏 Agents 区 + AgentStatusGlyph（tab chip 共用）
openOwl/App/
├── ContentView.swift      # 侧栏 │ 主列（顶部行 + 终端 / Dock）
└── WindowChrome.swift     # 隐藏标题栏：红绿灯定位、拖动窗口区域
```

worktree 的创建与归档流程都住在 `ProjectStore`，视图只调用它 —— 视图各自持有进行中状态会让并发的 `git worktree add` 撞上 `index.lock`。异步创建在首个 Git 副作用前执行 editor context preflight；Git 成功后先将新 worktree 登记为 inactive，真正激活时再次审批。任何 pane/context veto 都保持当前项目与 terminal namespace 不变。

窗口结构（`ContentView`）：

```
┌───────────────┬──────────────────────────────┐
│ ●●● openOwl ⌕◧│ TabStrip 48pt  tabs + Files Chg│
│ Spaces       +├──────────────────┬───────────┤
│ ~ Home        │ MainCard         │ Inspector │
│ A app        +│ (header + 终端)   │ (Files /  │
│   ⌂ feat  main│                  │  Changes) │
│   ⑂ dev/x     │                  │           │
│   › 2 more wt │                  │           │
│ ───────────── │                  │           │
│ Agents  Needs │                  │           │
│ ◌ Claude Code │                  │           │
│ ───────────── │                  │           │
│ Settings      │                  │           │
│ Remote  Ready │                  │           │
├───────────────┴──────────────────┴───────────┤
│ StatusBar                                     │
└───────────────────────────────────────────────┘
```

- 仓库标题（`RepositoryHeader`）：高 28、上方多留 6，18×18 monogram（色相 hash 使用 `magnitude` 计算 palette 索引，`Int.min` 不会溢出）+ 项目名 12/500 `textMuted`；不是 Button，不参与选中；悬停显示 26×26 `+`（Create Worktree），创建中换成进度
- checkout 行（`SpaceRowView`）：高 32、圆角 7、左缩进 34；主 checkout `house` 图标 + `SpaceRow.sidebarTitle`（`lastBranch ?? 项目名`）；worktree 分支图标 + 分支名；选中行背景 `AppPalette.selected`、文字 `textPrimary`，其余 `textRowIdle`，悬停 `AppPalette.hover`。Home 行左缩进 8、monogram `~`
- 行模型 `SpaceRow.rows(homeID:orderedProjects:)`：全部 Space，Home 在前，之后按 `ProjectStore.orderedProjectTabs`（每个主 checkout 后跟它的 worktree）；命令面板用它，所以面板列出侧栏隐藏的 Space
- 侧栏模型 `SpaceSidebarModel`（`current(projects:workspace:)`）：`groups`（每个活跃仓库的全部 `checkouts`）、`inactiveRepositories`（`+` popover）、`numberedSpaces`（Home + 各组全部 checkout，即 ⌃1–9 的编号；仓库标题不编号）。活跃 = `hasTabs(for:)` 或等于 `ProjectStore.activeKind`；两个 store 都是 `@Observable`，tab 开关、选中变化时列表自动刷新
- 点击行 = `ProjectStore.activate(namespace)`，项目走 `activateProject`，同样经过 editor context 审批（有未保存文件时先保存，失败则不切换）
- 远程图标：`SpaceRow.remoteNamespaces` 把 `remoteOwners` 的 paneID 经 `TerminalWorkspaceStore.location(of:)` 映射到 namespace
- **隐藏标题栏**：`WindowGroup` 用 `.windowStyle(.hiddenTitleBar)`，`ContentView` 忽略顶部安全区，侧栏头部和主列顶部行从窗口顶边开始。`TrafficLightsPositioner` 把标题栏容器拉高到 48pt 并把三个按钮垂直居中（窗口 resize、退出全屏后 AppKit 会重排标题栏，届时重新定位）；侧栏头部左侧留 78pt 给红绿灯。内容盖住了标题栏，所以拖动窗口靠 `WindowDragArea`（侧栏头部、主列顶部行的空白处），双击按系统设置缩放 / 最小化
- 主列顶部行是 Tab 行（`TabStrip`，REQ-011 T3）：终端 tab、Files / Changes 按钮，空白处拖动窗口，侧栏收起时显示“展开侧栏”按钮；见 [FEAT-008](008-right-dock.md)
- Agents 区（`AgentsSection`）：读 `AgentStatusStore.panes`，只列 `location(of:)` 还找得到的 pane；行内边距 8、圆角 7、悬停 `AppPalette.hover`；agent 名 13/500 `textPrimary`，“仓库 · 分支” 12 `textFaint`（仓库取 worktree 的根项目名，分支取 `worktreeBranch` / `lastBranch`），任务 12 `agentTask`，时长 11 `textFaint`；字形 `AgentStatusGlyph`（12pt，tab chip 用 9pt）。点行走 `AppCommandContext.activatePane`（不同 Space 先 `ProjectStore.activate`，再 `selectPane`，`EditorStore.focusTerminal`），“Needs you” chip 直接执行 `AppCommand.jumpToAgent`。行放在 `ScrollView` 里，`.frame(maxHeight:)` + `.fixedSize(vertical:)`：理想高度就是行的总高，上限 `AgentsSection.maxListHeightFraction`（0.4）× 侧栏高度（`SpaceSidebar` 用 `GeometryReader` 量出）；标题行在滚动区外。2026-11-24 前不滚动、靠 Spaces 列表让高度，agent 一多 Spaces 被挤没、多出的行被截掉（用户反馈）
- ⌃1–9 激活 `numberedSpaces` 第 N 个 Space（Home = 1，之后按侧栏顺序的活跃 checkout），与侧栏点击走同一个 `activate`；命令面板 Space 行的 ⌃ 提示用同一编号，侧栏隐藏的 Space 不显示快捷键

### 3.8 持久化的界面状态（UserDefaults）

| 键 | 说明 |
|----|------|
| `openowl.ui.sidebarVisible` | 侧栏是否显示，默认 `true` |
| `openowl.ui.sidebarWidth` | 侧栏宽度，默认 260，读出时夹到 220–360 |
| `openowl.settings.section` | 设置窗口当前页；侧栏 “Remote access” 打开设置前写入 `remoteAccess` |
| `openowl.ui.sessionListVisible` | 旧会话列表开关，已废弃，启动时删除 |

### 3.9 安全作用域书签与 TCC 授权

`~/Documents`、`~/Desktop`、`~/Downloads` 受 macOS TCC 保护。openOwl 不走"每次访问都弹窗"的路径，而是在用户用 `NSOpenPanel` 选目录拿到隐式授权时，把该 URL 存成 security-scoped bookmark（`~/.openowl/bookmarks.plist`），之后靠 `startAccessingSecurityScopedResource()` 静默恢复。

**这个会话是 App 及其派生所有子进程（终端里的 shell、build、GitHub Actions runner）能读这些目录的唯一凭据** —— 终端不是独立的安全主体，TCC 把子进程的责任进程算在 openOwl 头上。

- **启动时必须为所有项目恢复会话**：`ProjectStore.init` 在 `load()` + `seedDefaultProjectIfNeeded()` 之后统一调用 `restoreSecurityScopedAccess()`，覆盖 store 文件、UserDefaults 迁移、默认项目三条路径。此前该循环写在 `load()` 的迁移分支之前、且正常分支提前 `return`，等于从未执行 —— 授权只在"本次会话里添加过项目"时存在，项目一被移除就整片失效，表现为 `~/Documents` 时而可读时而 `Operation not permitted`
- `BookmarkStore.startAccessing` 幂等：已有会话直接返回原 URL，避免重复 start 覆盖 URL 对象、泄漏上一个扩展
- 释放时机只有两处：`remove(projectID:)`（删项目）与 `applicationWillTerminate` 的 `stopAll()`
- Debug（`com.openowl.app.dev`）与 Release（`com.openowl.app`）是两个 bundle ID，TCC 授权按"签名身份 + bundle ID"记录，互不继承

## 4. 注意事项

- **Home 只有一个**：`ProjectStore.freeTerminalID` 在进程启动时生成、不持久化；`addFreeTerminal` / `removeFreeTerminal` 已删除，多个 shell 用 Home 里的 tab
- 关掉项目最后一个终端前，`TerminalWorkspaceStore` 通过 `AppDelegate` 提供的 closure 先请求 `ProjectStore` 切到 free terminal。只有 editor context 审批成功才销毁 terminal；审批失败时选中态与 session 都不变。留在已空项目上会让下一次 `syncActiveProjectContext` 经 `switchNamespace` 给它补一个 tab，所以这两个状态必须一次提交
- 项目顺序：root 保持 `ProjectStore` 持久化顺序，侧栏不重排、不支持拖拽排序
- 侧栏不列出每个 pane（REQ-011 §12）
- 删除根项目时同时移除所有子 worktree

## 5. 相关需求

- [REQ-006: Claude 状态 Sidebar 指示器](../requirements/REQ-006-claude-status-sidebar.md)
- [REQ-011: Zed 风格界面重构](../requirements/REQ-011-zed-ui-redesign.md)
- [REQ-005: 终端 Agent 状态](../requirements/REQ-005-terminal-notifications.md) — Agents 区
- [FEAT-008: Right Dock](008-right-dock.md) — 右侧 inspector

## 6. 更新记录

| 日期 | 说明 |
|------|------|
| 2026-11-24 | Agents 区行多时在区内滚动，最多占侧栏高度 40%，行少时按内容高度，Spaces 列表保留剩余高度（用户反馈“没滚动”）。Remove Project / Archive Worktree 关闭被移除 Space 的终端 tab（`ProjectStore.onProjectRemoved` → `TerminalWorkspaceStore.closeTabs(in:)`）：之前 tab 留在后台、shell 和 agent 继续跑、Agents 区一直列着它们。2026-11-26 用户确认保留此行为（在跑的 agent 随之结束） |
| 2026-11-13 | REQ-005：Spaces 列表与 Settings 之间新增 Agents 区（每个 Claude Code / Codex pane 一行：状态字形、名称、仓库 · 分支、任务、时长；点行跳到 pane；“Needs you · ⇧⌘J” chip；空态文案） |
| 2026-11-13 | 仓库分组（Conductor 式两级）：仓库成为不可选的组标题（monogram + 名称，悬停 `+` = Create Worktree，右键承接原项目行的 Create Worktree / Copy Path / Reveal / Remove Project）；主 checkout 与 worktree 平级列在其下（`house` 图标 + 分支名 + “main” 标签 / 分支图标 + 分支名），`SpaceRow.Kind.project` 改名 `.mainCheckout`。只列有 tab 或含选中 Space 的仓库，仓库内不活跃的 checkout 收进 “N more worktrees”（就地展开，不持久化），其余仓库移到 “Spaces” 旁 `+` popover（Open Folder… + Inactive 列表）；⌘W 关掉最后一个终端后 checkout 落回 “N more” / popover。⌃1–9 只给 Home + 活跃 checkout 编号（`SpaceSidebarModel.numberedSpaces`），命令面板仍列全部 Space，⌃ 提示跟随该编号 |
| 2026-11-08 | REQ-011 T3：主列顶部行改为 `TabStrip`，窗口结构图换成卡片 + 检视面板；⌃1–9 按本列表顺序切 Space |
| 2026-11-08 | REQ-011 T2：`SpaceSidebar` 替代 `ProjectRail` + `ProjectSessionList`（两文件删除）；Home / 项目 / 缩进 worktree 列表、右键菜单承接原 popover 与会话列表的全部操作、远程接管手机图标、Settings / Remote access 底部行、宽度 220–360 可拖并持久化、⌃⌘S 收起；窗口改隐藏标题栏，红绿灯居中于 48pt 顶部行。free terminal 收敛为唯一的 Home（删除 `addFreeTerminal` / `removeFreeTerminal` / `FreeTerminalItem`）；删除只被旧 rail 使用的 `activateLastProject`、`activeRootProject`、`paneInfos(for: String)`、`RailChrome.leftWidth`。worktree 归档 / 创建 / 改名流程移到 `WorktreeActions.swift`，逻辑不变 |
| 2026-10-11 | 修复安全作用域书签从未在启动时恢复：`load()` 的恢复循环位于迁移分支之前且正常分支提前 `return`，于是只要 `openowl.json` 可读就完全跳过 —— 授权只在"本次会话添加过项目"时存在，项目一被移除 `~/Documents` 就整体变 `Operation not permitted`（终端里的 GitHub runner 因此读不到 `.credentials_rsaparams`、连 `run-helper.sh` 都 exec 不了）。现改为在 `init` 中 `load()` + `seedDefaultProjectIfNeeded()` 之后统一恢复，覆盖 store 文件 / UserDefaults 迁移 / 默认项目三条路径；`startAccessing` 同时改为幂等，避免重复 start 泄漏扩展 |
| 2026-08-03 | 项目失活改为事务性顺序：先完成 editor context 审批并切到 free terminal，再删除项目最后一个 terminal；审批失败时不再产生空 namespace 或销毁 surface |
| 2026-08-01 | 恢复「关掉项目最后一个终端 → 项目变非激活」：`closeCurrent` 不再给空掉的项目 namespace 补 tab，改为返回 `.projectEmptied`，由 `AppDelegate` 把选中态切到 free terminal。`82a8a8c` 的补 tab 兜底把这条路堵死了，`hasTabs` 恒为 true |
| 2026-08-01 | 侧栏与 rail 去掉 bell 驱动的未读角标（`SessionRow.unread`、`RailStripButton.badge`、pane 行铃铛）——随通知链路一并移除，详见 FEAT-002 |
| 2026-08-01 | `SessionRow` / pane 行 / rail popover 行迁到共享 `selectableRowChrome`；session list header 用 `panelToolHeader` 与 right dock 对齐 |
| 2026-07-31 | `openowl.json` 隔离失败时本 session 改为只读且异步告警；active worktree 归档在 Git/文件副作用前执行 editor preflight；monogram hash 改用 magnitude |
| 2026-07-31 | `openowl.json` 解码失败改为先隔离备份再继续（此前落到迁移分支后 `projects` 为空，第一次 `persist()` 就永久覆盖用户项目列表）；`removeWorktree` 不再按 git stderr 子串分类并递归删整棵工作树，改为只删 `.DS_Store` 后重试 git；两文件 NSLog 全部改 AppLogger |
| 2026-08-12 | `removeWorktree` 的 `.DS_Store` 清理改为覆盖整棵目录树（Finder 会随手丢到任意子目录）；重试仍失败时不再直接报错，而是检查 worktree 实际登记状态——登记已被 git 丢弃（git 先删 gitdir 再删目录）则按「路径存在但未登记」路径交给用户决定是否移入废纸篓，登记仍在才 fail-closed 报错。修复归档含 CocoaPods `Pods/` 等只读文件/目录的 worktree 时报 `Directory not empty`、残留孤儿目录、侧边栏条目无法清理的问题 |
| 2026-07-31 | `detectBranchPrefix` 收进 `activeProjectID.didSet`——此前只挂在 4 个调用点，删除项目/worktree 后回落的 5 条路径漏掉，那些项目的 worktree 按钮永久禁用 |
| 2026-07-31 | 修 `6c52eda` 回归：归档的未提交检查加目录存在性前置，恢复「目录已删除但 git 仍登记」的清理路径；删除零调用且策略相反的死属性 `ProjectStore.branchPrefix`；`branchPrefix` 检测改为在 `init`/`addOrActivateProject` 也触发，避免新加或恢复的项目 worktree 按钮永久禁用 |
| 2026-03-16 | 创建文档 |
| 2026-03-18 | 新增 Claude 异常提醒卡片（RSS 轮询 + 可关闭忽略） |
| 2026-05-10 | 修复 worktree 归档无进度反馈、可重复点击、失败仍从项目列表移除的问题 |
| 2026-07-24 | 归档前校验 Git worktree 登记状态；失效残留目录需确认后才移到废纸篓 |
| 2026-07-28 | UI 改为 Muxy 风格 `ProjectRail`（48pt）；宽 `SidebarView` 下线；worktree 经 popover/右键管理 |
| 2026-07-29 | Project Rail 切回项目时恢复该 root 最近选择的 main/worktree |
| 2026-07-30 | Project Rail 与 Project Session List 共用按 worktree ID 的归档 in-flight guard，阻止同一 worktree 重复归档 |
| 2026-07-31 | worktree 创建上移 `ProjectStore.createWorktree`（rail / session list 共用同一 in-flight guard 与失败弹窗）；`branchPrefix` 缺失时禁用入口而非回落 `dev`；删除已下线的 `SidebarView` / `ProjectsSection` / `TerminalsSection`；分支行与 worktree 行合并为单个 `SessionRow` |
| 2026-07-31 | 归档 worktree 时未提交检查失败改为 fail-closed（取消归档并提示），不再在未知状态下执行 `git worktree remove --force` |
| 2026-07-31 | 删除项目 monogram 的右键菜单——它是从旧宽侧边栏沿用的交互，与 rail popover 重复承载同一批动作（Open Main / Worktrees / Create Worktree / Reveal / Remove），popover 已全部覆盖。代价：对未选中的项目需先点选再点开 popover，不能一步右键直达 |
| 2026-11-13 | 去掉 “N more worktrees” 折叠（用户反馈）：列出的仓库直接列出全部 checkout，⌃1–9 依次编号；“main” 标签不再折行 |
| 2026-11-13 | 去掉主 checkout 行右侧的 “main” 标签，只用 `house` 图标区分（用户反馈） |
