# FEAT-004: 文件浏览器

> 状态：✅ Done | 创建日期：2025-12-20 | 完成日期：2026-03-10

---

## 1. 功能概述

NSOutlineView 驱动的文件树 + 模糊搜索 Quick Open + Git 状态标注 + 文件操作（复制/剪切/粘贴/删除/重命名）。文件树住在检视面板的 Files 页；文件以 tab 在主卡片里打开和编辑（REQ-011 T4 起，`EditorStore` + `EditorCard`，§3.8）。

## 2. 用户流程

### 文件树
1. 项目切换时自动扫描（浅扫描 ~1ms，后台全量扫描带 gitignore）
2. 目录按需展开（lazy scan），避免初始加载大型项目卡顿
3. 文件名旁显示 Git 状态标记（A/M/D/R/U），目录继承最高优先级子文件状态

### Quick Open
1. Cmd+P 打开搜索面板（**不要求 Files tab 先被打开**：面板立即出现，文件索引若未就绪则在后台扫描完成后自动填充）
2. 输入关键字，模糊匹配文件名（支持路径回退搜索）
3. 方向键选择，Enter 以临时 tab 在主卡片打开文件（不展开检视面板）；文件在树里时同步选中
4. 搜索目标跟随当前侧栏活动项目；切项目后即使 Files tab 未打开，也不会回答上一个项目的文件
5. 输入框始终持有键盘焦点：面板打开后输入、↑/↓、Enter、Escape 都由它接管，不会被终端抢走（实现见 `QuickOpenField`）
6. Enter 打开后键盘焦点交给编辑器的文本视图，可以直接输入

### 打开与编辑文件（REQ-011 T4）
1. Files 树**单击**文件 → 以**临时 tab**（preview）打开：标签斜体；已有临时 tab 时被新的替换（同一位置），同一时刻最多一个临时 tab
2. **双击**树里的文件、双击 tab、开始编辑、⌘S 任一发生 → 固定（pin），标签恢复正体
3. 终端里 ⌘ 点击文件路径同样以临时 tab 打开（不再展开检视面板）
   - ⌘P、树里双击（固定打开）、终端 ⌘ 点击、diff 卡片的 Open file 打开后，键盘焦点移进编辑器；树里单击的临时打开把焦点留在树上，方便继续用方向键浏览
4. 打开或点文件 tab → 主卡片切到编辑器（`front = .editor`）；点终端 tab、`+`、⌘T、⌘1–9、⌃1–9、View › Terminal → 切回终端。两者都常驻，只切 opacity / 点击
5. 编辑后 tab 的 × 变成圆点（hover 时仍是 ×），卡片头部显示 “Edited”；关闭 dirty tab（×、⌘W）弹 **Save / Don't Save / Cancel**：Save 写盘成功才关，写盘失败弹窗并保留 tab；Don't Save 丢弃改动；Cancel 什么都不做
6. 编辑中文件在磁盘上被改（终端里 `echo x >> a.swift` 等）→ 卡片头部下方出现黄色横幅 “This file changed on disk while you were editing.”：**Reload from disk** 丢掉本地改动并读入磁盘版本；**Keep mine** 保留改动，下一次 ⌘S 直接覆盖磁盘版本；**Show diff** 以 diff tab 打开该文件的 **git** diff（磁盘版本对 index / HEAD）。没有“未保存缓冲区对磁盘版本”的 diff 来源，所以这里显示的是磁盘上相对仓库的改动，不是你的编辑与磁盘之间的差异
7. 文件 tab 在前时，状态栏右侧显示 `Ln X, Col Y · 语言 · UTF-8 · LF`（CRLF 文件显示 CRLF）

