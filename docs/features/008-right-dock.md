# FEAT-008: 检视面板 + Tab 行 + 终端卡片

> 状态：🟡 In Progress | 创建日期：2026-05-07 | 完成日期：2026-05-07（Right Dock）；REQ-011 T3 改版 2026-11-08，T4 2026-11-08
>
> 文件名沿用 `008-right-dock.md`。原 Right Dock（右侧 Dock + 折叠 Rail）已在 REQ-011 T3 被检视面板（Inspector）取代；编辑器在 T4 搬进了主卡片，diff 要到 T5，此前仍临时住在 Changes 面板里（§3.5）。

---

## 1. 功能概述

主列（侧栏右侧）自上而下：

- **Tab 行**（48pt，`TabStrip`）：当前 Space 的终端 tab、1×16 竖线、打开的文件 tab（`EditorStore`）、`+`，右侧 Files / Changes 两个开关按钮。**每个 Space（Home 和项目、worktree）都有 tab 行，⌘T 在项目里也可用。**
- **主卡片**（`MainCard`）：带边框的圆角卡片。终端在前时包住终端内容，36pt 头部显示焦点 pane 的标题、cwd、分支、分屏按钮，焦点 pane 被远程接管时横幅贴在头部下方；文件 tab 在前时显示 `EditorCard`（见 [FEAT-004](004-file-explorer.md) §3.8）。两者常驻，`EditorStore.front` 决定哪个可见。
- **检视面板**（`InspectorPanel`）：卡片右侧 10pt 间距、同样卡片样式的面板，显示 Files（只有文件树）或 Changes，默认宽 340，可拖 280–560。

原 Right Dock 的头部（Files / Git tab、项目名、Finder、全屏、折叠按钮）和折叠态右侧 Rail 已删除，入口统一为 Tab 行右上角的按钮和 ⌘⇧E / ⌘⇧G。

需求与设计：[REQ-011](../requirements/REQ-011-zed-ui-redesign.md)（正文 §2 / §4 / §5 / §6，验收 A3–A4）。旧需求 [REQ-007](../requirements/REQ-007-right-dock.md) 的界面部分被取代。

## 2. 用户流程

1. 在任一 Space 按 ⌘T 或点 Tab 行的 `+` → 当前 Space 新增一个终端 tab 并切过去；tab 带 160ms 进出动画，选中底色在 tab 间滑动（180ms）。
2. 点 tab 切换；hover / 选中时 tab 右侧出现 ×（只剩一个 tab 时不显示，最后一个 tab 用 ⌘W 关闭，规则见 FEAT-002）。
3. ⌘1–9 选当前 Space 的第 N 个 tab；⌃1–9 激活侧栏顺序第 N 个 Space（Home = 1，随后是项目及其 worktree）。
4. 点右上角 Files → 面板滑出（220ms spring）显示文件树；再点 Changes → 面板切到 Changes；再点 Changes → 面板收起。⌘⇧E / ⌘⇧G（View 菜单 Files / Changes）同样行为。
5. 拖面板左侧 10pt 间隙调宽，宽度持久化；重启后开合、tab、宽度恢复。
6. ⌘D / ⇧⌘D 或卡片头部的两个分屏按钮分屏；多 pane 时未聚焦 pane 轻微变暗；终端拿到键盘焦点时卡片边框变成强调色 50% + 3pt 8% 光晕，焦点在面板或输入框时回到普通边框。
7. 在 Files 树单击文件 / ⌘P / 终端 ⌘ 点击路径 → 文件以临时 tab 出现在终端 tab 之后，卡片切到编辑器；点终端 tab、`+`、⌘T、⌘1–9 回到终端。文件 tab 的细节见 FEAT-004 §2。
8. 手机通过 `openowl` 接入当前 pane：卡片边框变青、头部下方出现接管横幅，对应 tab 的图标换成青色手机。分屏里非焦点 pane 被接管时，横幅以紧凑样式贴在那个 pane 顶部。

## 3. 技术实现

