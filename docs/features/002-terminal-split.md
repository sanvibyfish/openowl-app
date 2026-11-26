# FEAT-002: 终端分屏系统

> 状态：✅ Done | 创建日期：2025-12-01 | 完成日期：2026-03-10

---

## 1. 功能概述

多标签 + 二叉树分屏终端系统。每个标签页包含一棵 `TerminalSplitNode` 树，支持水平/垂直分屏、拖拽调整比例、四方向焦点导航、窗格拖拽重排。

## 2. 用户流程

1. **新建标签**: Cmd+T 或 Tab 行的 `+` 在当前 Space（Home、项目、worktree 都一样）新建终端标签；Cmd+1–9 选当前 Space 的第 N 个标签，Ctrl+1–9 切换侧栏第 N 个 Space（见 [FEAT-008](008-right-dock.md)）
2. **分屏**: Cmd+D 水平分屏 / Cmd+Shift+D 垂直分屏，或 pane 卡片头部的 Split Right / Split Down 按钮（拆的是这张卡片的 pane；按钮在焦点 pane 上常驻，其他 pane 悬停头部时出现）；多 pane 时头部还有 × 关闭按钮，等同对该 pane 按 Cmd+W（只关这个 pane，标签保留）
3. **切换焦点**: Cmd+Option+方向键 在窗格间导航
4. **调整大小**: 拖拽卡片之间的空隙（分割线热区就是那 10pt 间距，悬停显示强调色细线），双击空隙均分所有窗格
5. **放大/还原**: 双击 pane 卡片头部，或 Cmd+Shift+Return（菜单 Terminal → Maximize Pane，标题随状态切换 Restore Pane）。放大后只剩一张卡片铺满整个区域，头部照常——双击它还原——但不再可拖动
6. **关闭窗格**: Cmd+W 关闭当前窗格；最后一个窗格时关闭标签。关掉的是某个 namespace 的最后一个标签时按 namespace 分流——项目：先审批 context 切换，成功后留空并让项目变非激活（见 FEAT-006），审批失败则保持原 terminal；free terminal：关窗口
7. **交换窗格**: 按住 pane 卡片头部拖到另一个窗格的边缘区域（左/右/上/下/中心），或拖到另一张卡片的头部（中心交换）；单击头部聚焦该 pane
8. **终端搜索**: Cmd+F 在焦点 pane 卡片右上角打开搜索栏（每个 pane 各自一份搜索状态）；搜索栏已打开时再按 Cmd+F（例如点回终端之后）把焦点拉回输入框并全选原搜索词。Return / Shift+Return 下一个 / 上一个匹配；Esc 关闭——仅在终端在前时：文件 tab 在前时 Esc 归编辑器（关它自己的查找栏），被盖住的终端搜索保持原状。从别的 App 切回来时直接点某个 pane，这一下点击就会让该 pane 拿到焦点（随后的 ⌘F、输入都落在它上面）；其他 pane 已打开的搜索栏在焦点移走时照旧自动关闭

## 3. 技术实现

### 3.1 数据结构

```swift
indirect enum TerminalSplitNode: Equatable {
    case leaf(UUID)                    // 单个终端窗格
    case split(axis, ratio, first, second) // 二叉分割
}
```

- `ratio` 范围 0.1–0.9（clamped），避免窗格被压缩到不可见
- `TerminalTabState` 持有 `splitTree` + `focusedPaneID`
- `TerminalWorkspaceStore` 管理所有标签 + 项目映射

### 3.2 渲染方式

采用 **flat 布局** 而非嵌套 View：`paneFrames(in:)` 递归计算每个 leaf 的绝对 CGRect，所有窗格用 `.frame()` + `.position()` 平铺在 GeometryReader 中。所有 namespace 中已创建的 tab 保持挂载；切项目只切换 opacity / hit testing / accessibility，后台 pane 暂停 Metal 渲染，不再把 `TerminalNSView` 从 window 上拆下再插回。

优势：避免 SwiftUI 在树结构变更时销毁重建 NSView（会导致终端状态丢失）。

### 3.3 焦点导航

`nextPaneID(from:currentPaneID:frames:direction:)` 算法：
1. 过滤方向上的候选窗格（如 `.left` 只找 maxX ≤ 当前 minX 的窗格）
2. 多因子排序：距离 → 重叠度 → 横向偏移
3. 选择最优候选

### 3.4 窗格位置

每个 pane UUID 对应一个 `ghostty_surface_t`（由 GhosttyAppManager 管理）。