### Markdown 预览（REQ-011 T7）
1. `.md` / `.markdown` 文件 tab 的卡片头部多一个 **Source | Preview** 分段控件和 `⇧⌘V` 提示；按 ⇧⌘V、点分段、View › Markdown Preview 或命令面板 “Toggle Markdown Preview” 在源码和渲染预览之间切换，淡入淡出 140ms
2. 模式按 tab 记，只在本次运行内有效；新打开的 tab（包括临时 tab 被替换）一律从 Source 开始。大文件模式（≥ 10 MB，只读）的 tab 没有预览
3. 预览是阅读排版：最大宽 720 居中、顶部留 40pt；正文 15pt、行高约 1.75；H1 26 / H2 18 / H3 16（600 字重）；段落间 14、H1 / H2 上方 28、标题下方 10
4. 渲染的内容：标题、段落、强调 / 加粗 / 删除线、行内代码（等宽 13、`selected` 底、琥珀色字）、链接（强调色，点击按终端链接同一套规则 `GhosttyOpenURLPolicy` 筛查后交给默认浏览器；相对路径链接会被拦下并提示）、有序 / 无序列表（可嵌套，有序列表沿用源文件的编号）、代码块（等宽 13、`windowBase` 底、1pt 边、圆角 8、内边距 14×16，超宽横向滚动）、引用（可嵌套，左侧竖条）、分隔线、表格（GFM，按列对齐，表头 `selected` 底）、HTML 块（按源码显示在代码块里）。图片不加载，只占一行显示图标 + alt 文本；句子中间的图片只显示变暗的 alt 文本
5. 不渲染：任务列表的复选框（`[ ]` 按原文显示）、行内 HTML（按原文显示）、脚注、数学公式；代码块没有语法高亮；行内代码没有边框（SwiftUI `Text` 的行内样式画不了边框和圆角）
6. 预览里可以选中复制文字。源码编辑器始终挂在预览下面，切回 Source 时撤销栈、光标都还在；预览显示时编辑器交出键盘焦点，不会在看不见的地方打字
7. 磁盘上的文件被外部改动（例如终端里的 Claude 改了 CLAUDE.md）、tab 重新读入后，预览在原滚动位置重新渲染
8. 预览显示时，状态栏右侧把 `Ln X, Col Y …` 换成 `Markdown · N words`（按源码分词计数）

### 文件操作
- Cmd+C 复制 / Cmd+X 剪切 / Cmd+V 粘贴
- Delete 移入废纸篓
- 右键重命名

### 编辑器 Tab 恢复
1. 每个项目独立记录已打开文件 tab 路径与当前 active tab
2. App 重启或切回项目时按磁盘当前内容重新加载文件
3. 不持久化未保存的编辑缓冲区；项目/worktree/free terminal 上下文变更前同步执行 dirty tab auto-save
4. tabs、dirty buffer 与 editor session 住在 `EditorStore`（与 App 同寿命），检视面板开合、切 Files / Changes 都不影响；编辑器视图 `EditorCard` 常驻在主卡片里
5. 临时 tab 不写入 session；恢复出来的 tab 都是固定 tab

## 3. 技术实现

### 3.1 数据结构

```swift
struct FileExplorerNode: Identifiable, Hashable {
    let id: String      // 绝对路径
    let url: URL
    let name: String
    let isDirectory: Bool
    let gitState: FileGitState?
    let children: [FileExplorerNode]?  // nil = 未扫描（lazy）
}
```

### 3.2 扫描策略

1. **浅扫描**（maxDepth=1）: 项目打开时立即执行，展示顶层目录结构
2. **全量扫描**: 后台线程递归扫描，注入 gitignore + git status
3. **扫描边界**: 嵌套 Git repo/worktree 与常见依赖/构建目录只保留目录节点，避免打开 `~/.openowl/workspace` 时递归索引所有子项目
4. **按需展开**: `expandDirectory()` 用户展开目录时单独扫描该目录
5. **缓存**: `projectScanCache` 按项目路径缓存，切换项目时即时恢复
6. **尾随刷新**: 扫描进行中再次收到 watcher 或手动刷新请求时记录一次待刷新；当前扫描结束后立即补跑，避免互斥窗口内的文件变化被丢弃
7. **项目切换隔离**: 切换项目时立即清空旧 `currentGitContext`；目标项目无缓存时同步清空 `searchableFileNodes`，Quick Open 在新项目扫描完成前不会展示或打开旧项目文件
8. **浅扫描提交门禁**: 浅层扫描结束、写入 `rootNodes` / `nodeIndex` 前核对启动扫描时捕获的 `projectURL`；切换项目后才结束的旧扫描不得覆盖新项目 UI

### 3.3 Git 状态映射

```
classifyGitState: GitFileChange → FileGitState
  U → conflicted | D → deleted | R/C → renamed
  A/?/untracked → added | M/T → modified
```

目录状态 = `mergeGitState` 递归合并子文件状态（取最高优先级）。

### 3.4 模糊搜索算法

`fuzzyMatch(name:path:query:)`:
1. 先对文件名做模糊匹配（字符按序出现即可）
2. 评分因子：精确匹配 +1000、前缀 +600、连续匹配 +8、词首 +12、早期位置 +10、深度惩罚 -3/层
3. 回退：文件名不匹配时尝试路径子串匹配（得分较低）
4. 返回 Top 50 结果

