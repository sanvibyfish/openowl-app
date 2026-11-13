# FEAT-007: UI 设计系统升级

> 状态：🟡 In Progress | 创建日期：2026-03-16

> 2026-11-08 起设计系统以 [REQ-011 Zed 风格界面重构](../requirements/REQ-011-zed-ui-redesign.md) 为准。§0 是已落地的 token（REQ-011 T1）；§1–§3 是 2026-03 的旧提案（Seedex 对比、accent 竖条、全大写分区标题、下划线 Tab），已被 REQ-011 取代，只留作历史。

---

## 0. 当前实现（REQ-011 T1）

所有 token 在 `openOwl/Shared/Constants.swift`。

### 0.1 颜色 `AppPalette`

动态 `NSColor`（`NSColor(name:dynamicProvider:)`，按 `.aqua` / `.darkAqua` 取值），跟随 Settings › Appearance（System / Light / Dark）。暗色值来自设计稿，是基准；亮色按同样层级推出（窗口浅灰、卡片纯白、文字深灰、状态色压暗以保证白底对比度）。终端配色不走 `AppPalette`，仍由 Ghostty 配置决定。

| Token | 暗色 | 亮色 | 用途 |
|-------|------|------|------|
| `windowBase` | #0e0f11 | #edeef0 | 窗口、侧栏、tab 行、状态栏 |
| `card` | #141518 | #ffffff | 终端 / 编辑器 / diff 卡片、检视面板、编辑器背景 |
| `overlay` | #18191c | #ffffff | 命令面板等浮层 |
| `hover` | #1c1e22 | #e4e6e9 | 行 / 按钮悬停、编辑器当前行 |
| `selected` | #1d1f23 | #dcdfe4 | 选中行、激活 tab chip、Settings 导航选中 |
| `paletteSelected` | #263247 | #d6e3f5 | 命令面板选中行 |
| `divider` | #1f2125 | #e0e2e5 | 卡片头部下沿、分区分隔线 |
| `border` | #22252a | #d5d8dc | 卡片 / 检视面板边框 |
| `inputBorder` | #26292e | #cdd0d5 | 输入框边框、tab 组之间的竖线 |
| `chipBorder` | #2c2f35 | #c4c8ce | 激活 tab chip、kbd 提示边框 |
| `textPrimary` | #e6e7ea | #1c1e21 | 名称、激活标签 |
| `textBody` | #c9ccd2 | #33363b | 正文 |
| `textRowIdle` | #b4b8bf | #464a51 | 侧栏未选中行 |
| `textMuted` | #8b9099 | #656a73 | 分区标题、状态栏 |
| `textFaint` | #80858e | #787d86 | 分支、路径等 meta |
| `accent` | #74ade8 | #2f6ebf | 聚焦边框（50%）+ 3pt 光晕（8%）、链接 |
| `warning` | #e0a84e | #a86f12 | 警告、Claude 故障 chip |
| `added` / `modified` / `deleted` | #7fbf8e / #d9a75a / #e5787f | #2c8544 / #a36c17 / #c23f4a | Git 状态 |
| `warningBanner{Background,Border,Text}` | #2a2416 / #3a2e1a / #f0d7a8 | #fbf1dd / #ebd4a5 / #5a410e | 磁盘变更横幅 |
| `primaryButton` / `primaryButtonText` | #2b4a78 / #e6eefb | #2f6ebf / #ffffff | Commit、Stage file |
| `remote*` | #5cc8b8 等 | #17766b 等 | 只用于远程接管（REQ-010 / R1） |
| `agentTask` | #9a9fa8 | #5f646c | 侧栏 Agents 行的任务说明（REQ-005）；agent 状态色复用 `accent`（工作中）、`warning`（等你）、`added`（做完） |

旧角色名保留为别名，现有视图不改调用点就换上新外观；后续任务改到具体 token 后删除：

| 旧名 | 现在指向 | 之前 |
|------|---------|------|
| `base` | `card` | `windowBackgroundColor` |
| `surface` | `hover` | `controlBackgroundColor` |
| `elevated` | `windowBase` | `underPageBackgroundColor` |
| `textSecondary` | `textMuted` | `.secondary` |
| `textTertiary` | `textFaint` | `tertiaryLabelColor` |
| `accent` | 固定蓝 #74ade8 | 系统强调色 |

`AppPalette.ns` 提供 `card` / `hover` / `textPrimary` / `accent` 的 `NSColor`（CodeEditSourceEditor、AppKit 行视图），同名 `Color` token 由它派生。

### 0.2 字体 `AppFonts`

