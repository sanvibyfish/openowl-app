#!/usr/bin/env python3
"""Claude-Code-like output for the mirror spike: SGR zoo, a long Chinese
paragraph that soft-wraps, a box-drawn Chinese table, then Ink-style frames
(log-update: erase the previous frame line by line with CSI 2K / CSI 1A, write
the next one, inside synchronized output) with <Static> lines growing above.
--hold keeps the last frame up and redraws it on SIGWINCH, as Ink does."""
import os, signal, sys, time, unicodedata

args = sys.argv[1:]
delay = float(args[args.index("--delay") + 1]) if "--delay" in args else 0.0
frames = int(args[args.index("--frames") + 1]) if "--frames" in args else 24
hold = "--hold" in args
ESC = "\x1b"
out = sys.stdout


def cols():
    try:
        return os.get_terminal_size().columns
    except OSError:
        return int(os.environ.get("COLUMNS", "80"))


def width(text):
    """string-width's rule: East Asian W/F = 2, combining = 0, else 1."""
    w = 0
    for ch in text:
        if unicodedata.combining(ch) or ch in "​‍️︎":
            continue
        w += 2 if unicodedata.east_asian_width(ch) in "WF" else 1
    return w


def pad(text, n):
    return text + " " * max(0, n - width(text))


def write(s):
    out.write(s)
    out.flush()


def table(rows):
    widths = [max(width(r[i]) for r in rows) for i in range(len(rows[0]))]
    line = lambda l, m, r: l + m.join("─" * (w + 2) for w in widths) + r
    lines = [line("┌", "┬", "┐")]
    for index, row in enumerate(rows):
        cells = []
        for i, cell in enumerate(row):
            text = pad(cell, widths[i])
            cells.append(f" {ESC}[1m{text}{ESC}[22m " if index == 0 else f" {text} ")
        lines.append("│" + "│".join(cells) + "│")
        if index == 0:
            lines.append(line("├", "┼", "┤"))
    lines.append(line("└", "┴", "┘"))
    return lines


def static_header():
    write(f"{ESC}[1;38;5;208m✻ openOwl mirror spike{ESC}[0m  {ESC}[2m· SwiftTerm vs Ghostty{ESC}[0m\r\n")
    write(f"{ESC}[1m粗体{ESC}[0m {ESC}[3m斜体{ESC}[0m {ESC}[4m下划线{ESC}[0m {ESC}[4:3m波浪线{ESC}[0m "
          f"{ESC}[58:2::255:0:0;4m红色下划线{ESC}[0m {ESC}[7m反色{ESC}[0m {ESC}[9m删除{ESC}[0m\r\n")
    write("".join(f"{ESC}[38;5;{c}m█" for c in range(16, 52)) + f"{ESC}[0m "
          f"{ESC}[38;2;120;200;255;48;2;40;40;60m 真彩色 truecolor {ESC}[0m\r\n")
    write(f"{ESC}]8;;https://github.com/migueldeicaza/SwiftTerm{ESC}\\SwiftTerm 链接{ESC}]8;;{ESC}\\ "
          f"{ESC}[48;5;236m 背景块 {ESC}[0m ✅ ❤️ 👍🏽 🇨🇳 · ※ ○ ─ │\r\n")
    para = ("⏺ 我来分析一下这个终端镜像方案：手机端先拿到一份当前屏快照作为种子，然后持续接收 pty 的原始输出字节流，"
            "这样 Ink 式的上移擦除重绘就由手机上的终端模拟器自己执行，而不是在手机上重新拼画面。"
            "关键在于双方的字宽规则必须完全一致，否则 CSI 1A 上移的行数会和实际折行对不上。")
    write(para + "\r\n")
    write(f"  {ESC}[2m⎿{ESC}[0m  读取 openOwl/Remote/RemoteControlServer.swift (689 行)\r\n")
    for line in table([["方案", "渲染", "状态", "备注"],
                       ["SSH + CLI", "手机重建", "放弃", "错位花屏"],
                       ["快照 + 字节流", "SwiftTerm", "验证中 ✅", "字宽一致"],
                       ["纯快照 8fps", "MirrorScreen", "现状", "延迟 125ms·带宽大"]]):
        write(line + "\r\n")


def frame(n):
    c = max(20, cols())
    spinner = "✻✽✶✳✢·"[n % 6]
    lines = [f"{ESC}[38;5;174m{spinner} 思考中… ({n}s · esc 取消){ESC}[0m"]
    rows = [["步骤", "进度"]] + [[f"第 {i + 1} 步：处理中文字符宽度", "█" * (i % 8) + "░" * (8 - i % 8)] for i in range(1 + n % 4)]
    lines += table(rows)
    inner = c - 4
    lines.append(f"{ESC}[2m╭" + "─" * (c - 2) + f"╮{ESC}[0m")
    prompt = "> 帮我把这个表格改成 Markdown 格式"[: inner]
    lines.append(f"{ESC}[2m│{ESC}[0m " + pad(prompt, inner) + f" {ESC}[2m│{ESC}[0m")
    lines.append(f"{ESC}[2m╰" + "─" * (c - 2) + f"╯{ESC}[0m")
    lines.append(f"  {ESC}[2m⏵⏵ auto-accept edits on (shift+tab 切换){ESC}[0m")
    return lines


previous = 0


def erase(count):
    # ansi-escapes eraseLines, as used by Ink's log-update.
    s = ""
    for i in range(count):
        s += f"{ESC}[2K" + (f"{ESC}[1A" if i < count - 1 else "")
    return s + (f"{ESC}[G" if count else "")


def render(n, static=None):
    global previous
    lines = frame(n)
    s = f"{ESC}[?2026h" + erase(previous)
    if static:
        s += static + "\r\n"
    s += "\r\n".join(lines)
    s += f"{ESC}[?2026l"
    write(s)
    previous = len(lines)


static_header()
write(f"{ESC}[?25l")
for n in range(frames):
    static = None
    if n % 5 == 4:
        static = f"  {ESC}[32m✓{ESC}[0m 已完成第 {n // 5 + 1} 批：更新 {n * 3} 个文件（中文路径/测试/文档.md）"
    render(n, static)
    if delay:
        time.sleep(delay)

if hold:
    signal.signal(signal.SIGWINCH, lambda *_: render(frames))
    while True:
        signal.pause()
write(f"{ESC}[?25h\r\n")