`ghostty_surface_new()` 返回 nil 时，`TerminalNSView` 在原 pane 内居中显示失败提示 `Terminal failed to start.` 并指向 `~/Library/Logs/openOwl/openowl.log`（ghostty 的具体错误只在日志中，提示本身重述失败没有价值），同时写入 `[terminal]` 日志。pane 保留在当前分屏树中，不会自动移除；失败状态会阻止 view 重新挂载时再次创建 surface 或叠加错误 UI。由于该状态按契约不可恢复，AppleScript 对该 pane 的 `input text` 返回终态失败而非 `notReady`。

### 3.5 放大 / 还原

`TerminalTabState.maximizedPaneID` 是每个 tab 独立于 `splitTree` 的一个字段——放大**不改动分割树**，只在渲染那一帧把该 pane 的 frame 换成整个 `bounds`，其余 pane `opacity 0` + `allowsHitTesting(false)`，分割线隐藏。因此：

- **surface 不销毁**：兄弟 pane 的 shell 进程照常运行，被盖住期间的输出还原后全部可见
- **PTY 尺寸保持**：隐藏 pane 不被缩到 0，vim/htop 这类尺寸敏感的 TUI 不会重排；重新可见时 `syncSurfaceSize(force:)` 强制重同步
- **辅助功能与可见性一致**：最大化隐藏的兄弟 pane 使用 `.accessibilityHidden(true)`，VoiceOver 不会聚焦到屏幕上看不见的头部或 terminal
- **比例原样回来**：frame 每帧由 `splitTree.paneCardFrames(in:gap:)` 现算，还原即换回，用户拖过的 ratio 不丢

`toggleMaximizeCurrentPane(paneID:)` 的参数区分两个入口：头部双击传具体 pane（不一定是焦点所在），键盘/菜单传 nil 走焦点 pane。放大态按 tab 保存：切 Space、切 tab 都不动它，切回来仍是放大的；各 Space / tab 的放大互不影响。store 上的 `maximizedPaneID` 只是活动 tab 的只读视图（菜单标题用）。只有三种情况会还原：再次 toggle（双击头部 / ⇧⌘↩）、关掉被放大的 pane（`closePane` / ⌘W 走的 `closeFocusedPane` 都会清该 tab 的记录）、关掉整个 tab（记录随 tab 一起删除）。

## 4. 注意事项

- 每个 pane 是一张独立卡片（`TerminalTabContentView`）：`AppPalette.card` 底、1pt 边框、圆角 10，36pt 头部（终端图标 + pane 自己的标题，没有则用 tab 标题 + 淡色缩写 cwd + 放得下才显示的分支 chip + 分屏按钮）。卡片 frame 由 `TerminalSplitNode.paneCardFrames(in:gap:)` 从 `paneFrames` 算出：贴外缘的边不动，内侧边各让出半个 `AppSpacing.cardGutter`，所以卡片间距 10pt、居中落在分割线上；外边距与原来单卡片的位置一致。拖放高亮 `DragZoneHighlightNSView` 用同一函数，与卡片对齐
- 分割线没有常驻线条，卡片间的空隙就是分隔；热区 = 整个 10pt 空隙，悬停显示 1pt 强调色线
- 焦点：terminal 拿到键盘焦点的那张卡片边框变强调色并带 3pt 外圈（`PaneCardChrome`），其余卡片普通边框；不再给非焦点 pane 加弱化遮罩。头部高度和间距是固定值，surface 尺寸只随 GeometryReader 尺寸和分割比例变化，不会和终端互相驱动形成 resize 循环
- 头部是 pane 的把手（AppKit `PaneHandleNSView` 垫在头部背后，除分屏按钮外的头部内容都不接收点击）：单击聚焦该 pane，双击放大/还原，拖动起 `NSDraggingSession` 重排；单 pane 和放大态不可拖
- `TerminalNSView` 的焦点回调只同步 `focusedPaneID`；侧栏点击 pane 时先切换到所属 main/worktree namespace，再选中对应分屏并单次请求 first responder，避免跨 worktree 显示空白或焦点请求自循环造成终端闪屏
- 项目最后一个 terminal 的关闭是事务性操作：`closeCurrent` 在销毁 surface 前调用宿主审批 closure；如果 editor 无法保存 dirty tab 并拒绝 context 切换，tab、selection 和 surface 全部保持原状
- 标签显示在主列顶部 48pt 的 Tab 行（`TabStrip`），每个 Space 都有；终端标签不再有外层卡片，每个 pane 自己一张卡片（见上）。被远程接管的 pane 自己的卡片边框和外圈变青色，接管横幅贴在该卡片头部下方、盖在终端上（不缩 pane）；焦点 pane 是完整横幅，其他 pane 是紧凑横幅。详见 [FEAT-008](008-right-dock.md) §3.6–3.7
- 关闭窗格后焦点转移到最近的邻居（Euclidean 距离）
- 标签按项目隔离：切换项目只显示该项目的标签

