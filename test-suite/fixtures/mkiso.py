#!/usr/bin/env python3
"""Write a minimal PS2-style ISO (SYSTEM.CNF + a BOOT2 executable).

usage: mkiso.py OUT.iso [old]
  env EXE_SIZE=<bytes>  size of the executable (default 300000)
  'old'                 stamps a 2004 mastering date (for timestamp tests)
"""
import io
import os
import sys
import time

if len(sys.argv) > 2 and sys.argv[2] == "old":
    time.time = lambda: 1087300000.0

import pycdlib  # noqa: E402

size = int(os.environ.get("EXE_SIZE", "300000"))
iso = pycdlib.PyCdlib()
iso.new(interchange_level=3, vol_ident="TESTPS2")
cnf = b"BOOT2 = cdrom0:\\SLUS_123.45;1\r\nVER = 1.00\r\nVMODE = NTSC\r\n"
iso.add_fp(io.BytesIO(cnf), len(cnf), "/SYSTEM.CNF;1")
exe = os.urandom(size)
iso.add_fp(io.BytesIO(exe), len(exe), "/SLUS_123.45;1")
iso.write(sys.argv[1])
iso.close()