### 3.1 模块

```
openOwl/
├── App/
│   ├── ContentView.swift          # 侧栏 │ 主列（TabStrip / MainCard + InspectorPanel）
│   └── InspectorStore.swift       # 面板开合、tab、宽度、resize 冻结（原 RightDockStore）
└── Features/
    ├── Terminal/TabStrip.swift    # Tab 行：终端 tab、文件 tab、+、Files / Changes
    ├── Main/MainCard.swift        # 卡片外框、终端头部、接管横幅；按 front 切终端 / EditorCard
    ├── Editor/                    # EditorStore + EditorCard（FEAT-004 §3.8）
    └── Inspector/InspectorPanel.swift  # 面板外框 + Files / Changes 常驻 + ResizeHandle
```

### 3.2 InspectorStore

```swift
enum InspectorTab: String { case files, changes }   // init?(persisted:) 把旧值 "git" 映射为 .changes

@MainActor @Observable
final class InspectorStore {
    var isExpanded: Bool          // openowl.rightDock.isExpanded
    var activeTab: InspectorTab   // openowl.rightDock.activeTab（新写入 "files" / "changes"）
    var width: CGFloat            // openowl.rightDock.width，读入时夹到 280–560，默认 340
    var gitShowsDiff: Bool        // openowl.rightDock.git.showsDiff，T5 删除
    private(set) var isAnimating: Bool                 // 开合后 0.4s
    private(set) var isInteractingWithWidthResize: Bool
    var shouldFreezeTerminalResize: Bool               // 两者之一为真

    func toggle(_ tab: InspectorTab)   // 收起→打开该 tab；已开同 tab→收起；已开另一 tab→切换
    func expand(tab: InspectorTab)     // 外部入口：Files 树的 Open Changes
    func effectiveWidth(hostWidth: CGFloat) -> CGFloat
    func setWidth(_ newWidth: CGFloat, hostWidth: CGFloat)
}
```

键名沿用 `openowl.rightDock.*`，升级后开合、宽度、tab 不丢。T4 删除的 `openowl.rightDock.files.showsEditor` / `.files.showsTree` 在启动时（`AppDelegate.applicationDidFinishLaunching`）清除。

### 3.3 布局（ContentView）

```swift
VStack(spacing: 0) {
    TabStrip(showsSidebarButton: !isSidebarVisible) { … }
    HStack(spacing: 0) {
        MainCard { terminalContent }   // 内部 ZStack：终端层 + EditorCard，按 editorStore.front 切
        InspectorPanel(hostWidth: hostWidth)
            .frame(width: inspector.isExpanded ? inspector.effectiveWidth(hostWidth:) : 0)
            .padding(.leading, 展开 ? 10 : 0)
            .opacity / .disabled / .allowsHitTesting / .accessibilityHidden 跟随 isExpanded
    }
    .padding(.horizontal, 10).padding(.bottom, 10)
    .animation(AppMotion.inspector, value: isExpanded)
}
```

- **面板常驻挂载**：收起时宽 0 + 透明 + 不可交互 + 移出辅助功能树，`FileExplorerView` / `GitChangesView` 的 `@State`（提交草稿、滚动位置）保留。面板内两个视图同样以 opacity 切换。编辑器 tab 与 dirty buffer 在 `EditorStore`，与面板无关。
- **终端与编辑器同时常驻**：`MainCard` 的 ZStack 里终端层和 `EditorCard` 都挂着，`front` 只切 opacity / hit testing / accessibility；`TerminalWorkspaceView` 的 `isVisible = front == .terminal`，文件 tab 在前时终端停止渲染、不把尺寸同步给 libghostty，切回时强制重同步并重新聚焦焦点 pane。
- **所有终端 tab 常驻挂载**：`TerminalWorkspaceView` 的 ZStack 挂着全部 namespace 的 tab，只切 opacity / hit testing / accessibility；后台 pane 停止 Metal 渲染，surface 不销毁。
- **hostWidth** = 窗口宽 − 侧栏宽 − 两侧 10pt 间距，是卡片与面板共享的宽度。

