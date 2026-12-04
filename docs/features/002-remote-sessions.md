# 远程会话：出门在外用手机接着干

> 状态：✅ 已实现（2026-10-28）| 需求与设计：`docs/requirements/REQ-010-remote-session.md`
>
> **2026-11-26 用户决定：`openowl` CLI 停止投入，不再加功能，原生 iOS App 能接替后下线**（见 REQ-010 更新记录）。
>
> **2026-12-04 用户决定：1.2.0 隐藏远程会话。** 开关 `RemoteAccess.isEnabled = false`（`openOwl/Remote/RemoteControlServer.swift`）：控制 socket 不启动，pane 不导出 `OPENOWL_CONTROL_SOCKET` / `OPENOWL_PANE_ID`，Settings › Remote access 页、侧栏 Remote access 行、命令面板 Remote Access Settings 都不出现。代码和测试保留，给原生 iOS App（`docs/requirements/REQ-012-ios-remote-app.md`）复用。下面的用法在开关打开前都不可用。
>
> openOwl 的每个 pane 都可以从任意一个 shell 里接管：看画面、接着敲、断开会话继续跑。
> 手机端不需要装我们的 App —— 用你已有的远程通道（UU 远程的「远程终端」、或 SSH）就够。

## 1. 打开就接着用

拿到一个 shell 后只敲一个词：

```
$ openowl
```

它会**直接接管桌面上当前聚焦的 pane**——跟坐在电脑前一样接着用。桌面上没有聚焦的 pane 时才打开会话面板。

在 openOwl 自己的 pane 里敲 `openowl` 时，那个聚焦的 pane 就是你正在敲字的这个，不能接管自己（画面会无限套娃），所以改为打开会话面板；面板里这一行不能接管、也不显示预览，`openowl attach` 指向它会直接报错。识别靠 openOwl 给每个 pane 导出的 `OPENOWL_PANE_ID`。

想换一个 pane：接管中按 `Ctrl-A s`（切换会话）打开面板，选中后 `⏎`。也可以 `openowl panel` 直接开面板：

```
  openOwl · 3 sessions · 1 running                                  23:41
──────────────────────────────────────────────────────────────────────────

  …/workspace/web3/thai-learn-web
    ● claude      running   ~/Documents/workspace/web3/thai-learn-web
    ○ shell       idle      ~/Documents/workspace/web3/thai-learn-web

  …/workspace/api
    ○ shell       idle      ~/Users/sanvi/workspace/api
──────────────────────────────────────────────────────────────────────────
  Last login: Thu Oct 29 10:35:37 on ttys003
  $ echo TUI-PREVIEW-CHECK
  TUI-PREVIEW-CHECK
  $
──────────────────────────────────────────────────────────────────────────
  j/k move   ⏎ attach   n new   r refresh   q quit
```

上半屏按**项目 / tab 分组**列出所有 pane（前台进程、运行状态、cwd），下半屏是选中 pane 的**实时预览**（每 0.8 秒刷新）。

| 键 | 作用 |
|---|---|
| `j` / `k`、`↑` / `↓` | 移动选择（预览跟着变） |
| `⏎` | 接管这个 pane，进入全屏；`Ctrl-A d` / `Ctrl-A s` 回到面板 |
| `n` | 新建一个 pane（同一项目下） |
| `r` | 立即刷新 |
| `q` / `Ctrl-C` | 退出 `openowl`（**不会**关掉任何会话） |

接管后就是真正的终端：`vim`/`claude`/构建都按你当前终端的大小重排，键位直接送进 pty。

**接管中的按键**（面板本身按 `q` 退出）：

| 按键 | 作用 |
|---|---|
| `Ctrl-A` 然后 `s` | 切换会话：离开这个 pane，打开面板选别的 |
| `Ctrl-A` 然后 `d` | 离开接管，**会话继续在后台跑**；从面板接管的回到面板，否则退出 `openowl` |
| `Ctrl-A` 然后 `q` | 同上，别名 |
| `Ctrl-A` 然后 `Ctrl-A` | 发送一个字面 `Ctrl-A` 给会话 |
| `Ctrl-A` 然后 `?` | 在屏幕上闪一下这份提示 |

进入时终端标题会变成 `openOwl 接管中 · Ctrl-A s 切换会话 · Ctrl-A d 离开`，屏幕上也会闪一行提示；离开时会打印"已离开会话（它还在后台运行）"。所以**不要**用 `exit` 或 `Ctrl-C` 想退出——那些是发给会话本身的。

