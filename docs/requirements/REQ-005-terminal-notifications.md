# REQ-005: 终端 Agent 状态（原 Pane 通知系统）

> 状态：🟡 In Progress | 优先级：P1 | 创建日期：2026-03-17 | 重启日期：2026-11-13

---

## 1. 需求概述

在桌面端显示每个跑着 coding agent（Claude Code、Codex）的 pane 当前在干什么：工作中 / 等你操作 / 刚做完 / 空闲，外加一行任务说明和持续时间。用户不用切回那个 tab 就知道哪个 agent 卡在等授权、哪个做完了。

2026-11-13 用户决定在桌面端恢复 agent 状态（REQ-011 重构时去掉过 Agents 区）。原 2026-03-17 版本只靠 bell、在侧栏分支下展开 pane 子行的方案作废：实测 agent 根本不发 bell（见 §3）。状态只按 §3 实测到的信号推导，测不出来的状态不做。

## 2. 用户故事

- 我在三个 worktree 里各开一个 Claude Code，然后去看 diff。某个 Claude 停下来要我批准一条 shell 命令时，我希望在侧栏看到它在等我，按一个键就跳过去。
- 某个 agent 做完了，我希望看到它做完了、做了多久，而不是每个 tab 轮着点。

## 3. 实测信号（2026-11-13，Phase 1）

### 3.1 方法

- `GhosttyAppManager.handleAction` 对 `SET_TITLE`、`PROGRESS_REPORT`（OSC 9;4）、`DESKTOP_NOTIFICATION`（OSC 9 / 777）、`RING_BELL`、`COMMAND_FINISHED`（OSC 133;D）各打一行 `agent-signal` 日志（带 pane id）
- Dev 版 openOwl（干净环境启动，避免继承 `CLAUDECODE` 等变量），通过 dev 控制 socket `openowl new` 开 pane，进 shell 后手动启动 agent，`openowl send` 发提示词和按键
- 版本：Claude Code v2.1.323（`claude --permission-mode default`）；Codex CLI 0.164.0（`codex -a on-request -s read-only`）；终端 `TERM_PROGRAM=ghostty`，zsh + ghostty shell integration

### 3.2 Claude Code

| 场景 | 信号序列（日志原文，时间为相对值） |
|------|------|
| 启动后的信任目录提示 | 只有 shell preexec 设的标题 `"claude"`；提示本身**无任何信号** |
| 就绪（空闲） | `SET_TITLE "✳ Claude Code"` → `PROGRESS_REPORT state=0(REMOVE)` |
| 发出提示词 → 工作中 | `SET_TITLE "◐ Claude Code"` + `PROGRESS_REPORT state=3(INDETERMINATE)`（同一毫秒内，标题在前）；约 0.9s 后标题变成话题 `"◐ Reply with ok"`，之后每 ~1s 在 `◐` / `◑` 间切换 |
| 做完 | `SET_TITLE "✳ Reply with ok"` → 4ms 内 `PROGRESS_REPORT state=0` |
| 等授权（Bash `touch probe.txt`） | `SET_TITLE "✳ Touch probe.txt"`，**progress 不清除**（仍是 INDETERMINATE）；**6.0s 后** `DESKTOP_NOTIFICATION title="Claude Code" body="Claude needs your permission"` |
| 批准后继续 → 做完 | 标题回到 `◐ / ◑ Touch probe.txt`，**不再发** `state=3`（progress 一直没清）；做完同上：`✳ …` + `state=0` |
| 工作中发新提示词（打断上一轮） | `✳ <话题>` → 1ms 内 `state=0` → 同毫秒 `◐ <话题>` + `state=3` |
| `/exit` | `PROGRESS_REPORT state=0` + shell 标题；约 0.5s 后偶有一条迟到的 `◑ <话题>`；随后 shell 标题 + `COMMAND_FINISHED exit=0` |
| 做完后空闲 70s | 无任何信号（没收到 “waiting for your input” 类通知） |

- 话题是会话级的：同一会话里第二个提示词沿用第一个的话题（`200 word poem` 在新提示词 “…about rain” 下没变）
- 只有 `◐` `◑` 两个工作字形和 `✳` 一个空闲字形出现过
- 全程**没有 `RING_BELL`**

### 3.3 Codex CLI

