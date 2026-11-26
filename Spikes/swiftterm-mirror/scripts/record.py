#!/usr/bin/env python3
"""Run a command in a pty of a given size and save every byte it writes.
Usage: record.py <cols> <rows> <out.bin> [--seconds N] [--send DELAY:TEXT]... -- cmd args...
TEXT understands \\r, \\x1b etc. Stops when the command exits or after N seconds."""
import codecs, fcntl, os, pty, select, signal, struct, sys, termios, time

argv = sys.argv[1:]
split = argv.index("--")
opts, cmd = argv[:split], argv[split + 1:]
cols, rows, path = int(opts[0]), int(opts[1]), opts[2]
seconds = float(opts[opts.index("--seconds") + 1]) if "--seconds" in opts else 30.0
sends = []
for i, o in enumerate(opts):
    if o == "--send":
        delay, text = opts[i + 1].split(":", 1)
        sends.append((float(delay), text.encode("latin-1", "backslashreplace").decode("unicode_escape").encode("utf-8")))

pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm-256color"
    os.environ["COLUMNS"], os.environ["LINES"] = str(cols), str(rows)
    os.execvp(cmd[0], cmd)

fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
os.kill(pid, signal.SIGWINCH)
start = time.time()
data = bytearray()
while time.time() - start < seconds:
    now = time.time() - start
    while sends and sends[0][0] <= now:
        os.write(fd, sends.pop(0)[1])
    r, _, _ = select.select([fd], [], [], 0.05)
    if r:
        try:
            chunk = os.read(fd, 65536)
        except OSError:
            break
        if not chunk:
            break
        data += chunk
try:
    os.kill(pid, signal.SIGKILL)
except ProcessLookupError:
    pass
open(path, "wb").write(data)
print(f"{len(data)} bytes -> {path}")