### 3.4 宽度规则

| 状态 | 下限 | 上限 |
|------|------|------|
| 只显示列表（文件树 / 变更列表） | 280 | min(560, hostWidth × 0.55) |
| Changes 面板内显示 diff（T5 前的过渡） | 520 | hostWidth × 0.55 |

窗口上限优先于下限，小窗口不会把卡片挤出屏幕。持久化的宽度在启动时夹到 280–560；diff 在面板里时拖宽可以超过 560，回到只看列表时按 560 显示。

### 3.5 过渡期：diff 仍在 Changes 面板内（T5 删除）

- Changes 工具条仍有「显示 / 隐藏 diff」（`gitShowsDiff`），在列表里点改动会自动打开 diff。diff 显示时面板下限升到 520、上限放宽到主列的 55%，保证两栏都可用。
- `GitChangesView` 的 ⌘↩ 仍只在面板展开且 Changes 在前时生效。
- T3 的「Fullscreen Panel」按钮与 `isFullscreen` 已在 T4 删除；编辑器不再在面板里，Files 只有文件树。

### 3.6 Tab 行（TabStrip）

- 终端组读 `workspace.visibleTabs`（当前 namespace 的 tab），标题 = 焦点 pane 的 shell 标题，否则 tab 自己的标题（`TerminalWorkspaceStore.displayTitle(for:)`，卡片头部共用）。
- tab 胶囊高 28、圆角 7；选中底色 `selected` + 1pt `chipBorder` 描边，用 `matchedGeometryEffect` 在 tab 间滑动；减弱动态效果时改为淡入淡出。
- tab 中任一 pane 在 `GhosttyAppManager.remoteOwners` 里时，图标从终端换成青色手机。
- tab 放得下时 `+` 紧跟在最后一个 tab 后；放不下时 tab 区横向滚动，`+` 固定在滚动区外（ScrollView 内的按钮在 macOS 上会丢失点击）。
- 侧栏隐藏时左侧留出红绿灯位置，并显示「显示侧栏」按钮；空白处拖动窗口、双击按系统设置缩放 / 最小化。
- Changes 按钮的数字 = `GitStatusSnapshot.changeCount`（已暂存 + 修改 + 未跟踪），与状态栏同源。
- 终端组之后：有打开的文件时画 1×16 竖线（`inputBorder`），然后是文件 tab（`EditorStore.openTabs`，chip 样式见 FEAT-004 §3.8）。tab 区放不下时两组一起横向滚动。
- 同一时刻只有一个 chip 是选中态：`front == .terminal` 时是当前终端 tab，`front == .editor` 时是当前文件 tab；选中底色共用一个 `matchedGeometryEffect` id，跨组滑动。
- 点终端 tab / `+` 先 `EditorStore.focusTerminal()` 再走原有 `selectTab` / `newTab`。

### 3.7 终端卡片（MainCard）

- 背景 `card`、1pt 边框、圆角 10、内容裁切；外圈 3pt 光晕画在 10pt 间距里。
- 边框状态：文件 tab 在前 → `border`；否则焦点 pane 被远程接管 → `remoteBorder` + 青色 10% 光晕；终端是 first responder（`GhosttyAppManager.keyboardFocusPaneID` 落在当前 tab）→ 强调色 50% + 8% 光晕；否则 `border`。边框变化 120ms（`AppMotion.focus`），只作用在边框层，不带动终端布局。
- 头部 36pt：终端图标、焦点 pane 标题（13/500）、cwd（`panePwds`，`~` 缩写、中部截断，未上报前不显示）、分支 chip（`gitStore.statusSnapshot.branch`）、Split Right / Split Down 按钮（调 `splitCurrent(axis:)`，与 ⌘D / ⇧⌘D 同一入口）。
- 接管横幅：焦点 pane 在 `remoteOwners` 里时，`RemoteTakeoverBanner` 以 overlay 贴在头部下方、盖在终端顶部，不挤压 pane（Pin desktop size 时桌面尺寸必须不变）。分屏里非焦点的被接管 pane 保留自己的 overlay：青色边框 + 紧凑横幅（无「点击收回」提示）。
- `keyboardFocusPaneID` 由 `TerminalNSView.becomeFirstResponder` / `resignFirstResponder` 写入。