| 场景 | 信号序列 |
|------|------|
| 启动 / 信任目录提示 | shell preexec 标题 `"codex -a on-request -s read-only"`；提示本身无信号 |
| 就绪（空闲） | `SET_TITLE "agent-probe"`（cwd 目录名） |
| 工作中 | 标题前缀盲文旋转字形，约 100ms 一帧：`"⠦ agent-probe"`、有任务名后 `"⠦ Run touch probe2.txt \| agent-probe"` |
| 等批准（`touch probe2.txt`） | `"[ . ] Action Required \| agent-probe"` ↔ `"[ ! ] Action Required \| Run touch probe2.txt \| agent-probe"`，每 1s 闪烁一次 |
| 批准后 → 做完 | 盲文前缀恢复，做完时去掉前缀：`"Run touch probe2.txt \| agent-probe"`（无任务名时就是 `"agent-probe"`） |
| `/quit` | shell 标题 + `COMMAND_FINISHED exit=0` |

- 全程**没有 `PROGRESS_REPORT`、`DESKTOP_NOTIFICATION`、`RING_BELL`**，只有标题
- 空闲标题只是目录名，单看标题分不出 “Codex 空闲” 和 “别的程序把标题设成目录名”，必须结合前台进程（`GhosttyAppManager.foregroundProcessName` 已能把 Codex 认成 `codex`）

### 3.4 结论

| 状态 | Claude Code | Codex |
|------|------|------|
| 工作中 | `PROGRESS_REPORT state=3`，或标题 `◐ / ◑ ` 前缀 | 标题盲文前缀（U+2800–U+28FF） |
| 等你操作 | 标题变 `✳` 而 progress 仍在（立即可见）；6s 后的 `DESKTOP_NOTIFICATION` 再确认一次 | 标题 `[ ! ] / [ . ] Action Required` 前缀 |
| 做完 | `PROGRESS_REPORT state=0`（之前在工作 / 等你） | 前缀消失（之前在工作 / 等你），且前台进程是 codex |
| 空闲 | 启动后的 `✳ Claude Code` + `state=0` | 无前缀标题 + 前台进程是 codex |
| 退出 | 标题变回 shell 标题；`COMMAND_FINISHED` | 同左 |
| 任务说明 | 标题 `✳/◐/◑` 后面的话题（会话级，`Claude Code` 表示还没有话题） | `任务 \| 目录` 里的任务段 |

测不出来的：
- **信任目录 / 登录提示**：两个 agent 都不发信号，这时侧栏不显示它（或显示前一个状态）
- **Claude “做完” 与 “做完后一直空闲”**：之后没有任何信号，只能靠时间显示区分
- **Claude 的 “等授权” 与 “问你问题（AskUserQuestion）”**：没测问题选择框；推测同样是 `✳` + progress 未清，未验证
- **Codex 启动前**：已信任的目录里，Codex 启动后到第一次改标题前没有信号（Phase 2 实测启动 spinner 1.6s 后才出现目录名标题）
- **Esc 打断**：`openowl send` 走粘贴通道，Esc 进不去，没测到；“工作中发新提示词” 的序列见上
- **bell 不可用**：两个 agent 都不响铃，`RING_BELL` 继续吞掉（不发系统提示音）

## 4. 功能描述（Phase 2 实现）

### 4.1 状态与推导

每个 pane 最多一条 `AgentPaneStatus`：agent（Claude Code / Codex）、状态、任务说明、进入当前状态的时间。只用 §3 实测到的信号：

| 信号 | Claude Code | Codex |
|------|------|------|
| 标题 `◐ / ◑ 话题` | → 工作中 | — |
| 标题 `✳ 话题` | 进度未清 → 记下“安静”时刻，**1s 内没等到 REMOVE 才算等你**（正常结束时 REMOVE 只晚 1–4ms，不会闪一下“等你”）；进度已清 → 做完 | — |
| `PROGRESS_REPORT` INDETERMINATE / REMOVE | 工作中 / 结束本轮（工作中、等你 → 做完） | 没有，忽略 |
| `DESKTOP_NOTIFICATION` | 本轮未结束时 → 等你（6s 后的确认）；本轮结束后的通知不算 | 没有 |
| 标题盲文前缀 / `[ ! ] Action Required` | — | 工作中 / 等你（需要前台进程是 codex，或这个 pane 已经是 Codex） |
| 其他标题 | 移除（Claude 不会设无前缀的标题，出现就说明退出了） | 前台进程是 codex → 结束本轮（工作中、等你 → 做完）；否则移除 |
| `COMMAND_FINISHED`、`SHOW_CHILD_EXITED`、pane 关闭 | 移除 | 移除 |

