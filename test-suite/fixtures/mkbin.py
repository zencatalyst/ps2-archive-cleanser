#!/usr/bin/env python3
"""Wrap a 2048-byte-sector ISO into a MODE2/2352 BIN.  usage: mkbin.py IN.iso OUT.bin"""
import sys


def bcd(n):
    return ((n // 10) << 4) | (n % 10)


sync = b"\x00" + b"\xff" * 10 + b"\x00"
sub = bytes([0, 0, 8, 0, 0, 0, 8, 0])
with open(sys.argv[1], "rb") as f, open(sys.argv[2], "wb") as o:
    lba = 0
    while True:
        d = f.read(2048)
        if not d:
            break
        assert len(d) == 2048
        t = lba + 150
        o.write(sync + bytes([bcd(t // 4500), bcd((t // 75) % 60), bcd(t % 75), 2]) + sub + d + b"\x00" * 280)
        lba += 1
