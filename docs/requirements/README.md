# 需求文档索引

## 状态说明

| 状态 | 标识 | 说明 |
|------|------|------|
| 待评审 | 🔵 Draft | 初稿，待讨论确认 |
| 已确认 | 🟢 Ready | 已确认，可进入开发 |
| 进行中 | 🟡 In Progress | 正在开发中 |
| 已完成 | ✅ Done | 已上线（需添加完成日期） |
| 已搁置 | ⏸️ On Hold | 暂时搁置 |
| 已删除 | ❌ 已删除 | 需求连同实现一并移除，文档作为设计存档保留（需注明删除日期） |

## 文档列表

| 编号 | 名称 | 状态 | 链接 |
|------|------|------|------|
| 001 | libghostty 终端集成 | ✅ Done | [REQ-001-terminal.md](REQ-001-terminal.md) |
| 002 | Git 变更管理 | ✅ Done | [REQ-002-git-changes.md](REQ-002-git-changes.md) |
| 003 | 文件浏览器 | ✅ Done | [REQ-003-file-explorer.md](REQ-003-file-explorer.md) |
| 004 | 本地部署服务 | ⏸️ On Hold | [归档文档](../archive/REQ-004-local-deployment.md) |
| 005 | 终端 Agent 状态（原 Pane 通知系统） | 🟡 In Progress | [REQ-005-terminal-notifications.md](REQ-005-terminal-notifications.md) |
| 006 | Claude 状态 Sidebar 指示器 | ✅ Done | [REQ-006-claude-status-sidebar.md](REQ-006-claude-status-sidebar.md) |
| 007 | Right Dock + 独立 Terminals | ✅ Done | [REQ-007-right-dock.md](REQ-007-right-dock.md) |
| 008 | 终端 AppleScript 自动化 | ✅ Done | [008-terminal-applescript.md](008-terminal-applescript.md) |
| 009 | 跨 Agent 消息总线 (Message Bus) | ❌ 已删除 | [REQ-009-message-bus.md](REQ-009-message-bus.md)（存档，2026-08-18 删除） |
| 010 | 远程会话接管 | 🟡 In Progress | [REQ-010-remote-session.md](REQ-010-remote-session.md) |
| 011 | Zed 风格界面重构 | 🔵 Draft | [REQ-011-zed-ui-redesign.md](REQ-011-zed-ui-redesign.md) |
| 012 | 原生 iOS 远程 App | 🔵 Draft | [REQ-012-ios-remote-app.md](REQ-012-ios-remote-app.md) |

## 分类

### Terminal

- [REQ-001-terminal.md](REQ-001-terminal.md) — libghostty 渲染、PTY 与基础交互
- [REQ-005-terminal-notifications.md](REQ-005-terminal-notifications.md) — 每个 agent pane 的状态（工作中 / 等你 / 做完），按实测终端信号推导
- [008-terminal-applescript.md](008-terminal-applescript.md) — 外部程序查询和控制原生 Tab / Pane

### Workspace

- [REQ-006-claude-status-sidebar.md](REQ-006-claude-status-sidebar.md) — Claude 状态展示
- [REQ-007-right-dock.md](REQ-007-right-dock.md) — Terminal 主工作区与 Right Dock
- [REQ-010-remote-session.md](REQ-010-remote-session.md) — 远程接管协议与 size ownership；路线 B（SSH + CLI）2026-11-26 判定失败，路线 A 由 REQ-012 承接
- [REQ-012-ios-remote-app.md](REQ-012-ios-remote-app.md) — 原生 iOS App：Tailscale 直连、扫码配对、SwiftTerm 快照种子 + 字节流；首页 agent 收件箱；项目页、手机新开 agent、新分支 + agent；组合键面板（正文为架构文档 + HTML 设计稿两个 Artifact）
- [REQ-011-zed-ui-redesign.md](REQ-011-zed-ui-redesign.md) — 宽侧栏 + 统一 tab 行 + 卡片布局，替代 Rail / Right Dock