- 分区标题 `sectionHeader`：12/500，句首大写，不加 tracking（`sectionTracking` 已删除，`SectionTitle` 不再转大写）
- 状态栏 `statusBar`：12
- `meta`：11/500，kbd 提示和徽标
- 其他字号暂未改，随 T2–T5 的视图重写调整

### 0.3 尺寸 `AppSpacing`

| 常量 | 值 |
|------|----|
| `cornerRadius` / `cornerRadiusSmall` | 7（行、chip、按钮）/ 5（kbd、徽标） |
| `cardCornerRadius` / `overlayCornerRadius` | 10 / 12 |
| `cardGutter` / `cardHeaderHeight` | 10 / 36 |
| `sidebarWidth` / `sidebarWidthRange` | 260 / 220–360 |
| `inspectorWidth` / `inspectorWidthRange` | 340 / 280–560 |
| `tabRowHeight` / `tabChipHeight` / `tabChipCornerRadius` | 48 / 28 / 7 |
| `statusBarHeight` | 30 |

### 0.4 动效 `AppMotion`

| case | 时长 | 曲线 |
|------|------|------|
| `hover` | 80ms | ease-out |
| `focus`（卡片聚焦边框） | 120ms | ease-out |
| `selection`（选中背景滑动） | 180ms | spring |
| `tabChip`（tab 增删） | 160ms | spring |
| `inspector` | 220ms | spring(response 0.28, damping 0.9) |
| `sidebar` | 240ms | spring |
| `paletteIn` / `paletteOut` | 140 / 100ms | ease-out |
| `chevron`（文件夹展开） | 160ms | ease-out |
| `viewMode`（Markdown Source / Preview 切换） | 140ms | ease-out |

Agent 状态字形（REQ-005）是持续动画，不走上表：`AppMotion.agentSpinPeriod` 0.9s 转一圈（工作中），`AppMotion.agentPulsePeriod` 1.4s 呼吸一次（等你，透明度 0.55–1）；减弱动态效果时两者都静止。

开启“减弱动态效果”时：`animation(reduceMotion: true)` 返回同时长的 ease-in-out，`AppMotion.transition(_:reduceMotion: true)` 返回 `.opacity`，即全部退化为淡入淡出。

### 0.5 状态栏

见 REQ-011 §2：30pt、12pt muted、无顶部分隔线。左侧 路径 · 项目 · 分支、`Remote · N attached`、`CPU N% · N GB`（FEAT-010 `ResourceMonitor.latestUsage`）；右侧 DEBUG 下的 Metal 指标、Claude 故障琥珀 chip（REQ-006）、`⇧⌘P Commands` 提示（可点击，打开命令面板，见 [FEAT-013](013-command-palette.md)）。前台进程 chip 与 Terminal / Git / Files 上下文标签已删除。

---

## 1. 现状审查（2026-03，已被 REQ-011 取代）

### 1.1 对比分析（openOwl vs Seedex AI）

| 维度 | Seedex AI | openOwl 现状 | 差距 |
|------|-----------|-------------|------|
| **背景层次** | 3 层深色（base/surface/elevated），卡片浮起感 | 单一 windowBackgroundColor，全部平铺 | 缺少层次感 |
| **侧边栏** | 深色毛玻璃 `.behindWindow`，透出壁纸 | NavigationSplitView 默认样式 | 缺少材质感 |
| **排版** | 大标题衬线体 + 正文无衬线 + SMALL CAPS 分区标签 | 全局 system font 11-12pt，无层次 | 字体单调 |
| **选中态** | accent 左竖条 + 圆角浅色背景 | 系统蓝色高亮行 | 缺少品牌感 |
| **留白** | 大量呼吸空间，行高宽松 | 信息密度高，22px 行高无间距 | 拥挤 |
| **Tab 栏** | 顶部简洁文字 + 选中下划线 | Toolbar pill 按钮 | 不够简洁 |
| **分区标题** | `SUMMARY` / `OUTLINE` 小型大写 + 间距 | `EXPLORER` / `CHANGES` 直接 semibold | 缺少设计感 |

### 1.2 Apple HIG 审查

根据 Apple Human Interface Guidelines：

- **Materials**: 应使用系统材质创建深度和层次，同时保持清晰度 → openOwl 当前使用语义调色盘的 base/surface/elevated 层次；旧的 `EffectView` 包装已移除
- **Color**: 颜色应表达交互性和视觉连续性 → openOwl 缺少统一的调色盘，颜色分散在各处硬编码
- **Layout**: 一致的布局让用户更自信 → openOwl 各面板内边距不一致（有的 8px、有的 10px、有的 12px）
- **Custom Interfaces**: 自定义界面应与平台惯例保持一致 → Tab 栏风格偏移了 macOS 原生感