### 3.5 忽略规则

- **硬编码隐藏**: `.git`, `.DS_Store`, `.build`, `DerivedData`, `ghostty-resources`, `GhosttyKit.xcframework`
- **硬编码懒加载**: `node_modules`, `.pnpm`, `.next`, `.turbo`, `.cache`, `dist`, `build`, `coverage`, `.expo`, `.vercel`, `.netlify`, `.parcel-cache`, `.svelte-kit`, `.nuxt`, `Pods`, `.gradle`, `target`, 以及包含 `.git` 标记的嵌套 repo/worktree
- **gitignore**: 通过 `git ls-files --others --ignored` 获取，压缩冗余前缀（`compactDirectoryPrefixes`）

### 3.6 编辑器 Session 持久化

- 读写方：`EditorStore`（REQ-011 T4 起；此前是 `FileExplorerView` 的 `@State`）。键与格式不变
- 存储位置：`UserDefaults` key `openowl.fileExplorer.editorSessions.v1`
- 命名空间：项目根目录标准化绝对路径
- 内容：最多 10 个打开文件路径 + active file path；临时 tab 不写入（active 是临时 tab 时由 `normalize` 落到最后一个固定 tab）
- 恢复：过滤不存在路径、目录、无法取得 size 的文件，以及不允许自动读取的文件。普通文本 `>= 50 MB` 不自动 restore/reload；图片 `> 50 MB` 不读取（恰好 50 MB 仍允许）
- `fileSize(for:)` 与磁盘签名中的 size 缺失时返回 `nil`，不再以 `0` 绕过大文件与图片上限
- 已打开 tab 记录磁盘签名（mtime + size + inode/fileIdentifier）；重复打开或切回 tab 时，非 dirty tab 会按磁盘当前内容刷新，dirty tab 不覆盖用户未保存编辑
- **所有读取失败走同一个收尾** `failFileRead(_:closingTab:reason:message:)`。open / restore / reload × 图片 / 文本共 8 条失败路径此前各写各的，已漂移出三种契约（一种报错、一种静默关 tab、一种让 spinner 永转）。统一后的规则：
  - open（`closingTab: true, persistRemoval: true`）：失败 tab 从内存和已保存 session 一并移除
  - restore（`closingTab: true, persistRemoval: false`）：失败 tab 只从本次内存恢复结果移除，保留已保存 session，供下次启动/切回项目重试
  - reload（`closingTab: false`）：tab 已有可用内容，只停止假装刷新成功
  - 失败 URL 持有 pending activation 时同时结束 `isEditorLoading`，避免现有编辑器被 overlay 持续遮挡
  - **所有读取失败都不推进 `tabDiskSignatures`** —— 推进等于标记「已与磁盘同步」，会让 `reloadOpenTabFromDiskIfNeeded` 永久跳过该 tab，一次瞬时解码失败会让文件到重启前都是陈旧的