- **移除的入口**（2026-11-24）：条目只在两处被删，别的地方不另加清理
  - **agent 不在了**：shell 里的 agent 退出时 shell integration 发 `COMMAND_FINISHED`（OSC 133;D）并改回 shell 标题；pane 自己的进程退出时（`exit`、`exec claude`、`openowl new --cmd claude`）没有 shell 来发 133;D，改用 libghostty 的 `SHOW_CHILD_EXITED`，同样当作 `.commandFinished`。pane 留着（libghostty 照旧打 “Process exited”），只是不再算 agent
  - **pane 不在了**：所有关 pane 的路径（关 pane、关 tab、⌘W、AppleScript）都走 `TerminalWorkspaceStore.destroyPaneHandler`，在那里 `AgentStatusStore.remove`。Remove Project / Archive Worktree 以前不关 tab，被移除 Space 的终端留在后台继续跑、行永远在；现在 `ProjectStore.onProjectRemoved` → `closeTabs(in:)` 也走 `destroyPaneHandler`
  - 终端 tab 不跨启动恢复，启动时没有旧条目
- **任务说明**：Claude 取 `✳ / ◐ / ◑` 后的话题，`Claude Code` 是占位不显示；Codex 取 `任务 | 目录` 里的任务段，只有目录时保留上一次的任务
- **做完 vs 空闲**：一轮在用户眼前结束（这个 pane 是当前聚焦 pane、终端在卡片前面、app 在前台）直接记为空闲；记为“做完”的 pane，用户聚焦它时变空闲。启动后还没干过活的是空闲
- **Codex 启动**：在已信任的目录里启动时 Codex 先转一会儿盲文 spinner 再显示目录名（Phase 2 实测 1.6s）。以 spinner 开始的条目第一次停下记为空闲而不是做完（代价：`codex "初始提示词"` 那一轮结束也显示空闲）
- **Codex 识别**：npm / bun 装的 Codex 前台进程是 `node`，`GhosttyAppManager.displayName(forForegroundPID:)` 现在对 `node` / `bun` 再看 argv[1]（`KERN_PROCARGS2`），解析软链后用 `agentName(forExecutablePath:)` 判断（`~/.bun/bin/codex` → `…/@openai/codex/bin/codex.js` → codex）；状态栏前台进程、远程列表里的 `foreground` 也因此显示 `codex` 而不是 `node`

### 4.2 界面

- **侧栏 Agents 区**：见 [FEAT-006](../features/006-project-sidebar.md) §2 第 9 条 / §3.7
- **⇧⌘J**：View › Jump to Agent Needing You（命令面板同名），跳到等得最久的 pane；没人等时禁用，按键交给终端（ghostty 自己的 ⇧⌘J 绑定照常可用）。见 [FEAT-013](../features/013-command-palette.md)
- **状态栏**：有 agent 在工作或等你时显示 `N working · N needs you`（等你那段琥珀色，为 0 的一段不显示）
- **Tab chip**：tab 里任一 pane 在等你 → 终端图标旁 9pt 琥珀点；否则有 pane 在工作 → 9pt 旋转弧；做完 / 空闲不显示
- **视觉 token**：`AppPalette.agentTask`、`AppMotion.agentSpinPeriod` / `agentPulsePeriod`（[FEAT-007](../features/007-ui-design-system.md)）；减弱动态效果时字形静止
- **Bell**：`RING_BELL` 仍被吞掉，不发系统提示音

### 4.3 控制协议

`list` 的会话项（`openowl ls --json`）在有状态的 pane 上增加 `agentState`（`working` / `needsYou` / `done` / `idle`）和 `agentTask`。TUI 暂不使用。

### 4.4 代码

