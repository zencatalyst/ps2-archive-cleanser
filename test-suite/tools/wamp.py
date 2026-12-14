#!/usr/bin/env python3
"""Measure how many bytes 7z writes when a small file is appended to an archive that already holds a big stored block
(old Step 8 order) versus when the big block is appended to an archive that holds only the small file (new order).
usage: wamp.py <workdir> [size_MiB]   prints: old_total_MiB new_total_MiB block_MiB ; exit 2 if /proc/<pid>/io is unreadable"""
import os, subprocess, sys
work = sys.argv[1]; mib = int(sys.argv[2]) if len(sys.argv) > 2 else 200
os.makedirs(work, exist_ok=True); os.chdir(work)
with open("big.bin", "wb") as f:
    for _ in range(mib): f.write(os.urandom(1 << 20))
open("Verification.txt", "w").write("manifest\n" * 2000)
real = os.environ.get("REAL_7Z", "7z")

def run(args):
    p = subprocess.Popen([real] + args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    # Wait for the exit WITHOUT reaping the child: /proc/<pid>/io of the exited (zombie) process still holds its FINAL totals.
    # (Polling every 20 ms and keeping the last sample lost the end of the writes on fast storage: the old-order total came out too
    # small and the "about 2x the block" check failed at random.)
    os.waitid(os.P_PID, p.pid, os.WEXITED | os.WNOWAIT)
    try:
        d = dict(l.split(": ") for l in open("/proc/%d/io" % p.pid).read().strip().splitlines())
        last = int(d["wchar"])
    except Exception:
        last = None
    p.wait()
    return last

base = ["a", "-t7z", "-m0=LZMA2", "-mx0", "-mmt=1", "-bso0", "-bsp0"]
def seq(steps):
    for f in ("x.7z", "x.7z.tmp"):
        if os.path.exists(f): os.remove(f)
    tot = 0
    for args in steps:
        w = run(args)
        if w is None: sys.exit(2)
        tot += w
    return tot / 1048576
old = seq([base + ["-ms=8g", "x.7z", "big.bin"], base + ["x.7z", "Verification.txt"]])
new = seq([base + ["x.7z", "Verification.txt"], base + ["-ms=8g", "x.7z", "big.bin"]])
print("%.1f %.1f %d" % (old, new, mib))