---

## 2. 设计方案（旧提案）

> 以下为 2026-03 旧提案，已被 REQ-011 取代。

### Phase 1: 调色盘 + 侧边栏（最高优先）

#### 2.1 暗色调色盘

```swift
enum AppPalette {
    // 背景 4 层（从深到浅）
    static let base      = Color(nsColor: NSColor(red: 0.078, green: 0.078, blue: 0.086, alpha: 1)) // #141416
    static let surface   = Color(nsColor: NSColor(red: 0.110, green: 0.110, blue: 0.122, alpha: 1)) // #1c1c1f
    static let elevated  = Color(nsColor: NSColor(red: 0.141, green: 0.141, blue: 0.157, alpha: 1)) // #242428
    static let overlay   = Color(nsColor: NSColor(red: 0.173, green: 0.173, blue: 0.192, alpha: 1)) // #2c2c31

    // 文字 3 层
    static let textPrimary   = Color(nsColor: NSColor(white: 0.91, alpha: 1))  // #e8e8ed
    static let textSecondary = Color(nsColor: NSColor(white: 0.56, alpha: 1))  // #8e8e93
    static let textTertiary  = Color(nsColor: NSColor(white: 0.35, alpha: 1))  // #5a5a5f

    // 边框
    static let border     = Color.white.opacity(0.06)
    static let borderHover = Color.white.opacity(0.12)

    // 强调色（柔和蓝）
    static let accent = Color(nsColor: NSColor(red: 0.42, green: 0.71, blue: 0.93, alpha: 1)) // #6cb4ee
}
```

HIG 依据：macOS Dark Mode 推荐使用有深度的暗色层次，而非纯黑。纯黑 #000000 在 OLED 上可以，但在 LCD 上显得"洞"一样。暖灰色底（#141416 偏蓝灰）更柔和。

#### 2.2 侧边栏选中样式

当前选中项用系统默认蓝色高亮行。改为 accent 左竖条 + 浅色圆角背景：

```swift
// 选中行
HStack(spacing: 0) {
    RoundedRectangle(cornerRadius: 1)
        .fill(AppPalette.accent)
        .frame(width: 3)
        .padding(.vertical, 4)

    content
        .padding(.leading, 8)
}
.background(
    RoundedRectangle(cornerRadius: 6)
        .fill(AppPalette.accent.opacity(0.12))
)
```

#### 2.3 分区标题样式

```swift
// 当前
Text("EXPLORER").font(.system(size: 11, weight: .semibold))

// 改为 small caps + tracking
Text("EXPLORER")
    .font(.system(size: 10, weight: .semibold))
    .tracking(1.5)
    .foregroundStyle(AppPalette.textTertiary)
```

### Phase 2: Tab 栏 + 内容层次

#### 2.4 Tab 栏下划线式

从 pill 按钮改为底部线条指示器：

```swift
// 当前
.background(RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.15)))

// 改为
VStack(spacing: 0) {
    Text(tab.title).font(.system(size: 13, weight: .medium))
    if isActive {
        Capsule()
            .fill(AppPalette.accent)
            .frame(height: 2)
            .matchedGeometryEffect(id: "tabIndicator", in: tabNamespace)
    }
}
```

`matchedGeometryEffect` 让下划线在 Tab 切换时平滑滑动。

#### 2.5 面板内边距统一

| 位置 | 当前 | 统一后 |
|------|------|--------|
| 面板头部 horizontal | 8/10/12 不一 | 12 |
| 面板头部 vertical | 4-6 | 8 |
| 面板头部高度 | 28px | 32px |
| 列表行高 | 22px | 26px |
| 列表行内边距 | 8 | 10 |

### Phase 3: 排版 + 微交互

#### 2.6 字体层次

```swift
enum AppFonts {
    // 面板大标题（文件名、commit 标题等）
    static let title = Font.system(size: 16, weight: .semibold)

    // 分区标题（CHANGES, STAGED, EXPLORER 等）
    static func sectionHeader() -> Font {
        .system(size: 10, weight: .semibold)
    }
    static let sectionTracking: CGFloat = 1.5

    // 正文
    static let body = Font.system(size: 12)

    // 辅助标签
    static let caption = Font.system(size: 10)

    // 代码/路径
    static let mono = Font.system(size: 11, design: .monospaced)

    // Badge
    static let badge = Font.system(size: 9, weight: .medium)
}
```

