#!/usr/bin/env bash
# make-fixtures.sh <dir> [--big]  - builds the small game archives used by the tests
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd); OUT=$1; BIG=${2:-}
mkdir -p "$OUT"; cd "$OUT"
sz() { 7z a -t7z -mx1 -bso0 -bsp0 "$@" >/dev/null; }
mkgame() { # dir name [old]
  mkdir -p "$1"; python3 "$HERE/mkiso.py" "$1/$2.iso" "${3:-}"
  ( cd "$1" && sz "$2.7z" "$2.iso" && rm "$2.iso" )
}
mkgame iso  "Test Game (USA)"
mkgame iso2 "Second Game (USA)"
mkgame aaa  "Aaa Game (USA)"      # sorts before "Test Game", used to check which archive is "first"
mkgame old  "Old One (USA)" old
mkgame old  "Old Two (USA)" old
# reference copy of the ISO, for independent hashing
mkdir -p ref && ( cd ref && 7z x -y -bso0 -bsp0 "../iso/Test Game (USA).7z" >/dev/null )
# CD game: BIN/CUE
mkdir -p cd cdwork
python3 "$HERE/mkiso.py" cdwork/cd.iso
python3 "$HERE/mkbin.py" cdwork/cd.iso "cdwork/Test CD Game (USA).bin"
printf 'FILE "Test CD Game (USA).bin" BINARY\r\n  TRACK 01 MODE2/2352\r\n    INDEX 01 00:00:00\r\n' > "cdwork/Test CD Game (USA).cue"
( cd cdwork && sz "../cd/Test CD Game (USA).7z" "Test CD Game (USA).bin" "Test CD Game (USA).cue" )
mkdir -p refcd && ( cd refcd && 7z x -y -bso0 -bsp0 "../cd/Test CD Game (USA).7z" >/dev/null )
rm -rf cdwork
# game with extras (.jxl + .pdf)
mkdir -p aux auxwork
python3 "$HERE/mkiso.py" "auxwork/Aux Game (USA).iso"
head -c 50000 /dev/urandom > "auxwork/Aux Game (USA).jxl"
head -c 70000 /dev/urandom > "auxwork/Aux Game (USA).pdf"
( cd auxwork && sz "../aux/Aux Game (USA).7z" "Aux Game (USA).iso" "Aux Game (USA).jxl" "Aux Game (USA).pdf" )
mkdir -p refaux && ( cd refaux && 7z x -y -bso0 -bsp0 "../aux/Aux Game (USA).7z" >/dev/null )
rm -rf auxwork
# corrupted copies (archive header intact, data damaged): listing works, "7z t" fails
mkdir -p bad
for pair in "iso/Test Game (USA)" "iso2/Second Game (USA)" "aaa/Aaa Game (USA)"; do
  cp "$pair.7z" "bad/$(basename "$pair").7z"
  python3 - "bad/$(basename "$pair").7z" <<'PY'
import sys
p = sys.argv[1]; b = bytearray(open(p, "rb").read()); i = len(b) // 2
for k in range(200): b[i + k] ^= 0xFF
open(p, "wb").write(b)
PY
done
# encrypted copies of "Test Game": data-encrypted, and header-encrypted (file names hidden too)
mkdir -p encdata enchdr encwork
cp "ref/Test Game (USA).iso" "encwork/Test Game (USA).iso"
( cd encwork && 7z a -t7z -mx1 -psecret -bso0 -bsp0 "../encdata/Test Game (USA).7z" "Test Game (USA).iso" >/dev/null \
             && 7z a -t7z -mx1 -psecret -mhe=on -bso0 -bsp0 "../enchdr/Test Game (USA).7z" "Test Game (USA).iso" >/dev/null )
rm -rf encwork
# other archive formats renamed to .7z (must be rejected by Stage 1)
python3 "$HERE/mkmasq.py" "ref/Test Game (USA).iso" masq
if [ "$BIG" = "--big" ]; then   # 120 MiB game (slow tests): a real multi-second compression pass
  mkdir -p big bigaux bigwork
  EXE_SIZE=125829120 python3 "$HERE/mkiso.py" "bigwork/Big Game (USA).iso"
  ( cd bigwork && sz "../big/Big Game (USA).7z" "Big Game (USA).iso" )
  head -c 3000000 /dev/urandom > "bigwork/Big Game (USA).jxl"
  head -c 2000000 /dev/urandom > "bigwork/Big Game (USA).pdf"
  ( cd bigwork && 7z a -t7z -mx0 -bso0 -bsp0 "../bigaux/Big Game (USA).7z" "Big Game (USA).iso" "Big Game (USA).jxl" "Big Game (USA).pdf" >/dev/null )
  rm -rf bigwork
fi