## 4. 注意事项

- **宽度是偏好，不是无条件布局宽度。** `effectiveWidth` 每次布局按当前主列重新夹取，保证卡片不会被历史宽度挤到只剩几列。
- **开合动画、拖宽、窗口 live resize 期间暂停 PTY resize，但终端仍裁到当前 bounds。** `TerminalPanel` 把 `shouldFreezeTerminalResize` 传给 `TerminalScrollView.freezeTerminalWidth`；冻结期间 `TerminalNSView.setFrameSize` 的自动同步被 suppress，结束后强制同步一次最终尺寸，避免多次 SIGWINCH 破坏 scrollback。
- **收起会立即结束拖宽。** store 同步清除交互标志，不依赖超时。
- **文件 tab 在前时终端仍在后台运行。** 终端层透明、`isVisible` 为假，隐藏期间不把尺寸同步给 libghostty，恢复显示时按当前 bounds 强制重同步。终端快捷键与 Escape / ⌃C 回落此时不处理（⌘W 关文件 tab，⌘T / ⌘1–9 先切回终端）。
- **面板开合 / 切 tab 会结束当前文本编辑并清空 first responder**（`ContentView.resignFirstResponderForTabSwitch`），避免隐藏中的输入框继续吃键盘。
- **`activeKind` 和 `activeProjectID` 不要双向同步。** 内部代码读 `activeKind`，写用 `activate(_:)`。

## 5. 相关需求

- [REQ-011 Zed 风格界面重构](../requirements/REQ-011-zed-ui-redesign.md)
- [REQ-007 Right Dock](../requirements/REQ-007-right-dock.md)（界面部分已被取代）

## 6. 更新记录

