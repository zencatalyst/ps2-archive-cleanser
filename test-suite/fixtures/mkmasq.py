#!/usr/bin/env python3
"""Write real gzip/bzip2/xz/zip/tar files named "Test Game (USA).7z" into OUT/<kind>/.
usage: mkmasq.py SOURCE.iso OUT"""
import bz2, gzip, io, lzma, os, sys, tarfile, zipfile
src, out = sys.argv[1], sys.argv[2]
data = open(src, "rb").read(); inner = "Test Game (USA).iso"
for kind in ("gzip", "bzip2", "xz", "zip", "tar"):
    d = os.path.join(out, kind); os.makedirs(d, exist_ok=True); p = os.path.join(d, "Test Game (USA).7z")
    if kind == "gzip": open(p, "wb").write(gzip.compress(data))
    elif kind == "bzip2": open(p, "wb").write(bz2.compress(data))
    elif kind == "xz": open(p, "wb").write(lzma.compress(data))
    elif kind == "zip":
        with zipfile.ZipFile(p, "w", zipfile.ZIP_DEFLATED) as z: z.writestr(inner, data)
    else:
        with tarfile.open(p, "w") as t:
            ti = tarfile.TarInfo(inner); ti.size = len(data); t.addfile(ti, io.BytesIO(data))
