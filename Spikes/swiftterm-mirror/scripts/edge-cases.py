#!/usr/bin/env python3
"""One byte file per terminal state a snapshot has to carry across a cut.
Usage: edge-cases.py <outdir> <cols>"""
import os, sys
out, cols = sys.argv[1], int(sys.argv[2])
E = "\x1b"
cases = {
    "pending-wrap": f"{E}[H" + "x" * cols + "AB" + f"{E}[3;1H" + "中" * (cols // 2) + "尾",
    "wide-last-col": f"{E}[H" + "a" * (cols - 1) + "中文" + "\r\n" + "b" * (cols - 1) + "😀z",
    "saved-cursor": f"{E}[5;10H{E}7" + "hello\r\n" * 3 + f"{E}8X 恢复到这里",
    "scroll-region": f"{E}[2J{E}[5;12r{E}[12;1H" + "".join(f"区域内第{i}行\r\n" for i in range(12)) + f"{E}[r{E}[20;1H底部",
    "alt-screen": "主屏内容 1\r\n主屏内容 2\r\n" + f"{E}[?1049h{E}[H{E}[2J备用屏 vim 画面\r\n~\r\n~" + f"{E}[?1049l" + "回到主屏",
    "autowrap-off": f"{E}[?7l" + "不换行" * cols + f"{E}[?7h\r\n" + "z" * (cols + 5),
    "origin-mode": f"{E}[2J{E}[5;10r{E}[?6h{E}[1;1H原点模式{E}[3;3H第三行{E}[?6l{E}[r",
    "insert-mode": f"{E}[Habcdef{E}[1;3H{E}[4h插入{E}[4l后",
    "dec-graphics": f"{E}(0lqqqqk\r\nx    x\r\nmqqqqj{E}(B 普通",
    "g1-shift": f"{E})0" + "\x0e" + "lqk" + "\x0f" + " ascii",
    "tabstops": f"{E}[3g{E}[1;5H{E}H{E}[1;17H{E}H\r" + "a\tb\tc\td",
    "sgr-pen": f"{E}[1;31;44m红字蓝底" + "\r\n" + "延续样式" + f"{E}[0m 复位",
    "bce-erase": f"{E}[44m{E}[2K{E}[0m第一行\r\n{E}[41m{E}[K{E}[0m",
    "osc8-span": f"{E}]8;;https://example.com{E}\\链接开始" + "\r\n" + "链接延续" + f"{E}]8;;{E}\\ 结束",
    "reverse-index": f"{E}[H" + "第一行\r\n第二行" + f"{E}[H{E}M顶部插入",
    "cursor-up-erase": "".join(f"行{i}\r\n" for i in range(6)) + f"{E}[2K{E}[1A{E}[2K{E}[1A{E}[2K{E}[G新帧 A\r\n新帧 B",
    "decawm-pending-cr": "y" * cols + "\r" + "覆盖",
    "scroll-up-su": "".join(f"{i}\r\n" for i in range(5)) + f"{E}[2S" + "after SU",
}
os.makedirs(out, exist_ok=True)
for name, text in cases.items():
    open(os.path.join(out, f"{name}.bin"), "wb").write(text.encode())
print(" ".join(cases))