### 脚本接口（面板里都能做，命令只是给自动化用）

```bash
openowl attach <id>              # 直接接管，跳过面板
openowl panel                    # 直接开面板
openowl send <id> --enter "pnpm test"
openowl ls --json
openowl new --cwd ~/ws/api --cmd claude
openowl status
```

## 2. 三条接入路径

| 路径 | 适用 | 前置 |
|---|---|---|
| **UU 远程 → 远程终端** | 手机/iPad 出门必用 | 已装 UU 远程；被控 Mac 上 openOwl 在运行 |
| **SSH（mosh 更佳）** | 不想依赖 UU、或从别的电脑接 | Mac 开「远程登录」，手机装 Termius/Blink 等 |
| **本机 Terminal** | 桌面自用，比鼠标切窗口快 | 无 |

三者的**流程完全一样**：先拿到一个 Mac 上的 shell，然后 `openowl`。

### 2.1 UU 远程（推荐给手机）

1. 手机 UU 远程连上 Mac，打开「远程终端」
2. 敲 `openowl`，直接回到桌面上正在用的 pane（换一个用 `Ctrl-A s`）
3. 结束用 `Ctrl-A d` 离开；再进去还是同一个画面

### 2.2 SSH / mosh

```bash
# Mac 侧一次性：系统设置 → 通用 → 共享 → 远程登录（只留公钥登录）
brew install mosh                      # 想要弱网/切网体验再加

# 手机/别的电脑上
ssh -t you@your-mac openowl            # -t 必须：不分配 tty 就进不了全屏/接管
mosh you@your-mac -- openowl           # 地铁、4G 抖动时明显更稳（mosh 总会分配 pty）
```

远程可达性交给 Tailscale（推荐）或局域网；openOwl 不自己开端口。

### 2.3 本机

```bash
openowl                     # 接管桌面当前聚焦的 pane
openowl panel               # 管理页
openowl attach 5F2236AE     # id 前缀够区分就行
```

## 3. 尺寸：手机接管期间由手机决定

这是刻意的设计：手机就是手机的尺寸。

- `openowl attach` 会把 pane 的 pty 改成**你当前终端的大小**（`stty size` 能看到变化），所以 `vim`/`claude` 会按窄屏重排
- `Ctrl-A d` 离开后，pty 立刻恢复成桌面窗口的尺寸
- 接管期间桌面那块 pane 会把远程尺寸的画面**等比放大铺满**（不拉伸、保留宽高比、留白在底部），顶部有青色横幅（见 §3.1）；在桌面点一下那个 pane（哪怕它本来就是焦点）、在里面敲一个键、或点横幅上的 **Take back**，本地立即收回尺寸
- 收回后手机仍然连着；手机下一次 resize（横竖屏切换）会重新拿回尺寸——"手机在用就以手机为准"
- 换句话说：桌面看到"字变大了、宽度变窄了"是设计行为，不是在渲染别的 pane
- 手机建议横屏：iPhone 横屏约 80 列，TUI 才舒展
- 不想让桌面跟着变：打开 **Settings › Remote access › Pin desktop size**。之后的接管不再改 pty 尺寸，手机只看桌面布局（大于手机屏幕时只显示底部几行），桌面横幅写「Viewed remotely」。`openowl attach` 带 `resize: false` 时同样按"只看"处理

### 3.1 桌面上能看到什么

| 位置 | 显示 |
|---|---|
| 被接管的 pane | 1pt 青色边框；顶部横幅：脉动的青点（「减弱动态效果」下不动）、**Controlled remotely**、`openowl attach · 47×22 · 18 min`、"Click the pane or type to take back"、**Take back** 按钮。Pin desktop size 下为 **Viewed remotely** + `openowl attach · 18 min`，没有尺寸、提示和按钮 |
| 状态栏左侧 | 有 pane 被接管时出现青点 + `Remote · N attached` |

横幅盖在终端上方而不是挤占高度，所以出现/消失都不会让 pane 改尺寸。

### 3.2 设置 › Remote access

Settings 窗口改为左侧分区（Appearance / Terminal / Remote access）。Remote access 页：

