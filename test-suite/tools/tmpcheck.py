#!/usr/bin/env python3
"""Check the private temporary log directory of a running cleanser.

Starts the script with TMPDIR pointing at an empty directory, waits until a progress log shows up inside the private
directory, checks the directory (mode 0700, owned by this user, the log inside) and optionally that some paths do NOT
exist, sends a signal to the whole process group and checks that nothing is left in TMPDIR.

usage: tmpcheck.py --script S --dir D --tmp T --signal (INT|TERM) --wait-log NAME [--shim DIR] [--env K=V ...]
                   [--absent GLOB ...] [--arg=--flag ...]
Exit status 0 = everything as expected.
"""
import argparse, glob, os, signal, stat, subprocess, sys, time

ap = argparse.ArgumentParser()
ap.add_argument("--script", required=True); ap.add_argument("--dir", required=True); ap.add_argument("--tmp", required=True)
ap.add_argument("--signal", choices=["INT", "TERM"], required=True); ap.add_argument("--wait-log", required=True)
ap.add_argument("--shim"); ap.add_argument("--env", action="append", default=[]); ap.add_argument("--absent", action="append", default=[])
ap.add_argument("--arg", action="append", default=[]); ap.add_argument("--timeout", type=float, default=40)
a = ap.parse_args()
os.makedirs(a.tmp, exist_ok=True)
env = dict(os.environ); env["TMPDIR"] = a.tmp
if a.shim:
    env["PATH"] = a.shim + ":" + env["PATH"]
for kv in a.env:
    k, v = kv.split("=", 1); env[k] = v
for k in ("SHIM_CNT",):
    if k in env:
        open(env[k], "w").write("0")
def _reset():
    signal.signal(signal.SIGINT, signal.SIG_DFL); signal.signal(signal.SIGTERM, signal.SIG_DFL)
cmd = ["bash", a.script, "-y", "-t", "first", "--force-with-risks", "--no-redump-verification", "--no-output-archives-test", "-d", a.dir] + a.arg
p = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env, start_new_session=True, stdin=subprocess.DEVNULL, preexec_fn=_reset)
t0 = time.time(); found = None
while time.time() - t0 < a.timeout and p.poll() is None:
    g = glob.glob(os.path.join(a.tmp, "ps2_archive_cleanser.*"))
    if g and os.path.exists(os.path.join(g[0], a.wait_log)):
        found = g[0]; break
    time.sleep(0.2)
problems = []
info = "no private directory appeared"
if found:
    st = os.stat(found)
    info = "mode=%s owner_is_me=%s contents=%s" % (oct(stat.S_IMODE(st.st_mode)), st.st_uid == os.getuid(), sorted(os.listdir(found)))
    if stat.S_IMODE(st.st_mode) != 0o700: problems.append("mode is not 0700")
    if st.st_uid != os.getuid(): problems.append("not owned by the current user")
    for pat in a.absent:
        hit = glob.glob(os.path.join(a.dir, pat))
        if hit: problems.append("unexpected file in the staging area: %s" % hit)
else:
    problems.append("the private temp directory (with %s) never appeared" % a.wait_log)
if p.poll() is None:
    os.killpg(p.pid, signal.SIGINT if a.signal == "INT" else signal.SIGTERM)
try:
    rc = p.wait(timeout=40)
except subprocess.TimeoutExpired:
    os.killpg(p.pid, signal.SIGKILL); rc = "HANG"
time.sleep(1)
left = os.listdir(a.tmp)
if rc != 130: problems.append("exit status %s (expected 130)" % rc)
if left: problems.append("left in TMPDIR: %s" % left)
print("%s | exit=%s | left in TMPDIR=%s" % (info, rc, left))
sys.exit(1 if problems else 0)