## 5. 相关需求

- [REQ-001: 终端](../requirements/REQ-001-terminal.md)

## 6. 更新记录

| 日期 | 说明 |
|------|------|
| 2026-11-26 | 修复「在第二个分屏按 ⌘F，搜索却开在第一个分屏」：窗口不是 key（刚从别的 App / 别的窗口切回来）时，点在 pane 上的第一下只用来激活窗口——`TerminalNSView` 不接受 first mouse，`mouseDown` 不会执行，被点的 pane 拿不到 first responder，键盘焦点和 store 的焦点 pane 还停在原来那个（多为第一个）pane，⌘F 随之开在那里。AppDelegate 的本地事件监听现在也看 `leftMouseDown`：后台窗口里点中的 `TerminalNSView` 先被设为 first responder（`TerminalFocusPolicy.paneToFocus`，与 Ghostty 自家 app 的做法一致）；这一下点击仍不传给 pty |
| 2026-11-26 | 修复终端 ⌘F 两处问题：(1) 搜索栏已打开、焦点回到终端后再按 ⌘F 无反应，接下来的输入直接进 shell——搜索框只在首次出现时 `onAppear` 抢焦点，`startSearch` 对已打开的栏是空操作；现在 `TerminalSearchState.focusRequest` 每次 ⌘F 递增，搜索栏据此重新聚焦（原词全选）。(2) 文件 tab 在前时按 Esc（如关编辑器的查找栏）会被 AppDelegate 当作「关终端搜索」吃掉，同时把键盘焦点交给被盖住的终端，之后的输入进了看不见的 shell；Esc 关搜索现只在终端在前时生效（`searchPaneClosedByEscape(terminalInFront:)`） |
| 2026-11-26 | 修复切 Space 悄悄取消 pane 放大：放大态从 store 全局唯一的 `maximizedPaneID` 改为 `TerminalTabState.maximizedPaneID`，删除 `switchNamespace` 里的重置。此前切走再切回，被放大的 pane 缩回分屏宽度（约 150 列 → 76 列），Claude Code 等 TUI 随之重画出错位副本；全局唯一还会让另一个 Space 的放大顶掉这个 Space 的。⌘W 关掉被放大的 pane 现在也清记录（原先只有 `closePane` 清） |
| 2026-11-14 | pane 卡片头部加 × 关闭按钮（仅多 pane 时显示，与分屏按钮同样焦点常驻 / 悬停出现），调用 `closePane`（用户反馈：此前只能用快捷键关分屏） |
| 2026-11-14 | 分屏的每个 pane 是独立卡片（参考 Herdr）：终端标签去掉外层 `MainCard`，每个 pane 有自己的圆角卡片和头部（图标 + pane 标题 + cwd + 放得下才显示的分支 + 作用于该 pane 的分屏按钮），卡片间距 10pt，分割线热区落在间距里。头部取代三点手柄 `PaneDragHandle` 作为拖拽源（单击聚焦、双击放大/还原、拖动重排）；焦点改由卡片强调色边框表示，删除非焦点弱化遮罩；远程接管的青色边框与横幅移到被接管 pane 自己的卡片上。新增 `paneCardFrames(in:gap:)` 及测试 |
| 2026-11-08 | REQ-011 T3：删除只在 free terminal 显示的 `FreeTerminalTabBar`，改为所有 Space 都有的 `TabStrip`；⌘T 在项目 namespace 放开（菜单与键盘监听都只要求有活动 namespace），⌘1–9 统一为切当前 Space 的标签（项目里不再切项目），⌃1–9 切 Space；终端外套 `MainCard`（头部 + 分屏按钮 + 焦点边框），远程接管横幅从每个 pane 上移到卡片头部下方，非焦点 pane 保留紧凑横幅；多 pane 的非焦点弱化遮罩不变 |
| 2026-08-22 | 失败提示改为指向日志（原文案只是重述失败，不可操作），实现由手搓 NSBox + 8 条 AutoLayout 约束压缩为居中 autoresizing label；AppleScript 对失败 pane 的输入返回终态错误，避免脚本重试永不成功的目标。**「重新挂载不重试」的契约保持不变** |
| 2026-08-14 | `ghostty_surface_new()` 失败时在原 pane 显示可访问的原生错误卡片 `Terminal surface failed to initialize`；pane 不自动移除，失败状态阻止重新挂载时重试创建或重复添加 UI |
| 2026-08-09 | 修复嵌套分屏的 pane 拖拽只能命中部分窗格：pane 主体重排改由每个 `TerminalScrollView` 在 AppKit 层处理，与文件拖入共用原生拖放入口；`PaneHandleNSView` 同样在 AppKit 层接收手柄到手柄的中心交换。不在 `TerminalNSView` 上方挂 SwiftUI drop target。隐藏 tab/pane 同步注销拖放类型，避免不可见终端抢走文件或 pane 拖拽 |
| 2026-08-07 | 三点手柄改为 AppKit `PaneHandleNSView`：`mouseDown` 双击放大/还原，`mouseDragged` 自启 `NSDraggingSession`，结束走 `NSDraggingSource` 回调清状态。SwiftUI `.onTapGesture(count: 2)` + `.onDrag` 互相拆台（延迟 mouseDown 导致 drop 失败；空 NSView overlay 收不到点击），双击放大因此失效 |
| 2026-08-04 | 修复取消拖拽后终端失去响应：`draggingPaneID` 只在 `performDrop` 成功时清除，Esc 取消 / 拖到窗口外松手 / 拖回源窗格都会让它卡住，非源窗格的 `contentShape` drop overlay 随即永久吃掉点击与文本选择。现由手柄 `NSDraggingSource.draggingSession(_:endedAt:)` 统一清状态 |
| 2026-08-03 | 项目最后一个 terminal 改为「context 审批成功 → 销毁 surface」；审批失败不再先关 terminal 再留下空 namespace。最大化隐藏 pane 显式移出 accessibility 树 |
| 2026-08-03 | 三点手柄支持双击放大/还原——放大能力本就存在（`maximizedPaneID` + ⇧⌘↩），缺的只是鼠标入口。手柄改为在放大态也渲染（否则鼠标回不去）并在该态去掉 `.onDrag`；`toggleMaximizeCurrentPane` 加可选 `paneID`，因为手柄是 per-pane 的，点谁放大谁，而不是放大当前焦点 pane |
| 2026-08-01 | `closeCurrent()` 关掉项目最后一个 tab 时不再补新 tab，改为清空 `activeTabID` 并返回新的 `.projectEmptied`，由宿主把选中态切到 free terminal。上一条的「就地新建 tab」让 `hasTabs` 恒为 true，项目再也无法变成非激活。free terminal 的最后一个 tab 仍返回 `.closeWindow` |
| 2026-08-01 | `closeCurrent()` 不再跨 namespace 兜底到 `tabs.last`：关掉某 namespace 最后一个 tab 会把活动槽交给另一个 namespace 的 tab，`activeTabID.didSet` 随即把那个 namespace 的记忆改写成用户从未打开过的 tab。现改为就地新建 tab，与 `switchNamespace` 对空 namespace 的处理一致（当日被上一条取代） |
| 2026-08-01 | 移除 bell 生产端残留：`GhosttyConfig` 不再请求 `notify-on-command-finish`，`onPaneBell` 钩子删除，`RING_BELL` 显式吞掉以免落回系统 beep |
| 2026-10-06 | `TerminalNSView.viewDidMoveToWindow` 的 reattach 分支新增 `TerminalFocusPolicy` 门禁：当前 first responder 是 NSTextField / NSTextView（含 field editor）时不再 `makeFirstResponder(self)`。SwiftUI 插入或移除 overlay（⌘P Quick Open、终端搜索框）会重建并重挂终端 wrapper，无条件重聚焦会把刚打开的输入框焦点抢回 shell |
| 2026-08-01 | 项目 namespace 禁用 ⌘T（菜单项置灰 + 键盘监听一并拦截）——只有 free terminal 会绘制 tab bar，项目里建出的 tab 没有任何可见入口，切过去后只能靠侧栏 pane 行找回来。项目布局仍走 worktree + 分屏（⌘D / ⇧⌘D） |
| 2026-08-01 | 移除 bell 通知整条链路：`paneBellStates` / `handleBell` / `clearBell` / `bellCount`、侧栏 pane 行的铃铛与高亮、rail 与 session 行的未读角标、提示音与系统通知，以及设置里的 Notifications 分区。实现效果不佳，通知方案待重新设计。Ghostty 层的 `onPaneBell` 桥接与 `notify-on-command-finish-action` 配置保留，重做时可直接复用 |
| 2026-08-01 | 每个 namespace 记住各自最后活动的 tab：切到别的项目再切回来会落回原来那个 tab，而不是一律跳到第一个。记录挂在 `activeTabID` 的 `didSet`，恢复前校验该 tab 仍存在（已关闭则回落到第一个） |
| 2026-07-29 | 拆分 AppKit 焦点回报与侧栏主动聚焦；点击终端条目时同步切换 namespace 和具体分屏，修复闪屏与跨 worktree 空白 |
| 2026-07-24 | 统一终端工作区视觉：平面标签栏、语义分隔线和低干扰 pane 焦点提示 |
| 2026-03-16 | 创建文档 |