#### 2.7 微交互

| 交互 | 实现 |
|------|------|
| Tab 切换 | `matchedGeometryEffect` 下划线滑动 |
| 侧边栏 hover | `overlay` 背景 `.animation(.easeIn(duration: 0.1))` |
| 面板折叠 | `spring(duration: 0.25, bounce: 0.1)` |
| Git badge 出现 | `.transition(.scale.combined(with: .opacity))` |
| Quick Open 弹出 | `.transition(.move(edge: .top).combined(with: .opacity))` （已有） |

#### 2.8 空状态设计

```swift
VStack(spacing: 12) {
    Image("MenuBarIcon")  // 猫头鹰 icon
        .resizable()
        .frame(width: 40, height: 40)
        .opacity(0.3)

    Text("No commits yet")
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(AppPalette.textSecondary)

    Text("Make your first commit to see the graph")
        .font(.system(size: 11))
        .foregroundStyle(AppPalette.textTertiary)
}
```

---

## 3. 实施计划（旧提案）

| 阶段 | 改动 | 影响文件 | 预估 |
|------|------|---------|------|
| **P1-1** | AppPalette 调色盘 | Constants.swift | 小 |
| **P1-2** | 分区标题 tracking + textTertiary | 所有面板 header | 小 |
| **P1-3** | 侧边栏选中竖条 | ProjectRail.swift | 中 |
| **P2-1** | Tab 栏下划线 + matchedGeometryEffect | ContentView.swift | 中 |
| **P2-2** | 面板内边距统一 32px header + 26px 行高 | 所有面板 | 中 |
| **P2-3** | 内容区背景层次 (surface vs base) | ContentView.swift | 小 |
| **P3-1** | 微交互动画 | 各处 | 小 |
| **P3-2** | 空状态猫头鹰 | Git/FileExplorer | 小 |

---

## 4. 设计原则

1. **层次优先于装饰**: 用背景色深浅区分层级；只有卡片和检视面板用 1pt 边框（REQ-011）
2. **呼吸感**: 宁可留白多一点，不要信息挤在一起
3. **统一 token**: 所有颜色/字体/间距/动效都从 AppPalette/AppFonts/AppSpacing/AppMotion 取，不硬编码
4. **动画克制**: 只在状态切换时加动画，不加无意义的装饰动画；减弱动态效果时只淡入淡出
5. **macOS 原生**: 系统字体、系统红绿灯，不自造 blur

## 5. 相关需求

- [REQ-011 Zed 风格界面重构](../requirements/REQ-011-zed-ui-redesign.md)

## 6. 更新记录

| 日期 | 说明 |
|------|------|
| 2026-03-16 | 创建设计方案 |
| 2026-07-28 | 信息架构对齐 Muxy：左栏改为 `ProjectRail`（见 FEAT-006）；调色盘/选中竖条等 Phase 1 token 部分落地 |
| 2026-07-31 | `RailChrome.hairline` / `RailChrome.background` 并入 `AppPalette.border` / `AppPalette.elevated`——两者取值相同，保留两个 token 会在调色时漂移；`RailChrome` 只保留尺寸常量 |
| 2026-08-01 | 抽出 `SelectableRowChrome` + `panelToolHeader` 共享修饰器；Right Dock Files/Git 列表选中态与工具栏 chrome 对齐 `ProjectSessionList` |
| 2026-08-01 | SSOT 闭环：`SelectableRowMetrics` + AppKit `AccentBarTableRowView`（文件树 outline 去掉系统蓝选中）；`ProjectSessionList` / rail popover 迁到同一 `selectableRowChrome` |
| 2026-11-13 | REQ-005：新增 `agentTask` 与 `AppMotion.agentSpinPeriod` / `agentPulsePeriod`（Agents 区与 tab chip 的状态字形） |
| 2026-11-08 | REQ-011 T7：新增 `AppMotion.viewMode`（140ms，Markdown Source / Preview 淡入淡出） |
| 2026-11-08 | REQ-011 T6：新增 `paletteSelected`（命令面板选中行）；状态栏 `⇧⌘P Commands` 改为按钮，快捷键文字读 `AppCommand` 注册表 |
| 2026-11-08 | REQ-011 T1：`AppPalette` 从系统语义色换成设计稿 token（动态亮/暗色），新增 `AppMotion` 与侧栏 / 检视面板 / 卡片 / tab 行尺寸；分区标题改句首大写 12/500；状态栏改版。旧提案 §1–§3 标为已取代，状态改 🟡 In Progress |
