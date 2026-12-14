#!/usr/bin/env python3
"""Live test of the 99% memory guard: start a real compression pass with a fake /proc/meminfo,
switch MemAvailable mid-run, and report whether the script killed itself.

usage: memkill.py --script S --dir D --avail-after KB --expect (kill|ok) --unshare-opts "-m"
"""
import argparse, os, signal, subprocess, sys, tempfile, time

p = argparse.ArgumentParser()
p.add_argument("--script", required=True)
p.add_argument("--dir", required=True)
p.add_argument("--avail-after", type=int, required=True)
p.add_argument("--expect", choices=["kill", "ok"], required=True)
p.add_argument("--unshare-opts", required=True)
p.add_argument("--total", type=int, default=4087608)
p.add_argument("--marker", default="Recompressing")
p.add_argument("--shim")
p.add_argument("--arg", action="append", default=[])
p.add_argument("--start-avail", type=int, default=3000000)
a = p.parse_args()
real = open("/proc/meminfo").read().splitlines()
fake = tempfile.NamedTemporaryFile("w", delete=False, suffix=".meminfo")
fake.close()


def setfake(total, avail):
    out = []
    for l in real:
        if l.startswith("MemTotal:"):
            l = "MemTotal:%16d kB" % total
        elif l.startswith("MemAvailable:"):
            l = "MemAvailable:%12d kB" % avail
        out.append(l)
    open(fake.name, "w").write("\n".join(out) + "\n")


def snap(d):
    return sorted((os.path.relpath(os.path.join(r, n), d), os.lstat(os.path.join(r, n)).st_size)
                  for r, _ds, fs in os.walk(d) for n in fs)


before = snap(a.dir)
setfake(a.total, a.start_avail)
outf = a.dir + ".memkill.out"
inner = 'mount --bind "$1" /proc/meminfo && shift && exec "$@"'
cmd = ["unshare"] + a.unshare_opts.split() + ["bash", "-c", inner, "x", fake.name,
       "bash", a.script, "-y", "-t", "first", "--force-with-risks", "--no-redump-verification", "--no-output-archives-test", "-d", a.dir] + a.arg
env = dict(os.environ)
if a.shim:
    env["PATH"] = a.shim + ":" + env["PATH"]
with open(outf, "wb") as f:
    proc = subprocess.Popen(cmd, stdout=f, stderr=subprocess.STDOUT, start_new_session=True, stdin=subprocess.DEVNULL, env=env)
t0 = time.time()
while time.time() - t0 < 100 and proc.poll() is None:
    if a.marker.encode() in open(outf, "rb").read():
        break
    time.sleep(0.1)
time.sleep(4)                       # now inside the game pass
setfake(a.total, a.avail_after)
try:
    rc = proc.wait(timeout=120)
except subprocess.TimeoutExpired:
    os.killpg(proc.pid, signal.SIGKILL)
    rc = "TIMEOUT"
time.sleep(1)
txt = open(outf, "rb").read().decode(errors="replace").replace("\r", "\n")
killed = "CRITICAL ERROR" in txt and "99%" in txt
after = snap(a.dir)
left = [r for r, _s in after if "temporary" in r or ".tmp" in r]
problems = []
if a.expect == "kill":
    if not killed or rc != 1:
        problems.append("expected the guard to kill the run (rc=%s, message=%s)" % (rc, killed))
    if left:
        problems.append("leftovers: %s" % left)
    if not all(x in after for x in before):
        problems.append("original archive changed")
else:
    if killed or rc != 0:
        problems.append("guard fired but should not have (rc=%s, message=%s)" % (rc, killed))
print("rc=%s guard_message=%s leftovers=%s" % (rc, killed, left))
os.unlink(fake.name)
sys.exit(1 if problems else 0)