- **打开失败不落地空缓冲区**：权限被拒、文件在 stat 后被删、内容非 UTF-8 都会关闭该 tab 并报错。若代之以空字符串，磁盘签名校验仍会通过（磁盘没变），用户会看到一个可编辑的空文档，首次 ⌘S 就把原文件截断
- **上下文变更先否决、后执行**：`ProjectStore` 在项目/worktree/free terminal 切换或删除的任何副作用前同步调用 editor preflight；auto-save 失败则整个 action 不发生，不会先切换 `activeProjectID` 或 terminal namespace 再恢复旧状态。`activeKind` 监听覆盖 free terminal A → B
- **异步 worktree 操作分阶段审批**：创建 worktree 在首个 Git 副作用前审批；Git 成功后先把新 worktree 登记为 inactive，实际激活时再次审批。归档 active worktree 则在任何 `await` / Git 副作用前审批并切到 parent，归档 in-flight 期间禁止重新激活
- **三个保存出口共享签名冲突否决**：⌘S、关闭 dirty tab 时选 Save、上下文变更前 save-all 都调用 `saveTab`；磁盘签名与打开时不一致或无法取得签名时拒绝覆盖，保留 dirty buffer。签名不一致的拒绝把该 tab 记入 `conflicts`，卡片显示磁盘变更横幅（⌘S 不再另写错误行）
- **覆盖授权只来自 Keep mine**（替代旧的“再按一次 ⌘S 覆盖”）：`resolveConflict(url, .keepMine)` 把当时的磁盘签名记入 `pendingOverwriteConfirmation`，下一次 ⌘S（或关闭时选 Save）可以覆盖这一版本；授权按签名记，之后磁盘再变则授权作废、横幅重新出现。批量保存（⌘Q、切上下文）从不消费授权。`.reload` 清掉 dirty 后走普通 reload（新 `NSTextStorage`）。文件已不可用时不推进基线；覆盖成功后清除旧的保存失败横幅
- **冲突的发现时机**：FileWatcher 事件（`reloadOpenTabsAfterFileSystemChange`）与切回 / 重复打开 tab 时，dirty tab 的磁盘签名既不等于读入时的签名、也不等于已授权覆盖的签名 → 记入 `conflicts`；clean tab 照旧自动 reload
- **关闭 dirty tab 先问 Save / Don't Save / Cancel**（`EditorStore.close(_:) -> Bool`，对话框可注入以便测试）：只有 Don't Save 会丢掉 buffer；Save 写盘失败或 storage 已被驱逐时弹窗并保留 tab。关闭 active tab A 后自动选择相邻 tab B，并通过正常 `switchToTab` / reload 流程核验 B 的磁盘内容
- **错误横幅在两处都渲染**：`FileErrorBanner` 同时挂在 Files 检视面板和 `EditorCard`。编辑器常在面板收起时使用，保存失败必须在编辑器里看得到
- **未保存名称按 editor 隔离聚合**：`EditorStore` 以自己的 token 发布 dirty tab 名称（`dirtyTabs` 的 `didSet`）给 `FileExplorerStore.publishUnsavedTabNames`。`AppDelegate` 读取 flattened、sorted 的计算结果，并与终端确认合并成一个退出提示。store 与 App 同寿命：窗口关闭时先 save-all + flush，写不进去的文件名继续留在列表里，⌘Q 仍会提示
- 磁盘 reload 提交的是**新的** `NSTextStorage`，不改写编辑器持有的那个：直接 `replaceCharacters` 会绕过 `TextView.replaceCharacters`，让 `CEUndoManager` 保留指向旧内容的 range，后续 undo 会重放越界 range 抛出无法 catch 的 `NSRangeException`
- 编辑器（`EditorCard` 里的 `SourceEditor`）的 SwiftUI identity 是 `ObjectIdentifier(storage)`——跟随 **storage 对象是否被替换**，而不是磁盘状态。**不要改回磁盘签名**：`write(to:atomically:true)` 会替换 inode，所以每次 ⌘S 签名都会变，编辑器会被重建、`setTextStorage` 随之 `clearStack()` 清空撤销历史（见测试 `fileEditorDiskSignature_changesForOwnAtomicSaveOfSameLengthContent`）。reload 换对象 → 重建（光标夹取后恢复）；save 不换对象 → 编辑器原地存活
- 每个 URL 的异步读取使用独立 request identity，并携带 project session generation 与读取前磁盘签名；提交结果前再次核验 request、session 与磁盘签名，过期读取不会覆盖较新内容
- 打开/恢复/reload 的 pending activation 与读取身份分离；一个文件的 reload 完成不会清除另一个文件的待激活状态
- 只有 reload（storage 对象被替换）才重建编辑器视图，光标位置按新 buffer 长度夹取后恢复；scroll 与 focus 不跨 reload 保留 —— 这是不触发 undo 越界崩溃的代价。保存不重建，编辑器交互状态完整保留
- 日志：`[file-editor-state]` 记录 `persist` / `restore` / `restore-skip` / `clear`

### 3.7 文件操作与编辑器状态一致性

- rename 与剪切粘贴成功后，按原路径到新路径的映射原子迁移所有 URL-keyed 编辑器状态：open/active/pending/heavy tab、text/image storage、磁盘签名、读取请求，以及 dirty/large/huge 集合；目录操作同时迁移全部已打开后代
- 多文件 cut/move 部分失败时，pasteboard 仅保留失败 URL，并继续保留 cut pending；移除目标冲突后再次粘贴仍执行 move，已成功移动的 URL 不会重复处理
- 复制不会迁移现有 tab；文件系统操作失败时不提交任何编辑器 URL 状态变化
- rename/move 执行前检查目标 URL 映射是否与另一已打开 tab（含目录后代）碰撞；存在碰撞时阻止磁盘操作并显示错误，避免字典重复 key 崩溃或两个 buffer 归并
- 删除成功后立即从 tree、node index、search、selection、preview 与 Quick Open 裁剪目标及其后代，不等待 FileWatcher 下一轮扫描
- App 内删除 dirty 文件或包含 dirty tab 的目录会被阻止；成功删除会关闭 clean tab
- 外部删除 clean 文件时关闭 tab；dirty tab 的内存 buffer 保留，并显示 backing file missing 错误，避免未保存内容丢失
- rename/move 打断首次打开读取时，将 pending activation 映射到新 URL，并从新 URL 重启完整 activation 流程；成功或失败均按统一读取收尾结束 pending/loading，不把首次打开降级成 reload