- **就绪检查**（每次打开该页、以及从别的 App 切回 openOwl 时重新检测）
  - `openowl command installed`：`~/.local/bin/openowl` 是否存在、链接目标是否还在；缺失或断链时提示运行 `./scripts/install-cli.sh`
  - `Remote Login (SSH)`：探测本机 `127.0.0.1:22` 能否连上。远程登录由 launchd 托管 sshd 的 22 端口，只有开着时才监听；`systemsetup -getremotelogin` 需要管理员、`launchctl print system/com.openssh.sshd` 普通用户被拒，所以不用它们。关着时给 **Open System Settings**（直达 通用 › 共享）
  - `Reachable away from home`：装了 Tailscale（`/usr/local/bin`、`/opt/homebrew/bin` 或 App 内的 CLI）就跑 `tailscale ip -4` 取地址，另列 `en*` 网卡的局域网 IPv4
- **Connect from your phone**：可复制的 `ssh -t <用户>@<主机> openowl` 与 `mosh <用户>@<主机> -- openowl`。主机优先用 Tailscale 地址，没有时用 Bonjour 名（`<LocalHostName>.local`，仅同一局域网可用）
- **While a pane is attached**：Pin desktop size 开关（UserDefaults `openowl.remote.pinDesktopSize`，默认关，下一次接管生效）
- **Recent takeovers**：本次启动以来最近 20 条接管/离开记录（pane · Space、Attached / Left、尺寸、时间），只存内存

## 4. 限制（有意为之）

- **不是视频流**：每帧是一份 VT 快照（约 8fps，画面没变就不发），所以狂刷输出时会掉帧、按需降级
- **没有图片**（Kitty graphics 不在镜像里），手机终端一般也不支持
- **没有推送通知**：要"跑完了提醒我"得靠桌面自己的通知，或把 `openowl status` 塞进 tmux 状态栏
- **剪贴板**：粘贴进 pane 走 libghostty 的 paste 保护（危险内容会在**桌面**弹确认）；在手机上想稳定用剪贴板，建议 `openowl send <id> "文本"`，它不经过剪贴板
- **桌面 app 关掉就没有了**（v1 没有常驻 daemon）

## 5. 布局与健壮性（这些坑都踩过）

面板会按**当前终端的真实大小**绘图，几条硬性保证：

- 尺寸取 `TIOCGWINSZ`，stdout / stdin / stderr 依次尝试，再退到 `$COLUMNS`/`$LINES`；**不再假设 80×24**。手机/远端终端的 stdout 常常不是 tty，早期版本因此按 80 列画进 47 列的窗口
- 每帧行数严格 ≤ 终端行数、每行显示宽度严格 = 终端列数（CJK/emoji 按 2 格算），所以**不会折行、不会滚屏**
- 绘制期间关闭自动换行（`ESC[?7l`），退出时恢复
- 监听 `SIGWINCH`：横竖屏切换/窗口缩放后立刻重画
- 窄屏（< 76 列）自动去掉左侧项目栏，改为顶部项目 chips（带 pane 数量，`h/l` 切换）+ **所有项目平铺的会话列表**，避免"只看到当前项目"；< 24×8 时只提示"终端太小"
- 会话行显示的是**在跑的 agent**（`pi` / `claude` / `codex` …，从 pane 标题推断），识别不出才回落到 `node`/`zsh` 这类进程名
- `list`（`openowl ls --json`）的会话项在 agent pane 上另有 `agentState`（`working` / `needsYou` / `done` / `idle`）和 `agentTask`（标题里的话题 / 任务），与桌面侧栏 Agents 区同源（REQ-005）；面板暂未使用
- 画面无变化时不重绘（避免闪烁）；退出时 `tcflush` 丢弃排队的输入，不会把按键漏进 shell
- **接管画面按行重画**：`ghostty_surface_format_vt` 的快照是给"空白屏幕回放"用的——软换行的行被拼成一整条长行、行内空白用 CUF 跳过、行尾空白干脆不写。`openowl attach` 因此不把快照原样写到上一帧上面，而是先在本地按快照的列×行回放成网格（`MirrorScreen`，宽字符按 2 格、放不下的宽字符折到下一行，规则同 Ghostty），再逐行输出：`CUP` 定位 → `ESC[0m` → `ESC[2K` 整行擦除 → 本行内容（按终端列数截断，CJK 算 2 格）。只重发有变化的行，最后把光标放回程序的光标位置；颜色（OSC 10/11）与 kitty 键盘状态只在变化时转发一次
- **不支持鼠标**：SGR 鼠标上报在手机/远端终端里会疯狂产生事件，退出时残留字节还会被 shell 当成输入（表现为屏幕上出现 `67;85;37M` 之类）。面板只用键盘，方向键和 `j/k` 都行

## 6. 排障