| 日期 | 变更 | 作者 |
|------|------|------|
| 2026-11-08 | REQ-011 T4：Tab 行加文件组（竖线 + 文件 chip，选中态跨组滑动）；`MainCard` 内常驻 `EditorCard`，按 `EditorStore.front` 切换，终端 `isVisible` 跟随；`InspectorStore` 删 `isFullscreen` / `toggleFullscreen` / `filesShowsEditor` / `filesShowsTree`，`showsDetailForActiveTab` 只剩 Changes 的 diff；Tab 行全屏按钮删除；启动时清除 `openowl.rightDock.files.showsEditor` / `.showsTree`；Quick Open 与终端 ⌘ 点击不再展开面板 | Claude |
| 2026-11-08 | REQ-011 T3：Right Dock 改为检视面板。`RightDockStore` → `InspectorStore`（tab `files` / `changes`，旧值 `git` 映射为 `changes`；默认宽 340、范围 280–560，读入时夹取；`toggle(_:)`；删 `collapse()`）；删除 `RightDockRail`、`RightDockView` 头部与 `RailChrome`；`ResizeHandle` 移入 `InspectorPanel`，热区为卡片与面板之间的 10pt 间隙；新增 `TabStrip`（所有 Space 的终端 tab、`+`、Files / Changes 按钮与改动数）与 `MainCard`（卡片边框 / 焦点光晕 / 头部 / 接管横幅）；⌘T 在项目可用，⌘1–9 切当前 Space 的 tab，⌃1–9 切 Space，View 菜单 Files ⌘⇧E / Changes ⌘⇧G；面板开合加 220ms spring。编辑器 / diff 仍在面板内，全屏按钮临时移到 Tab 行（§3.5） | Claude |
| 2026-10-06 | 移除 Teammates 第三 tab（v1.1.7 加入后整体下架）。`RightDockTab` 只保留 `files` / `git`，`contentArea` 不再挂载 `TeammatesView`，`showsDetailForActiveTab` 去掉 teammates 分支；扫描器与单测一并删除，存档见 `docs/archive/FEAT-012-teammates.md` | Codex |
| 2026-08-09 | Files / Git 继续以 opacity 常驻保留状态，但非当前 tab 同步从 accessibility tree 隐藏，VoiceOver 不再访问不可见控件 | Codex |
| 2026-07-31 | `ContentView` 以 width 0 + opacity/disabled/hit-testing/accessibility hidden 保持 `RightDockView` 常驻；折叠或进入 fullscreen 时结束 interactive resize freeze | Codex |
| 2026-07-28 | 左侧宽 Sidebar 换为 `ProjectRail`；ContentView 去掉 NavigationSplitView，三栏变为 左 rail + Terminal + 右 dock | Lead |
| 2026-07-25 | 项目上下文条并入 tab header（路径降为 tooltip）、删除 EXPLORER/CHANGES 重复标题、`headerHeight` 32→28 对齐编辑器 tab 栏、文件树背景从 `.regularMaterial` 改回语义色；dock 外壳 104pt→57pt | Lead |
| 2026-07-24 | 采用终端工作区的平面视觉语言：36pt precision rail、32pt tab header、40pt 项目上下文条，并以细活动线替代胶囊式 segmented control | Codex |
| 2026-07-18 | Right Dock 展开态改为顶部 Files/Git segmented header + 项目上下文架；竖 rail 仅在折叠态显示，视觉层级对齐终端伴随式 inspector | Codex |
| 2026-06-25 | Right Dock 展开/收起动画、手动调宽与窗口 live resize 期间改为暂停 PTY resize 而非扩大 Terminal view，并 suppress `setFrameSize` 自动 sync，避免 Files/Git 面板遮挡与拖拽调宽导致 terminal 反复重排 | Codex |
| 2026-06-17 | 普通 dock effectiveWidth 增加运行时上限，避免持久化宽度挤压 Terminal | Codex |
| 2026-06-04 | 补充 Terminal 隐藏期间保留 PTY 尺寸、恢复显示时强制重同步的规则 | Codex |
| 2026-05-07 | 初稿 + 实现完成 | Lead |
| 2026-05-10 | Right Dock 展开时隐藏 toolbar 入口，避免与 header tab 重复 | Lead |
| 2026-07-31 | `effectiveWidth` / `maxNormalWidth` 去掉恒为 0 的 `railWidth` 参数（展开态不显示 rail，该参数在生产环境无效果） |
| 2026-07-31 | `GitChangesView` 提交 diff 的文件侧栏分隔线改回竖向实现——`PanelDivider` 本分支从 `Divider()` 改成写死横向 + `maxWidth: .infinity`，在 `HStack` 内会渲染成 1pt 高的横条并挤占 diff 区宽度 |
| 2026-08-01 | Right Dock 视觉对齐主设计（Muxy / ProjectSessionList）：统一 `panelToolHeader`、列表行 `selectableRowChrome`（accent 左竖条 + 圆角选中）、去掉 content 区 `.regularMaterial`、Git/Files 工具栏与 empty state 走 `AppPalette` token |
| 2026-08-01 | resize handle 的拖拽基准从 `dock.width` 改为 `effectiveWidth(hostWidth:)`——`width` 是存储偏好、可能被 `effectiveWidth` 上调（旧版本持久化的 420 会渲染成 520），锚在过时值上会让升级后第一次「拖窄」全程无响应 |
| 2026-08-01 | `currentMinWidth` 的 list-only 分支改回 `listOnlyWidth`（原为 `minWidth`，与 `effectiveWidth` 实际渲染的 280 自相矛盾） |
| 2026-11-08 | REQ-011 T2：free terminal 收敛为唯一的 `ProjectStore.freeTerminalID`（侧栏 Home），§3.2 接口同步删除 `FreeTerminalItem` / `freeTerminals` / `addFreeTerminal` / `removeFreeTerminal` |