### 3.8 EditorStore 与主卡片（REQ-011 T4）

```
openOwl/Features/Editor/
├── EditorStore.swift   # @MainActor @Observable：tab、buffer、签名、读取门禁、session、冲突；会话 / 签名 / 读取 / URL 迁移策略类型
├── EditorCard.swift    # 卡片编辑器：头部、错误横幅、磁盘变更横幅、SourceEditor / 图片预览 / 大文件只读、⌘S、Markdown 预览叠层
└── MarkdownPreview.swift # Markdown → MarkdownBlock（纯函数）+ SwiftUI 渲染（REQ-011 T7，§3.9）
```

- `EditorStore` 由 `openOwlApp` 创建（持有 `FileExplorerStore`、`ProjectStore`），经 environment 注入；init 时向 `ProjectStore` 注册 context-change approver（save-all 失败则否决，并弹保存失败对话框）
- `EditorTab { url, kind: .file | .diff(DiffTarget), isPreview, showsMarkdownPreview }`；`id` 为 `.file(url)` 或 `.diff`（同一文件的 diff 与文件 tab 可以同时打开）。diff tab 见 [FEAT-003](003-git-changes.md) §3.6
- `front: .terminal | .editor`：`open` / `select` / `openDiff` / `selectDiff` 设为 `.editor`，`focusTerminal()` 设回 `.terminal`；最后一个文件 tab 关闭（且没有 diff tab）或上下文切换清空 tab 时回到 `.terminal`
- 入口：`open(url, preview:, focusEditor:)`（树单击 / 双击、⌘P、终端 ⌘ 点击）、`select`、`pin`、`close`、`closeActiveTab`、`saveActiveTab`、`resolveConflict(url, .reload | .keepMine)`、`deleteNodes` / `approveMoves` / `migrateEditorState`（树的文件操作）；diff：`openDiff(target, url:)`、`selectDiff`、`closeDiff`
- 打开后聚焦：`open(..., focusEditor: true)` 记下 `pendingEditorFocusURL`；`EditorCard` 在该文件在前、读取完成（`isEditorLoading` 落下、storage 就绪）时，下一轮 runloop 让 `SourceEditor` 的文本视图成为 first responder，再 `editorFocusDidLand()` 清掉请求。图片 tab 没有文本视图，不聚焦
- 生命周期由常驻的 `EditorCard` 驱动：`onAppear → attach()`（`FileExplorerStore.setProject` + 恢复 session）、`activeKind` 变化 → `activeContextDidChange()`（flush → setProject → 清空 → 恢复，顺序与原 `FileExplorerView` 一致）、`fileSystemRevision` 变化 → `reloadOpenTabsAfterFileSystemChange()`、`onDisappear → detach()`（save-all + flush）
- 临时 tab 替换：旧临时 tab 以 `selectsNeighbor: false` 移除（不激活邻居），新 tab 插到原位置并在读取成功后激活；若新 tab 读取失败，它自己的移除发现没有 active tab，再选邻居
- 快捷键：⌘S 是 `EditorCard` 上 `front == .editor` 时才挂的隐藏按钮；⌘W 由 `AppDelegate` 的键盘监听和 Terminal › Close Tab 菜单两处在 `front == .editor` 时都转给 `closeActiveTab()`；⌘T 菜单在编辑器在前时也可用（先切回终端再新建）。其余终端快捷键与 Escape / ⌃C 回落在编辑器在前时都不处理
- Tab 行文件组：1×16 竖线后每个文件一个 chip：扩展名标记（swift 暖色、md 强调色）、文件名（临时 tab 斜体）、关闭钮（dirty 时 7pt 圆点）；单击选中、双击固定、右键 Keep Open / Close。选中底色与终端组共用一个 `matchedGeometryEffect`，在两组之间滑动
- `FileExplorerView` 只剩文件树 + 头部（“Files”、当前文件夹名、⌘P 提示（可点）、刷新）；树控制器新增 `onOpenFile`（双击文件）

### 3.9 Markdown 预览（REQ-011 T7）

