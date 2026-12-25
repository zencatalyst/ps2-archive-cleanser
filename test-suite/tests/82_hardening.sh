#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# v2.7.x hardening (audit findings F01-F08 and F11-F15; F09 is in 81_completion.sh, F10 in 79_creator_note.sh and the
# size limits, including 0-byte extras, in 70_caps.sh). Every block says what the older behavior was.
export PATH="$SHIMS/nproc-gnu:$PATH" TRUE_CPUS=8
D="$ROOT/tools/pty_drive.py"
VO=(-y -t first --force-with-risks --no-redump-verification --validate-only)
RUN=("${FAST[@]}")
REF="$FIX/ref/Test Game (USA).iso"
pty() { local d=$1 o=$2; shift 2; python3 "$D" --script "$SCRIPT" --dir "$d" --timeout 60 --out "$o" "$@" > "$o.prompts" 2>&1; PRC=$?; }
# mk <dir> <base> name=@source | name=SIZE | name=link:target ...   builds <dir>/<base>.7z from exactly these files
mk() {
  local out=$1 base=$2 t spec name val; shift 2
  t="$WORK/mk.$RANDOM$RANDOM"; mkdir -p "$t" "$out"
  for spec in "$@"; do
    name=${spec%%=*}; val=${spec#*=}
    case $val in
      @*) cp -- "${val#@}" "$t/$name";;
      link:*) ln -s -- "${val#link:}" "$t/$name";;
      *) head -c "$val" /dev/urandom > "$t/$name";;
    esac
  done
  ( cd "$t" && "$REAL_7Z" a -t7z -mx1 -snl -spd -bso0 -bsp0 "$out/$base.7z" ./* ) > /dev/null 2>&1
  rm -rf "$t"
}
there() { [ -e "$1" ] && echo yes || echo no; }
names() { (cd "$1" 2>/dev/null && printf '%s\n' * | LC_ALL=C sort | tr '\n' '|'); }
shimdir() { local d="$WORK/shim.$RANDOM$RANDOM"; mkdir -p "$d"; printf '%s' "$d"; }   # then write $d/<command>

echo "-- F01: a read-only input archive (older: mv asked a question and the archive was not moved)"
if [ "$(id -u)" = 0 ]; then skip "a read-only (0444) input archive is processed without an extra prompt" "running as root (mv never asks root)"; else
  d=$(newdir h_f01 "$FIX"/iso/*.7z); chmod 444 "$d"/*.7z
  pty "$d" "$WORK/h_f01.out"
  eq "read-only input, interactive run: exit 0" 0 "$PRC"
  eq "  the archive is in PS2-Games" yes "$(there "$d/PS2-Games/Test Game (USA).7z")"
  eq "  and no longer in the target directory" no "$(there "$d/Test Game (USA).7z")"
fi

echo "-- F02: names that differ only in the .7z/.7Z case (older: one archive silently replaced the other)"
d=$(newdir h_f02 "$FIX"/iso/*.7z); cp "$d/Test Game (USA).7z" "$d/Test Game (USA).7Z"; b=$(snapctime "$d")
run_cleanser "${RUN[@]}" -d "$d"
eq "Test Game.7z + Test Game.7Z in the target: exit 1" 1 "$RC"
out_has "  refused with a clear message" "Found duplicate archive names differing only in extension case"
eq "  nothing was touched" "$b" "$(snapctime "$d")"
d=$(newdir h_f02b "$FIX"/iso/*.7z); mkdir "$d/PS2-Games"; echo old > "$d/PS2-Games/Test Game (USA).7Z"
run_cleanser "${RUN[@]}" -d "$d"
eq "PS2-Games already holds X.7Z: the run exits 0" 0 "$RC"
eq "  X.7z counts as a duplicate and is skipped" yes "$(there "$d/Skipped-PS2-Game-Archives/Test Game (USA).7z")"
eq "  the old .7Z is unchanged" old "$(cat "$d/PS2-Games/Test Game (USA).7Z")"
d=$(newdir h_f02c "$FIX"/iso/*.7z); mkdir "$d/PS2-Games"; echo old > "$d/PS2-Games/Test Game (USA).7Z"
run_cleanser "${RUN[@]}" --overwrite-existing -d "$d"
eq "--overwrite-existing with an existing X.7Z: exit 0" 0 "$RC"
eq "  only X.7z remains in PS2-Games" "Test Game (USA).7z|" "$(names "$d/PS2-Games")"

echo "-- F03: trimming a long Creator's Note line must be quick for any placement of the spaces"
d=$(newdir h_f03 "$FIX"/iso/*.7z); printf -v pad '%100000s' ''
OUT="$WORK/h_f03a.out"; { timeout -s KILL 30 "$BASH_BIN" "$SCRIPT" "${VO[@]}" -d "$d" --creator-note "x$pad" > "$OUT" 2>&1; } 2>/dev/null; rc=$?
eq "100,000 trailing spaces: exit 0 within 30 s (no hang, no crash)" 0 "$rc"
out_has "  one note line" "Creator's note: +Custom \(1 line\)"
printf -v pad '%4000s' ''; printf 'x%sy\n' "$pad" > "$WORK/h_inner.txt"
OUT="$WORK/h_f03b.out"; { timeout -s KILL 20 "$BASH_BIN" "$SCRIPT" "${VO[@]}" -d "$d" --creator-note-file "$WORK/h_inner.txt" > "$OUT" 2>&1; } 2>/dev/null; rc=$?
eq "a 4,003-byte note file with 4,000 spaces inside the line: refused within 20 s (exit 1)" 1 "$rc"
out_has "  as too wide" "Line 1 of Creator's Note file .* is 4002 columns wide"
# no 'timeout' here: uutils timeout (Ubuntu 26.04) refuses a non-UTF-8 argument (exit 125) before the script starts
OUT="$WORK/h_f03c.out"; { LC_ALL=C.UTF-8 "$BASH_BIN" "$SCRIPT" "${VO[@]}" -d "$d" --creator-note "abc$(printf '\xff')" > "$OUT" 2>&1; } 2>/dev/null; rc=$?
eq "an invalid byte in a UTF-8 locale: exit 1 (the trim must not drop it)" 1 "$rc"
out_has "  reported" "Invalid characters in '--creator-note' line 1"

echo "-- F04: 7-Zip wildcards in names are off (-spd); older: the pattern also matched the other archive"
d=$(newdir h_f04)
cp "$REF" "$WORK/Game ? (USA).iso"; cp "$REF" "$WORK/Game A (USA).iso"
mk "$d" "Game ? (USA)" "Game ? (USA).iso=@$WORK/Game ? (USA).iso"
mk "$d" "Game A (USA)" "Game A (USA).iso=@$WORK/Game A (USA).iso"
run_cleanser "${RUN[@]}" -d "$d"
eq "'Game ? (USA)' next to 'Game A (USA)': exit 0" 0 "$RC"
eq "  both archives are in PS2-Games" "Game ? (USA).7z|Game A (USA).7z|" "$(names "$d/PS2-Games")"
base='Odd [1] {a} @b $c ? (USA)'; d=$(newdir h_f04b); cp "$REF" "$WORK/odd.iso"
mk "$d" "$base" "$base.iso=@$WORK/odd.iso" 'Cover [1] ?* (a).jxl=200' 'X*.pdf=200' 'Xy.pdf=200' '?.jxl=200' 'a.jxl=200' '[a-z].pdf=200'
run_cleanser "${RUN[@]}" -d "$d"
eq "wildcard characters in the archive and extra names: exit 0" 0 "$RC"
got=$("$REAL_7Z" l -ba -slt -spd "$d/PS2-Games/$base.7z" 2>/dev/null | sed -n 's/^Path = //p' | LC_ALL=C sort | tr '\n' '|')
want=$(printf '%s\n' "$base.iso" 'Cover [1] ?* (a).jxl' 'X*.pdf' 'Xy.pdf' '?.jxl' 'a.jxl' '[a-z].pdf' Verification.txt | LC_ALL=C sort | tr '\n' '|')
eq "  the output holds each file exactly once" "$want" "$got"

echo "-- F05: the 'Z' UTC suffix (older: refused)"
d=$(newdir h_f05 "$FIX"/iso/*.7z); ts() { run_cleanser -y -t "$1" --force-with-risks --no-redump-verification --validate-only -d "$d"; }
for t in 2014-01-01T00:00:00Z 2020-06-15T12:30:45Z; do ts "$t"; eq "-t $t: accepted" 0 "$RC"; done
ts 2013-12-31T23:59:59Z; eq "-t 2013-12-31T23:59:59Z: exit 1" 1 "$RC"; out_has "  as too old" "cannot be older than 2014-01-01T00:00:00Z"
for t in 2020-02-30T10:00:00Z 2020-06-15T12:30:45z 2020-06-15T12:30:45ZZ; do ts "$t"; eq "-t $t: exit 1" 1 "$RC"; out_has "  as invalid" "Invalid ISO 8601 date/time or calendar value"; done
out_has "  and the hint shows the Z form" 'YYYY-MM-DDTHH:mm:ssZ or YYYY-MM-DDTHH:mm:ss'

echo "-- F06/F08: a .cue with a UTF-8 BOM, and a BIN whose name starts with '-' (older: both failed)"
cue() { printf '%sFILE "%s.bin" BINARY\r\n  TRACK 01 MODE2/2352\r\n    INDEX 01 00:00:00\r\n' "$2" "$1"; }
bom=$(printf '\xef\xbb\xbf')
for row in "BOM CD (USA)|$bom" "-dash CD (USA)|" "-dash BOM CD (USA)|$bom"; do
  base=${row%%|*}; pre=${row#*|}; d=$(newdir h_cue); cue "$base" "$pre" > "$WORK/h.cue"
  mk "$d" "$base" "$base.bin=@$FIX/refcd/Test CD Game (USA).bin" "$base.cue=@$WORK/h.cue"
  run_cleanser "${RUN[@]}" -d "$d"
  eq "'$base'$([ -n "$pre" ] && echo ' with a BOM'): exit 0" 0 "$RC"
  out_has "  the disc is verified" "Verified PlayStation 2 BIN/CUE image"
done
d=$(newdir h_cue2); cue "Scan CD (USA)" "" > "$WORK/h.cue"
mk "$d" "Scan CD (USA)" "Scan CD (USA).bin=@$FIX/refcd/Test CD Game (USA).bin" "Scan CD (USA).cue=@$WORK/h.cue" 'temp_bchunk_scan01.jxl=300'
run_cleanser "${RUN[@]}" -d "$d"
eq "an extra named temp_bchunk_scan01.jxl next to a BIN/CUE game: exit 0" 0 "$RC"
got=$("$REAL_7Z" l -ba -slt "$d/PS2-Games/Scan CD (USA).7z" 2>/dev/null | sed -n 's/^Path = //p' | LC_ALL=C sort | tr '\n' '|')
eq "  it is kept, and no scan files are packed" "Scan CD (USA).bin|Scan CD (USA).cue|Verification.txt|temp_bchunk_scan01.jxl|" "$got"

echo "-- F07: a symbolic link inside an input archive (older: accepted)"
d=$(newdir h_f07); cp "$REF" "$WORK/h.iso"
mk "$d" "Test Game (USA)" "Test Game (USA).iso=@$WORK/h.iso" 'Cover.jxl=link:/etc/hostname'
b=$(snapctime "$d"); run_cleanser "${RUN[@]}" -d "$d"
eq "symlink inside the archive: exit 1" 1 "$RC"
out_has "  refused in Stage 1" 'contains symbolic links \(symlinks inside archives are not supported\)'
eq "  nothing was touched" "$b" "$(snapctime "$d")"

echo "-- F11: the reason for a failed compression pass is shown (older: no reason)"
s=$(shimdir); cat > "$s/7z" <<'SH'
#!/bin/sh
if [ "$1" = a ]; then
  n=$(($(cat "$SHIM_CNT" 2>/dev/null || echo 0) + 1)); echo "$n" > "$SHIM_CNT"
  if [ "$n" = 2 ]; then echo "ERROR: Can not write output file : No space left on device" >&2; exit 2; fi
fi
exec "$REAL_7Z" "$@"
SH
chmod +x "$s/7z"; d=$(newdir h_f11 "$FIX"/iso/*.7z); b=$(snapall "$d"/*.7z)
PATH="$s:$PATH" SHIM_CNT="$WORK/h_f11.cnt" run_cleanser "${RUN[@]}" -d "$d"
eq "second 7z pass fails: exit 1" 1 "$RC"
out_has "  the 7-Zip reason ends the error line, in parentheses" '\(Can not write output file : No space left on device\)\.$'
eq "  the input archive is unchanged" "$b" "$(snapall "$d"/*.7z)"

echo "-- F12: a malformed internal disc date falls back to 2013-12-31 (older: the run failed)"
s=$(shimdir); cat > "$s/7z" <<'SH'
#!/bin/sh
last=""; slt=0; for a in "$@"; do last=$a; [ "$a" = -slt ] && slt=1; done
case "$1:$slt:$last" in
  l:0:*.iso) "$REAL_7Z" "$@" | sed -E "s/^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}/$SHIM_DATE/"; exit ;;
esac
exec "$REAL_7Z" "$@"
SH
chmod +x "$s/7z"
for bad in "2026-13-45 25:61:61" "2026-12-11 08:27   "; do
  d=$(newdir h_f12 "$FIX"/iso/*.7z)
  PATH="$s:$PATH" SHIM_DATE="$bad" run_cleanser "${RUN[@]}" -d "$d"
  eq "disc date '$bad': exit 0" 0 "$RC"
  out_has "  the fallback is announced" "Internal date unreadable\. Defaulting to 2013-12-31 00:00:00 UTC\."
  got=$(TZ=UTC "$REAL_7Z" l -ba -slt "$d/PS2-Games/Test Game (USA).7z" 2>/dev/null | awk '/^Path = /{p=substr($0,8)} /^Modified = / && p ~ /\.iso$/{print substr($0,12,19)}')
  eq "  the ISO is stamped with it" "2013-12-31 00:00:00" "$got"
done

echo "-- F13: ramfs reports 0 free blocks, so available RAM is used instead (older: '0.00 GiB' warning)"
if need_fake_meminfo "ramfs free space"; then
  s=$(shimdir); cat > "$s/df" <<'SH'
#!/bin/sh
last=""; T=0; for a in "$@"; do last=$a; [ "$a" = -T ] && T=1; done
if [ "$last" = "$SHIM_RAMFS_DIR" ]; then
  echo "Filesystem Type Size Used Avail Use% Mounted"
  if [ "$T" = 1 ]; then echo "shim ramfs 0 0 0 0% $last"; else echo "shim 0 0 0 0% $last"; fi
  exit 0
fi
exec "$SHIM_REAL_DF" "$@"
SH
  chmod +x "$s/df"; REAL_DF=$(command -v df); GiB=1048576
  d=$(newdir h_f13 "$FIX"/iso/*.7z); d=$(cd "$d" && pwd -P)
  PATH="$s:$PATH" SHIM_RAMFS_DIR="$d" SHIM_REAL_DF="$REAL_DF" run_cleanser_meminfo $((64*GiB)) $((60*GiB)) "${VO[@]}" -d "$d"
  eq "ramfs target, 60 GiB available RAM: exit 0" 0 "$RC"
  out_has "  the target is treated as a ramdisk" "ramdisk"
  out_lacks "  no free-space warning" "Free (ramdisk|disk) space in target directory"
  if need_shm "ramfs --ramdisk-dir"; then
    mkdir -p "$SHM/h_rd"; rd=$(cd "$SHM/h_rd" && pwd -P)
    PATH="$s:$PATH" SHIM_RAMFS_DIR="$rd" SHIM_REAL_DF="$REAL_DF" run_cleanser_meminfo $((64*GiB)) $((60*GiB)) "${VO[@]}" -d "$d" --ramdisk-dir "$rd"
    eq "ramfs --ramdisk-dir, 60 GiB available RAM: exit 0" 0 "$RC"
    out_lacks "  no free-space warning for it" 'Free ramdisk space in ".*h_rd" is'
  fi
fi

echo "-- F14: with several DAT files the newest <version> wins (older: the last file name)"
crc=$(rhash --crc32 --simple "$REF" | cut -d' ' -f1); sha=$(rhash --sha1 --simple "$REF" | cut -d' ' -f1)
dat() { mkdat "$1" "$3" "$4"; sed -i "s/2026-11-01 00-00-00/$2/g" "$1"; }   # dat <file> <version> <crc> <sha1>
dv() { run_cleanser -y -t first --force-with-risks --redump-verification --validate-only -d "$d"; }
d=$(newdir h_f14 "$FIX"/iso/*.7z)
dat "$d/A newer.dat" "2026-12-01 00-00-00" "$crc" "$sha"; dat "$d/Z older.dat" "2026-01-01 00-00-00" 00000000 0000000000000000000000000000000000000000
dv; eq "newer version in the file that sorts first: validation passes" 0 "$RC"
out_has "  it is the one selected" 'Selected latest DAT file: "A newer\.dat"'
d=$(newdir h_f14b "$FIX"/iso/*.7z)
dat "$d/dat-9.dat" "2026-12-01 00-00-00" 00000000 0000000000000000000000000000000000000000; dat "$d/dat-10.dat" "2026-12-01 00-00-00" "$crc" "$sha"
dv; eq "same version: the last name in natural order (dat-10 after dat-9) wins" 0 "$RC"
out_has "  dat-10 is selected" 'Selected latest DAT file: "dat-10\.dat"'

echo "-- F15.1/F15.2: .jxl before .pdf, and one timestamp per category (older: one second per file)"
d=$(newdir h_f15)
mk "$d" "Aux Game (USA)" "Aux Game (USA).iso=@$FIX/refaux/Aux Game (USA).iso" 'B.pdf=300' 'A.pdf=300' 'D.jxl=300' 'C.jxl=300'
run_cleanser -y -t 2020-06-15T12:30:45+00:00 --force-with-risks --no-redump-verification --no-output-archives-test -d "$d"
eq "a game with two .jxl and two .pdf: exit 0" 0 "$RC"
a="$d/PS2-Games/Aux Game (USA).7z"
x="$WORK/h_f15x"; mkdir -p "$x"; "$REAL_7Z" x -y -o"$x" "$a" Verification.txt > /dev/null 2>&1
order=$(grep -aoE '(Aux Game \(USA\)\.iso|[A-D]\.(jxl|pdf))' "$x/Verification.txt" | awk '!seen[$0]++' | tr '\n' ' ')
eq "  Verification.txt lists the game, then .jxl, then .pdf" "Aux Game (USA).iso C.jxl D.jxl A.pdf B.pdf " "$order"
declare -A t=()
while IFS='|' read -r p m; do t[$p]=$(date -u -d "$m" +%s); done < <(TZ=UTC "$REAL_7Z" l -ba -slt "$a" | awk '/^Path = /{p=substr($0,8)} /^Modified = /{print p "|" substr($0,12,19)}')
g=${t[Aux Game (USA).iso]:-0}
rel() { echo $(( ${t[$1]:-0} - g )); }
eq "  seconds after the game file: manifest, both .jxl, both .pdf" "1 2 2 3 3" "$(rel Verification.txt) $(rel C.jxl) $(rel D.jxl) $(rel A.pdf) $(rel B.pdf)"
eq "  the outer archive is 1 s after the last category" 4 "$(( $(stat -c %Y "$a") - g ))"

echo "-- F15.4: an empty --ramdisk-dir value"
d=$(newdir h_f154 "$FIX"/iso/*.7z); run_cleanser "${VO[@]}" -d "$d" --ramdisk-dir ""
eq "--ramdisk-dir \"\": exit 1" 1 "$RC"; out_has "  needs a value" "Option '--ramdisk-dir' requires"

echo "-- F04: '*' in names (v2.7.0 and older: 7-Zip put the archive name into the -o path)"
for base in 'A*B' 'A *y (USA)' '*'; do
  d=$(newdir h_star); cp "$REF" "$WORK/star.iso"; mk "$d" "$base" "$base.iso=@$WORK/star.iso"
  run_cleanser "${RUN[@]}" -d "$d"
  eq "'$base': exit 0" 0 "$RC"
  got=$("$REAL_7Z" l -ba -slt -spd "$d/PS2-Games/$base.7z" 2>/dev/null | sed -n 's/^Path = //p' | LC_ALL=C sort | tr '\n' '|')
  eq "  the output holds the disc image and the manifest" "$(printf '%s\n' "$base.iso" Verification.txt | LC_ALL=C sort | tr '\n' '|')" "$got"
done
d=$(newdir h_starcd); base='CD *1 (USA)'; printf 'FILE "%s.bin" BINARY\r\n  TRACK 01 MODE2/2352\r\n    INDEX 01 00:00:00\r\n' "$base" > "$WORK/h.cue"
mk "$d" "$base" "$base.bin=@$FIX/refcd/Test CD Game (USA).bin" "$base.cue=@$WORK/h.cue"
run_cleanser "${RUN[@]}" -d "$d"; eq "a BIN/CUE game with '*' in its name: exit 0" 0 "$RC"
out_has "  the no-DAT notice points to redump.info" 'against Redump\.info database'
eq "  no redump.org reference is left in the script" 0 "$(grep -ci 'redump\.org' "$SCRIPT")"

echo "-- relative paths: Steps 3 and 8 run 7z from inside the extraction folder (v2.7.0: a relative TMPDIR broke Step 8)"
root=$(newdir h_rel); mkdir -p "$root/games" "$root/rel tmp"; cp "$FIX"/iso/*.7z "$root/games/"
pushd "$root" > /dev/null || exit 1; run_cleanser "${RUN[@]}" -d games; popd > /dev/null || exit 1
eq "a relative -d: exit 0" 0 "$RC"
eq "  the output is in PS2-Games" yes "$(there "$root/games/PS2-Games/Test Game (USA).7z")"
rm -rf "$root/games"; mkdir -p "$root/games"; cp "$FIX"/iso/*.7z "$root/games/"
pushd "$root" > /dev/null || exit 1; TMPDIR="rel tmp" run_cleanser "${RUN[@]}" -d games; popd > /dev/null || exit 1
eq "a relative TMPDIR: exit 0" 0 "$RC"
eq "  the output is in PS2-Games" yes "$(there "$root/games/PS2-Games/Test Game (USA).7z")"
eq "  the temporary log folder is removed" "" "$(ls -A "$root/rel tmp")"
if need_shm "a relative --ramdisk-dir"; then
  mkdir -p "$SHM/h_relrd/rd"; rm -rf "$root/games"; mkdir -p "$root/games"; cp "$FIX"/iso/*.7z "$root/games/"
  pushd "$SHM/h_relrd" > /dev/null || exit 1; run_cleanser "${RUN[@]}" -d "$root/games" --ramdisk-dir rd; popd > /dev/null || exit 1
  eq "a relative --ramdisk-dir: exit 0" 0 "$RC"
  eq "  the output is in PS2-Games" yes "$(there "$root/games/PS2-Games/Test Game (USA).7z")"
fi

echo "-- v2.7.2: archive names with an empty or dot-only base (.7z, ..7z, ...7z) are refused by name"
for base in "" . ..; do
  d=$(newdir h_dot); cp "$REF" "$WORK/$base.iso"
  ( cd "$WORK" && "$REAL_7Z" a -t7z -mx1 -spd -bso0 -bsp0 "$d/$base.7z" "./$base.iso" > /dev/null ); echo notes > "$d/My notes.txt"
  b=$(snapctime "$d")
  timeout 120 "$BASH_BIN" "$SCRIPT" "${RUN[@]}" -d "$d" > "$WORK/h_dot.out" 2> "$WORK/h_dot.err"; rc=$?
  eq "'$base.7z': exit 1" 1 "$rc"
  OUT="$WORK/h_dot.out"; out_has "  named as an invalid base name" "invalid base name \(\"$base\.7z\"\)"
  eq "  nothing on stderr" "" "$(cat "$WORK/h_dot.err")"
  eq "  nothing was touched" "$b" "$(snapctime "$d")"
done

echo "-- v2.7.2: relative paths that start with '-' (v2.7.1: TMPDIR=-x failed)"
root=$(newdir h_dash); mkdir -p -- "$root/-games" "$root/-tmp"; cp "$FIX"/iso/*.7z "$root/-games/"
pushd "$root" > /dev/null || exit 1; TMPDIR=-tmp run_cleanser "${RUN[@]}" --target-dir=-games; popd > /dev/null || exit 1
eq "TMPDIR=-tmp with --target-dir=-games: exit 0" 0 "$RC"
eq "  the output is in PS2-Games" yes "$(there "$root/-games/PS2-Games/Test Game (USA).7z")"
eq "  the temporary log folder is removed" "" "$(ls -A -- "$root/-tmp")"
if need_shm "--ramdisk-dir=-rd"; then
  mkdir -p -- "$SHM/h_dashrd/-rd"; rm -rf -- "$root/-games"; mkdir -p -- "$root/-games"; cp "$FIX"/iso/*.7z "$root/-games/"
  pushd "$SHM/h_dashrd" > /dev/null || exit 1; run_cleanser "${RUN[@]}" -d "$root/-games" --ramdisk-dir=-rd; popd > /dev/null || exit 1
  eq "--ramdisk-dir=-rd: exit 0" 0 "$RC"
  eq "  the output is in PS2-Games" yes "$(there "$root/-games/PS2-Games/Test Game (USA).7z")"
fi

echo "-- v2.7.2: a path that is exactly '-' means ./-, not \$OLDPWD (older: 'cd -- -' went to the previous directory)"
root=$(newdir h_bare); mkdir -p -- "$root/here/-" "$root/previous"; cp "$FIX"/iso/*.7z "$root/here/-/"; cp "$FIX"/iso/*.7z "$root/previous/"
b=$(snapctime "$root/previous")
pushd "$root/here" > /dev/null || exit 1; OLDPWD="$root/previous" run_cleanser "${RUN[@]}" --target-dir=-; popd > /dev/null || exit 1
eq "--target-dir=-: exit 0" 0 "$RC"
eq "  the folder named '-' is processed" yes "$(there "$root/here/-/PS2-Games/Test Game (USA).7z")"
eq "  the previous directory is untouched" "$b" "$(snapctime "$root/previous")"
if need_shm "a bare '-' for --ramdisk-dir"; then
  mkdir -p "$SHM/h_bareprev" "$SHM/h_barehere/-"; rm -f -- "$root/here/-"/*.7z; cp "$FIX"/iso/*.7z "$root/previous/"
  pushd "$root/here" > /dev/null || exit 1; OLDPWD="$SHM/h_bareprev" run_cleanser "${VO[@]}" -d "$root/previous" --ramdisk-dir=-; popd > /dev/null || exit 1
  eq "--ramdisk-dir=- with './-' on disk and a tmpfs previous directory: exit 1" 1 "$RC"
  out_has "  './-' is the one checked" "not backed by a ramdisk"
  pushd "$SHM/h_barehere" > /dev/null || exit 1; OLDPWD="$root/previous" run_cleanser "${VO[@]}" -d "$root/previous" --ramdisk-dir=-; popd > /dev/null || exit 1
  eq "--ramdisk-dir=- with './-' on tmpfs: exit 0" 0 "$RC"
fi
mkdir -p "$root/plain"; rm -rf -- "$root/previous/PS2-Games"; cp "$FIX"/iso/*.7z "$root/previous/"
pushd "$root/plain" > /dev/null || exit 1; TMPDIR=- run_cleanser "${RUN[@]}" -d "$root/previous"; popd > /dev/null || exit 1
eq "TMPDIR=- without a './-' folder, a real run: exit 1" 1 "$RC"
out_has "  refused" 'Temporary directory "-" does not exist'
# with a './-' folder the log folder must go there: an unusable OLDPWD shows whether 'cd -' was used
pushd "$root/here" > /dev/null || exit 1; TMPDIR=- OLDPWD="$root/no-such-dir" run_cleanser "${RUN[@]}" -d "$root/previous"; popd > /dev/null || exit 1
eq "TMPDIR=- with a './-' folder and no usable previous directory: exit 0" 0 "$RC"
eq "  the output is in PS2-Games" yes "$(there "$root/previous/PS2-Games/Test Game (USA).7z")"
