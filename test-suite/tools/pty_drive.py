#!/usr/bin/env python3
"""Run the cleanser in interactive mode inside a pty and answer its prompts by pattern.
Works whatever warnings the host triggers (RAM, disk, CPU prompts are all answered 'y').

usage: pty_drive.py --script S --dir D [--answer 'REGEX=TEXT' ...] [--env K=V ...] [--out FILE] [--timeout SEC] [-- extra script args]
  --answer overrides the defaults; TEXT may be empty (= just press Enter). 'REGEX#2=TEXT' applies to the 2nd matching prompt only.
Prints one line per prompt:  <prompt text> <TAB> <answer>      Exit status = the script's exit status.
"""
import argparse, os, pty, re, select, sys, time

ap = argparse.ArgumentParser()
ap.add_argument("--script", required=True)
ap.add_argument("--dir", required=True)
ap.add_argument("--answer", action="append", default=[])
ap.add_argument("--env", action="append", default=[])
ap.add_argument("--out")
ap.add_argument("--timeout", type=float, default=200)
ap.add_argument("rest", nargs="*")
a = ap.parse_args()

defaults = [(r"ISO 8601", "2020-05-17T12:00:00+09:00"), (r"proceed anyway", "y"), (r"scan for game archives", "y"), (r"[Rr]edump", "y"), (r"[Vv]alidat", ""),
            (r"keep working|working with", "y"), (r"PS2-Games", "y"), (r"timestamp", "n"), (r"new \(output\) archives", "y"), (r"input archive", ""),
            (r"hash", "1"), (r"Creator's Note to", ""), (r"Line [0-9]+/15", "DONE"), (r"launch", "")]
def _rule(x):
    rx, t = x.split("=", 1)
    m = re.match(r"^(.*)#(\d+)$", rx)
    return (m.group(1), t, int(m.group(2))) if m else (rx, t, None)
rules = [_rule(x) for x in a.answer] + [(r, t, None) for r, t in defaults]
seen = {}
env = dict(os.environ)
env["TERM"] = "xterm"
for kv in a.env:
    k, v = kv.split("=", 1)
    env[k] = v

pid, fd = pty.fork()
if pid == 0:
    os.execvpe("bash", ["bash", a.script, "-d", a.dir] + a.rest, env)

buf = b""
consumed = 0
prompts = []
t0 = time.time()
status = None
prompt_re = re.compile(r"([^\n]*(?:\[default: [^\]]*\]|\(y/N\)|\(Y/n\))[^\n]*:\s*|[^\n]*Press (?:Enter|ENTER)[^\n]*|[^\n]*Select[^\n]*:\s*|[^\n]*ISO 8601[^\n]*:\s*|[^\n]*Line [0-9]+/15 \(or DONE\):\s*)$")
while time.time() - t0 < a.timeout:
    r, _, _ = select.select([fd], [], [], 0.3)
    if r:
        try:
            d = os.read(fd, 65536)
        except OSError:
            break
        if not d:
            break
        buf += d
    txt = re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", buf[consumed:].decode(errors="replace"))
    m = prompt_re.search(txt)
    if m and not txt.endswith("\n"):
        p = m.group(1).strip()
        ans = ""
        for rx in {r for r, _t, _n in rules if re.search(r, p)}:
            seen[rx] = seen.get(rx, 0) + 1          # count each prompt occurrence once per pattern
        for rx, t, nth in rules:
            if re.search(rx, p) and (nth is None or seen[rx] == nth):
                ans = t
                break
        prompts.append((p[:140], ans))
        os.write(fd, (ans + "\n").encode())
        consumed = len(buf)
        time.sleep(0.15)
    done, st = os.waitpid(pid, os.WNOHANG)
    if done:
        status = st
        break
# drain whatever the child printed just before it exited
while True:
    try:
        r, _, _ = select.select([fd], [], [], 0.3)
        if not r:
            break
        d = os.read(fd, 65536)
        if not d:
            break
        buf += d
    except OSError:
        break
if status is None:
    try:
        os.kill(pid, 9)
        _, status = os.waitpid(pid, 0)
    except Exception:
        status = 1 << 8
if a.out:
    open(a.out, "wb").write(buf)
for p, ans in prompts:
    print("%s\t%s" % (p, ans))
sys.exit(os.waitstatus_to_exitcode(status) if status is not None else 1)