- 引擎：系统 `AttributedString(markdown:options:)`，`interpretedSyntax: .full`、`allowsExtendedAttributes`、`returnPartiallyParsedIfPossible`。不引入依赖，不用 WKWebView
- `MarkdownDocument.blocks(from:)`（纯函数）：按 `runs[\.presentationIntent]` 切出叶子，每个叶子的 intent components 从外到内排成路径；相邻、最外层 identity 相同的叶子归为一个块，递归建树。`header` → `.heading`；`paragraph` → `.paragraph`（只含图片的段落 → `.image(alt:)`）；`codeBlock(languageHint)` → `.codeBlock`（去掉末尾换行）；`blockQuote` → `.blockQuote([块])`；`orderedList` / `unorderedList` → `.list(ordered:items:)`，每项按 `listItem(ordinal)` 分组；`table(columns)` → `MarkdownTable`（对齐、表头、行；源文件里留空的单元格补空串，保证每行列数一致）；`thematicBreak`；没有 presentation intent 的 run（HTML 块）→ `.codeBlock(language: "html")`。行内文字保留解析器的属性（强调、行内代码、链接、图片 URL）
- `MarkdownInline.styled`：渲染时给行内代码设等宽 13、`modified` 前景、`selected` 背景，句中图片的 alt 文本设 `textFaint`；强调 / 加粗 / 删除线 / 链接由 SwiftUI `Text` 按解析器属性绘制，链接颜色取 `.tint(accent)`
- `MarkdownPreview(storage:)`：`ScrollView` 里的 `VStack` 按 §2 的规格排版，`textSelection(.enabled)`。`.task(id: ObjectIdentifier(storage))` 在后台解析（`Task.detached`），所以 reload 换 storage 时重新渲染而 `ScrollView` 不重建、滚动位置保留；`NSTextStorage.didProcessEditingNotification` 计数，150ms 去抖后再解析一次。`openURL` 换成 `GhosttyOpenURLPolicy.handleUntrusted`
- `EditorStore`：`EditorTab.showsMarkdownPreview`（默认 false，随 tab 一起迁移 / 关闭，不进 session）；`activeTabSupportsMarkdownPreview`（活动 tab 是 Markdown、storage 已就绪、不是大文件模式）、`showsMarkdownPreview`、`canToggleMarkdownPreview`（再加上编辑器在前、diff 不在前）、`toggleMarkdownPreview()`
- `EditorCard`：`SourceEditor` 与 `MarkdownPreview` 叠在 ZStack 里，预览显示时编辑器 `allowsHitTesting(false)`；预览出现时若编辑器文本视图是 first responder 就交出（`makeFirstResponder(nil)`）；`isReadyForFocus` 在预览显示时不成立，⌘P 等打开请求的聚焦等切回 Source 再落下。过渡 `AppMotion.viewMode`（140ms）
- 命令：`AppCommand.toggleMarkdownPreview`（View 菜单 “Markdown Preview”，⇧⌘V），可用条件 `AppCommandState.canToggleMarkdownPreview`；其他时候禁用，⇧⌘V 照常交给终端。见 [FEAT-013](013-command-palette.md) §2.1
- 状态栏：`StatusBarMarkdownWords`，`MarkdownDocument.wordCount`（`enumerateSubstrings(.byWords)`）

## 4. 注意事项

- NSOutlineView 比 SwiftUI List 性能好得多（支持 10k+ 节点零卡顿）
- 文件预览限制 160KB，检测二进制文件（null byte 检测）
- 剪切操作通过 UserDefaults flag 标记，粘贴时判断是复制还是移动
- 目录树变更通过 FileWatcher 自动刷新
- Editor tab session 只保存路径和 active tab，不持久化文件内容本身；内存中的 tab 内容通过磁盘签名判断是否需要刷新

## 5. 相关需求

- [REQ-003: 文件浏览器](../requirements/REQ-003-file-explorer.md)

## 6. 更新记录

