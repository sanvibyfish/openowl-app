#!/usr/bin/env python3
"""Run inside a terminal pane: print every sample at column 1 and ask the
terminal where the cursor ended up (DSR 6). The answer is that terminal's own
column width for the sample. Usage: measure-widths.py samples.json out.json"""
import json, os, sys, termios, tty

samples = json.load(open(sys.argv[1]))
fd = sys.stdin.fileno()
saved = termios.tcgetattr(fd)
tty.setraw(fd)
results = []
try:
    for s in samples:
        os.write(1, ("\x1b[H\x1b[2K" + s["text"] + "\x1b[6n").encode())
        reply = b""
        while not reply.endswith(b"R"):
            reply += os.read(fd, 1)
        row, col = reply[reply.rindex(b"[") + 1:-1].split(b";")
        results.append({"label": s["label"], "text": s["text"], "width": int(col) - 1})
finally:
    termios.tcsetattr(fd, termios.TCSADRAIN, saved)
json.dump(results, open(sys.argv[2], "w"), ensure_ascii=False, indent=0)
os.write(1, b"\r\nmeasured %d samples\r\n" % len(results))
