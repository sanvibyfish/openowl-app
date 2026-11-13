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
- **Esc 打断**：`openowl send` 走粘贴通道，Esc 进不去，没测到；“工作中发新提示词” 的序列见上
- **bell 不可用**：两个 agent 都不响铃，`RING_BELL` 继续吞掉（不发系统提示音）

## 4. 功能描述

见 Phase 2（实现后补充：状态机、侧栏 Agents 区、⌘⇧J、状态栏计数、tab 指示、控制协议字段）。

## 5. 相关文档

- [REQ-011](REQ-011-zed-ui-redesign.md) Zed 风格界面重构（原先排除了 Agents 区）
- [FEAT-006](../features/006-project-sidebar.md) Space Sidebar
- [REQ-010](REQ-010-remote-session.md) 远程会话（控制协议 `list`）

## 6. 更新记录

| 日期 | 变更 |
|------|------|
| 2026-03-17 | 初稿（bell 信号 + 侧栏分支下 pane 子行） |
| 2026-11-13 | 用户决定在桌面端恢复 agent 状态，需求重启并改名。Phase 1 实测 Claude Code / Codex 发出的终端信号（§3）：两者都不响铃；Claude 用 OSC 9;4 进度 + 标题字形 + 授权通知，Codex 只有标题。原 bell 方案与 pane 子行设计作废。加 `agent-signal` 日志 |