| 文件 | 内容 |
|------|------|
| `openOwl/Features/Agents/AgentStatusStore.swift` | `AgentSignal`、`AgentTitle.parse`、纯函数状态机 `AgentStatusMachine`（`apply` / `settle`）、`@Observable` 的 `AgentStatusStore`（1s 后 settle、`viewedPaneID`、`oldestNeedsYouPaneID`） |
| `openOwl/Features/Agents/AgentsSection.swift` | 侧栏 Agents 区、`AgentStatusGlyph` |
| `openOwl/Ghostty/GhosttyApp.swift` | `onPaneAgentSignal`（进度 / 通知 / 命令结束 / 进程退出）；`node` / `bun` 前台进程按 argv[1] 识别 agent；`agent-signal` 日志 |
| `openOwl/App/openOwlApp.swift` | 接线：标题与信号进 store、pane 销毁时移除、项目移除时关掉它的 tab、`viewedPaneID` 跟随焦点 / 前台 / 卡片前面是否终端 |
| `openOwl/App/AppCommand.swift` | `jumpToAgent`、`AppCommandContext.activatePane` |
| `openOwl/Features/StatusBar/StatusBarView.swift`、`openOwl/Features/Terminal/TabStrip.swift` | 计数、chip 字形 |
| `openOwl/Remote/RemoteControlServer.swift` | `agentState` / `agentTask` |
| `openOwlTests/AgentStatusMachineTests.swift` | 用 §3 的日志原文做 fixture 回放 |
| `openOwlTests/TerminalNamespaceTests.swift`、`openOwlTests/OrderedProjectTabsTests.swift` | 移除 Space 时关掉它全部 pane、`onProjectRemoved` 的触发 |

`agent-signal` 日志默认关闭（`defaults write com.openowl.app.dev log.agentSignal -bool YES` 打开），Agent 升级后可用它重新测。

### 4.5 验收

- [x] Claude Code：空闲 → 工作中 → 等你（授权提示）→ 工作中 → 做完，`openowl ls --json` 实测（2026-11-13，dev 版）
- [x] Codex：前台进程识别为 `codex`；工作中 → 做完 `openowl ls --json` 实测
- [x] 状态机单测覆盖 §3 全部录到的序列
- [x] pane 进程退出（`exec` 进去的程序结束、`openowl new --cmd` 的命令结束）后条目消失，`openowl ls --json` 实测（2026-11-24，dev 版；修之前停在 `working` / `idle`）
- [ ] 侧栏 Agents 区、状态栏计数、tab chip 字形、⇧⌘J 的视觉与点击（待用户看）

## 5. 不做的事

- 不弹系统通知、不改 Dock 图标
- 不支持 Claude Code / Codex 以外的 agent（没有测过它们的信号）
- 不重做 `openowl` TUI（只在协议里多给字段）

## 6. 相关文档

- [REQ-011](REQ-011-zed-ui-redesign.md) Zed 风格界面重构（原先排除了 Agents 区）
- [FEAT-006](../features/006-project-sidebar.md) Space Sidebar
- [REQ-010](REQ-010-remote-session.md) 远程会话（控制协议 `list`）
- [FEAT-013](../features/013-command-palette.md) 命令注册表（⇧⌘J）

## 7. 更新记录

| 日期 | 变更 |
|------|------|
| 2026-03-17 | 初稿（bell 信号 + 侧栏分支下 pane 子行） |
| 2026-11-13 | 用户决定在桌面端恢复 agent 状态，需求重启并改名。Phase 1 实测 Claude Code / Codex 发出的终端信号（§3）：两者都不响铃；Claude 用 OSC 9;4 进度 + 标题字形 + 授权通知，Codex 只有标题。原 bell 方案与 pane 子行设计作废。加 `agent-signal` 日志 |
| 2026-11-13 | Phase 2 实现（§4）：`AgentStatusStore` 状态机、侧栏 Agents 区、⇧⌘J、状态栏计数、tab chip 字形、控制协议 `agentState` / `agentTask`；npm 装的 Codex 按 node argv[1] 识别；Codex 启动 spinner 记为空闲；`agent-signal` 日志改为默认关闭。视觉待用户验收 |
| 2026-11-24 | 修已关闭会话残留在 Agents 区（用户反馈）：pane 进程退出（无 shell 发 133;D）改由 `SHOW_CHILD_EXITED` 移除；Remove Project / Archive Worktree 关闭该 Space 的终端 tab，pane 走 `destroyPaneHandler` 移除。§4.1 写明移除入口。侧栏 Agents 区改为区内滚动（见 FEAT-006） |