| 现象 | 处理 |
|---|---|
| `cannot reach openOwl at …` | openOwl 没在跑，或看日志 `~/Library/Logs/openOwl/openowl.log` 里的 `remote` 行 |
| 画面不刷新 | 检查 pane 是否还存在（`openowl ls`）；host 端日志有 `client connected`/断开记录 |
| 进去是空白/卡在顶部 / 只看到很久以前的输出 | 已修：快照和预览都取终端的**当前屏**（ghostty `ACTIVE` 坐标）。早先用的 `SCREEN` 坐标从回滚历史的第一行算起，历史长的 pane（如长时间运行的 claude）会一直显示最早那几十行。接管时还会连续请求几帧并重设一次 pty 尺寸；若仍空白，按 `Ctrl-A ?` 看一眼提示，再 `Ctrl-A d` 退出重进 |
| 手机上中文/长行互相叠字、横线穿过文字、同一状态行出现两次、下半屏空白 | 已修（只需更新 CLI：`./scripts/install-cli.sh`，不需要新 App）：旧版 attach 把快照原样从左上角覆盖上一帧。快照把软换行的行拼成一条长行，关掉自动换行后长行尾部全堆在最后一列，后面的行整体上移（下半屏空）；行内/行尾空白不写，上一帧的字就留在缝里。现在先在本地回放成网格，再逐行擦除重画（见 §5） |
| 尺寸不跟手 | 手机终端要在横竖屏切换后发 `SIGWINCH`（UU 远程的终端若固定 80×24 就不会变） |
| 面板显示错位/滚屏 | 升级 `openowl`（`./scripts/install-cli.sh`）；老版本按 80×24 假设布局 |
| 想同时开两个实例调试 | Debug 构建默认用 `control-dev.sock`，与安装版的 `control.sock` 互不抢占；每个 pane 的环境里都有 `OPENOWL_CONTROL_SOCKET` 指向所属 app，所以在哪个 app 的 pane 里敲 `openowl` 就连哪个 app。SSH 进来要连 dev 版：`OPENOWL_CONTROL_SOCKET=~/Library/Application\ Support/com.openowl.app/control-dev.sock openowl`。其他组合仍可用 `OPENOWL_CONTROL_SOCKET=/tmp/x.sock` 同时给 app 和 CLI |
| 跑完测试后 dev 版报 `cannot reach openOwl` | 已修：XCTest 宿主（环境里有 `XCTestConfigurationFilePath`）不启动 `RemoteControlServer`。之前测试宿主会 unlink 并重绑 `control-dev.sock`，退出时再删掉，正在跑的 dev app 就没了 socket。老构建跑过测试后重启一次 dev app 即可 |
| 键盘某个键不灵 | 键位由手机终端 App 决定；`Ctrl` 类组合建议用 App 的按键条发（`openowl` 只看字节，不做键位映射） |

## 7. 安装 CLI

```bash
./scripts/install-cli.sh        # 构建 Tools/openowl 并链到 ~/.local/bin/openowl
```

## 8. 实现位置

| 文件 | 作用 |
|---|---|
| `openOwl/Remote/RemoteControlServer.swift` | unix socket（0600）、JSON 行协议、会话列表、快照泵、输入路由；Pin desktop size；`RemoteTakeoverLog`（最近 20 条接管记录） |
| `openOwl/Remote/RemoteAccessReadiness.swift` | 设置页的就绪检测（CLI 链接、22 端口、Tailscale / 局域网地址）与连接命令 |
| `openOwl/Ghostty/GhosttyApp.swift` | `remoteSnapshot` / `beginRemoteSize` / `pasteText` 等桥接；发布 `remoteOwners`（被接管的 pane）与 `takeBackRemoteSize` |
| `openOwl/Ghostty/GhosttyTerminal.swift` | size ownership（远程接管期间不让窗口布局抢回尺寸）；获得焦点、点击、本地按键时收回尺寸 |
| `openOwl/Features/Terminal/RemoteTakeoverBanner.swift` | 被接管 pane 的青色边框与横幅 |
| `openOwl/App/SettingsView.swift` | Settings 左侧分区与 Remote access 页 |
| `Tools/openowl/` | CLI：管理页、attach 中继、send/new/ls/status；`MirrorScreen.swift` 把 VT 快照回放成网格并逐行重画（`MirrorPainter`） |
| `ghostty`（fork） | `ghostty_surface_format_vt`（VT 快照）、`ghostty_surface_input_raw`（原样按键） |