### Git 与文件

- [REQ-002-git-changes.md](REQ-002-git-changes.md) — Git 变更管理
- [REQ-003-file-explorer.md](REQ-003-file-explorer.md) — 文件浏览器与编辑器

## 依赖关系

```text
008-terminal-applescript -> REQ-001-terminal
                         -> REQ-007-right-dock
REQ-012-ios-remote-app   -> REQ-010-remote-session
                         -> REQ-005-terminal-notifications
```

## 更新记录

| 日期 | 说明 |
|------|------|
| 2026-11-27 | REQ-012 用户确认全部建议（新分支名自动生成可改、⌃/⌥ 单击一次双击锁定、按键条常驻、数字键固定、组合键面板可自定义），移入已定决策 |
| 2026-11-26 | REQ-012 加项目层（项目页、新开 agent、新分支 + agent，预设 claude / codex / pi，只用 Mac 已有项目）；键盘改为组合键面板，删 F 键面板 |
| 2026-11-26 | REQ-012 按需求文档标准重写：架构实现文档（原链接）+ HTML 设计稿（新链接）；用户确认首页做 agent 收件箱，键盘调研结论写入，细节四点待确认 |
| 2026-11-26 | 新增 REQ-012 原生 iOS 远程 App（正文为 Artifact），承接 REQ-010 路线 A；REQ-010 分类说明同步 |
| 2026-11-13 | REQ-005 Phase 2 实现（§4）：侧栏 Agents 区、⇧⌘J、状态栏计数、tab chip 字形、控制协议 `agentState` / `agentTask`；REQ-011 恢复 Agents 区。仍 🟡，视觉待用户验收 |
| 2026-11-13 | REQ-005 重启为“终端 Agent 状态”（⏸️ → 🟡）：Phase 1 实测 Claude Code / Codex 的终端信号写入 §3，原 bell 方案作废 |
| 2026-11-08 | REQ-011 T7 完成（Markdown Source / Preview 切换），§11 预览引擎定为系统 `AttributedString(markdown:)`；功能文档 FEAT-004 §3.9 |
| 2026-11-08 | REQ-011 T6 完成（`AppCommand` 命令注册表 + ⌘⇧P 命令面板），功能文档 FEAT-013 |
| 2026-11-08 | REQ-011 T5 完成（diff 进主卡片、Changes 检视面板）；REQ-002 同步：分区改名 Staged / Unstaged、diff tab、Open file / Stage file、commit 文件点击打开 diff tab |
| 2026-11-08 | 新增 REQ-011 Zed 风格界面重构（正文为 Artifact）；补登漏掉的 REQ-010 远程会话接管 |
| 2026-08-21 | 状态一致性修正：REQ-001/002/003 补齐 docs-standards 要求的状态行（此前完全缺失）；REQ-006 索引由 ⏸️ On Hold 改为 ✅ Done（`ClaudeStatusStore` 已实现并接入 `ProjectRail`）；REQ-007 文档状态行由 🔵 Draft 改为 ✅ Done（Right Dock 已实现）；REQ-005 统一为 ⏸️ On Hold。状态表补入 ❌ 已删除 |
| 2026-08-21 | REQ-002 修正分支管理虚标：分支切换/创建**未实现**（`GitService` 无 `checkout`/`branches`/`createBranch`），删除分支与 Fetch 虽有 service/store 实现但无可达 UI 路径，三条 `[x]` 均与代码不符 |
| 2026-08-18 | REQ-009 跨 Agent 消息总线连同实现整体删除，文档转为设计存档 |
| 2026-08-11 | 创建 REQ-009 跨 Agent 消息总线 |
| 2026-08-09 | REQ-008 完成：Ghostty 风格终端 AppleScript 控制通过自动化测试与真实 `osascript` smoke 验收 |
| 2026-08-09 | 创建索引，加入 REQ-008 终端 AppleScript 自动化 |
