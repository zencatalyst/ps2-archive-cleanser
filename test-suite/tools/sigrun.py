#!/usr/bin/env python3
"""Start the cleanser, wait for a condition, send SIGINT/SIGTERM to its whole process group, then check the cleanup.

usage: sigrun.py --script S --dir D --wait (cnt:N|marker:TEXT|log:TEXT) --signal (INT|TERM)
                 [--shim DIR] [--delay SEC] [--env K=V ...] [--flags ...]
Exit status 0 = clean (rc 130, nothing left behind, original archives untouched, no live 7z/rhash).
"""
import argparse, os, signal, subprocess, sys, time

p = argparse.ArgumentParser()
p.add_argument("--script", required=True)
p.add_argument("--dir", required=True)            # directory holding the .7z files (the -d target)
p.add_argument("--wait", required=True)
p.add_argument("--signal", choices=["INT", "TERM"], required=True)
p.add_argument("--shim")
p.add_argument("--delay", type=float, default=1.0)
p.add_argument("--env", action="append", default=[])
p.add_argument("--timeout", type=float, default=150)
p.add_argument("--arg", action="append", default=[])   # extra script argument, e.g. --arg=--validate-only
a = p.parse_args()


def snap(d):
    out = []
    for root, _dirs, files in os.walk(d):
        for n in files:
            q = os.path.join(root, n)
            st = os.lstat(q)
            out.append((os.path.relpath(q, d), st.st_size, int(st.st_mtime)))
    return sorted(out)


def live():
    r = subprocess.run("ps -eo stat,comm | grep -E ' (7z|7zz|rhash|bchunk)$' | grep -v '^Z'", shell=True, capture_output=True, text=True)
    return r.stdout.strip()


before = snap(a.dir)
env = dict(os.environ)
if a.shim:
    env["PATH"] = a.shim + ":" + env["PATH"]
for kv in a.env:
    k, v = kv.split("=", 1)
    env[k] = v
cnt = env.get("SHIM_CNT")
log = env.get("SHIM_LOG")
if cnt:
    open(cnt, "w").write("0")
if log:
    open(log, "w").close()
outf = os.path.join(a.dir, "..", "sigrun.out")
cmd = ["bash", a.script, "-y", "-t", "first", "--force-with-risks", "--no-redump-verification", "--no-output-archives-test", "-d", a.dir] + a.arg
with open(outf, "wb") as f:
    # A runner started in the background has SIGINT ignored, and a script cannot trap a signal that was ignored on entry:
    # restore the default dispositions in the child so the test behaves like a terminal Ctrl-C.
    def _reset():
        signal.signal(signal.SIGINT, signal.SIG_DFL)
        signal.signal(signal.SIGTERM, signal.SIG_DFL)
    proc = subprocess.Popen(cmd, stdout=f, stderr=subprocess.STDOUT, env=env, start_new_session=True, stdin=subprocess.DEVNULL, preexec_fn=_reset)
kind, _, arg = a.wait.partition(":")
t0 = time.time()
seen = False
while time.time() - t0 < a.timeout and proc.poll() is None:
    if kind == "cnt":
        try:
            seen = int(open(cnt).read().strip() or 0) >= int(arg)
        except Exception:
            seen = False
    elif kind == "marker":
        seen = arg.encode() in open(outf, "rb").read()
    elif kind == "log":
        seen = arg.encode() in open(log, "rb").read()
    if seen:
        break
    time.sleep(0.1)
time.sleep(a.delay)
if proc.poll() is None:
    os.killpg(proc.pid, signal.SIGINT if a.signal == "INT" else signal.SIGTERM)
try:
    rc = proc.wait(timeout=60)
except subprocess.TimeoutExpired:
    os.killpg(proc.pid, signal.SIGKILL)
    rc = "HANG"
time.sleep(1)
after = snap(a.dir)
left = [r for r, _s, _m in after if "temporary" in r or ".tmp" in r]
orig_ok = all(x in after for x in before)
alive = live()
problems = []
if not seen:
    problems.append("trigger condition never happened")
if rc != 130:
    problems.append("exit status %s (expected 130)" % rc)
if left:
    problems.append("leftovers: %s" % left)
if not orig_ok:
    problems.append("an original archive was changed or removed")
if alive:
    problems.append("processes still running: %s" % alive)
print("rc=%s seen=%s leftovers=%s originals_ok=%s live=[%s]" % (rc, seen, left, orig_ok, alive))
sys.exit(1 if problems else 0)