| 日期 | 说明 |
|------|------|
| 2026-11-08 | REQ-011 T7：Markdown 文件 tab 的 Source / Preview 切换（头部分段控件、⇧⌘V、View › Markdown Preview、命令面板），按 tab 记、新 tab 从 Source 开始；系统 `AttributedString(markdown:)` 解析成 `MarkdownBlock` 后用 SwiftUI 渲染（标题、段落、行内样式、列表、代码块、引用、分隔线、表格、HTML 块按源码、图片只显示 alt）；源码编辑器常驻在预览下面；reload / 编辑后 150ms 去抖重渲染并保留滚动位置；链接走 `GhosttyOpenURLPolicy`；状态栏 `Markdown · N words`。新增 `MarkdownPreviewTests` 与 EditorStore / AppCommand 用例 |
| 2026-11-08 | REQ-011 T5：`EditorTab.Kind` 加 `.diff(DiffTarget)`，`EditorStore` 增 `openDiff` / `selectDiff` / `closeDiff`（细节见 FEAT-003 §3.6）；磁盘变更横幅加 Show diff（打开该文件的 git diff，不是缓冲区对磁盘）；⌘P、树双击、终端 ⌘ 点击打开后键盘焦点移进编辑器（`focusEditor` / `pendingEditorFocusURL`），树单击仍留在树上 |
| 2026-11-08 | REQ-011 T4：编辑器从检视面板搬进主卡片。编辑器状态与 tab 操作从 `FileExplorerView` 的 `@State` 原样迁到 `EditorStore`（session 键与格式不变；`ObjectIdentifier(storage)` identity、reload 换新 storage、读取 request / generation / 签名门禁、`failFileRead`、URL 迁移、context approver、⌘Q 未保存名称全部保留），视图迁到 `EditorCard`；新增临时 tab（单击 / ⌘P / 终端 ⌘ 点击，双击 / 编辑 / ⌘S 固定，不持久化）、Tab 行文件 chip、关闭 dirty tab 的 Save / Don't Save / Cancel、磁盘变更横幅（Reload from disk / Keep mine，取代“再按一次 ⌘S 覆盖”）、状态栏 Ln / Col；`FileExplorerView` 只剩文件树，删除 editor-only 模式、树 / 编辑器分隔条与编辑器开关。新增 `EditorStoreTests`（编辑器的持久化 / 策略测试一并从 `FileExplorerErrorHandlingTests` 移入）。完整 XCTest 500 tests / 49 suites 通过 |
| 2026-10-06 | 修复 ⌘P Quick Open，四层缺陷：(1) `presentQuickOpen` 在文件索引为空时（默认 dock 停在 Git tab、Files 从未打开）直接 `return`，导致 ⌘P 完全无反应——现在无条件打开面板，并在后台扫描结束后通过 `refreshQuickOpenIfPresented()` 回填结果（`refresh()` / `refreshFullOnly()` 完成时触发）。(2) 目标项目改为优先采用调用方传入的活动项目（`fallback ?? self.projectURL`），避免索引停留在旧项目时 ⌘P 打开旧项目文件。(3) 搜索框改用 AppKit `NSTextField`（`QuickOpenField`）：SwiftUI `TextField` + `@FocusState` 在 ghostty 终端 `NSView` 上拿不下 first responder，面板出现但输入/↑/↓/Escape 全部落到 shell（“不会聚焦” + “终端乱跑”）；现在在挂到 window 后显式 `makeFirstResponder` 并轮询重试 500ms，键命令走 `NSTextFieldDelegate`。(4) 根因兜底：SwiftUI 插入 overlay 会重建终端 wrapper，`TerminalNSView.viewDidMoveToWindow` 的 reattach 分支无条件重聚焦、把刚拿到的焦点抢回去；新增 `TerminalFocusPolicy` 门禁（当前 first responder 是 NSTextField/NSTextView 时不抢）。面板打开期间 Escape 由 AppDelegate 键盘监听接管。新增 5 个回归测试（冷启动立即展示、跨项目重定向、搜索框抢占 first responder、焦点不抢占策略） |
| 2026-08-27 | 修复文件树首行文字被从左侧裁掉的显示问题。根因是 `scrollRowToVisible` 在选中一个嵌套较深的文件时，会把 clip view 水平滚动到右侧来露出该行（其 cell 右缘超出面板），导致所有更浅的行被整体向左推、首字符和图标被裁掉；同时 `autoresizesOutlineColumn=false` + 只在 `viewDidAppear` 调一次 `sizeLastColumnToFit()` 会让列宽小于面板实际宽度，在右侧留下一段空白。修复：引入 `TreeClipView`（`NSClipView` 子类，把水平滚动原点恒定为 0——文件树只截断名称，永不横向平移），并在 `viewDidLayout` 里按 outline view 实际宽度同步列宽（带变更守卫，稳态零开销）。详见 postmortem `2026-08-27-file-tree-horizontal-clip.md` |
| 2026-08-09 | 多文件 cut/move 部分失败后，pasteboard 仅保留失败 URL 和 cut pending，重试继续执行 move；rename/move 打断 pending initial read 时按新 URL 重启完整 activation，并正确结束 pending/loading。定向 FileExplorer 35 tests，完整 XCTest 419 tests / 35 suites 通过；SPM patch 已应用且 `git diff --check` 通过 |
| 2026-08-09 | 文件 rename/cut-move 原子迁移全部 URL-keyed editor state，目录操作覆盖后代；操作前检测 open-tab 目标碰撞并阻止磁盘修改。删除立即裁剪 tree/index/search/selection/preview/Quick Open，App 内 dirty 删除被阻止、clean tab 关闭，外部删除 dirty 文件保留 buffer 并报告 backing file missing。定向 FileExplorer 34 tests、完整 XCTest 416 tests / 35 suites 通过；SPM patch 已应用且 `git diff --check` 通过 |
| 2026-08-09 | 项目切换立即清理旧 Git context 与无缓存目标的 Quick Open 数据；浅扫描提交结果前核对 captured project URL，阻止旧项目扫描覆盖新项目 UI，并新增跨项目 Quick Open 回归测试 |
| 2026-08-09 | 文件树刷新采用尾随刷新语义：扫描进行中收到的新请求不会直接丢弃，而是在当前轮完成后立即补跑一次 |
| 2026-08-09 | FileWatcher 事件新增 editor revision 通知；所有已打开且未编辑的 tab 会按磁盘签名立即 reload，不再等切换 tab 才更新 |
| 2026-08-04 | 文件树/编辑器分隔条的 `DragGesture` 补上 `coordinateSpace: .global`。分隔条夹在两个面板之间，拖宽文件树会带着分隔条一起右移，`.local` 的坐标原点跟着走、每帧把 translation 抵消掉，拖动因此原地振荡。RightDock 的宽度手柄早修过同款问题并留了注释，这处漏改 |
| 2026-08-01 | `EditTracker.destroy()` 不再清空 `controller`——单个 tracker 被所有 tab 的编辑器共用，而 SwiftUI 在 `.id(storage)` 重建时先注册新 controller、后拆卸旧的，清空会把活着的实例置 nil，使 `relayout()` 此后永久静默失效（软换行宽度再也修不上）；`controller` 是 weak，无需手动清 |
| 2026-08-01 | 文件树 outline 选中改用 `AccentBarTableRowView`（accent 左竖条 + 浅色圆角底），与 SwiftUI `selectableRowChrome` 共用 `SelectableRowMetrics`，去掉系统蓝高亮 |
| 2026-07-31 | 上下文切换/删除改为副作用前同步 editor preflight；补齐 dock 折叠常驻、三保存出口签名冲突否决、tab 关闭后正常切换/reload、自动读取上限、open/restore 失败持久化差异与 unsaved names 生命周期 |
| 2026-07-31 | `fileSize(for:)` 改返回 `Int?`——`?? 0` 会同时废掉 large-mode、50MB 确认框和图片上限三道保护；未知大小改为按大文件保守处理 |
| 2026-07-31 | 8 条读取失败路径统一到 `failFileRead`（此前三种契约互不一致）；关 tab 保存失败不再销毁 buffer；错误横幅在 editor-only 模式也渲染；⌘Q 增加未保存守卫；`saveAllDirtyTabs` 元组改具名 `SaveFailure` |
| 2026-07-31 | 修 `6c52eda` 回归：编辑器 identity 从磁盘签名改为 `ObjectIdentifier(storage)`——原子保存会换 inode，旧写法导致每次 ⌘S 重建编辑器并清空撤销栈；补测试固化该事实 |
| 2026-07-31 | 打开失败不再折叠成空缓冲区（避免 ⌘S 截断原文件）；切项目保存失败时保留脏标记与 tab 并弹窗；磁盘 reload 改为提交新 `NSTextStorage` + 签名折进编辑器 identity，修复 undo 越界崩溃并保留光标 |
| 2026-07-30 | 编辑器异步读取增加 request/session/磁盘签名提交门禁，隔离 pending activation，并以原地刷新保留编辑器交互状态 |
| 2026-06-25 | 已打开 editor tab 增加磁盘签名刷新，修复外部修改后内容不更新 |
| 2026-06-05 | 新增按项目 editor tab session 持久化与 file-editor-state 日志 |
| 2026-05-07 | 全量扫描新增嵌套 repo 与依赖/构建目录懒加载边界，避免 workspace 级目录占用 GB 级内存 |
| 2026-03-16 | 创建文档 |
