#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# Stage 1 size/count caps, tested at the exact byte. Archives are built from sparse files, so they cost almost no disk.
# A run is stopped as soon as Stage 1 has either accepted the archive ("Processing:" appears) or rejected it.
mkarc() { # dir base spec...   spec = name=SIZE (sparse zeros) | name=@/path/to/file (copy)
  local dir=$1 base=$2; shift 2; local st="$WORK/capstage"; rm -rf "$st" "$dir"; mkdir -p "$st" "$dir"; local names=() spec n v
  for spec in "$@"; do n=${spec%%=*}; v=${spec#*=}; if [[ $v == @* ]]; then cp "${v#@}" "$st/$n"; else truncate -s "$v" "$st/$n"; fi; names+=("$n"); done
  ( cd "$st" && 7z a -t7z -mx1 -mmt=2 -bso0 -bsp0 "$dir/$base.7z" "${names[@]}" >/dev/null )
  rm -rf "$st"
}
stage1() { # dir -> S1 (PASS|REJECT|TIMEOUT), S1MSG
  local out="$WORK/cap.out" pid i
  "$BASH_BIN" "$SCRIPT" "${FAST[@]}" -d "$1" > "$out" 2>&1 < /dev/null & pid=$!
  S1=TIMEOUT
  for i in $(seq 1 900); do
    if grep -aq 'Processing:' "$out"; then S1=PASS; break; fi
    kill -0 "$pid" 2>/dev/null || { S1=REJECT; break; }
    sleep 0.2
  done
  if kill -0 "$pid" 2>/dev/null; then kill -TERM "$pid" 2>/dev/null; sleep 1.5; pkill -KILL -P "$pid" 2>/dev/null; kill -KILL "$pid" 2>/dev/null; fi
  wait "$pid" 2>/dev/null
  S1MSG=$(strip < "$out" | grep -aE 'Found an archive named|^Error|exceed' | head -1 | cut -c1-150)
  rm -rf "$1"/temporary-* "$1/PS2-Games"
}
capcase() { # label expect dir
  stage1 "$3"
  if [ "$S1" = "$2" ]; then ok "$1 -> $S1"; else bad "$1" "expected $2, got $S1 ${S1MSG:+($S1MSG)}"; fi
}
B="Cap Game (USA)"
ISO="$FIX/ref/Test Game (USA).iso"

echo "-- combined BIN size cap (847,249,408 B; sizes must be multiples of 2352)"
cap=847249408; lo=$(( cap / 2352 * 2352 )); hi=$(( lo + 2352 ))
printf 'FILE "%s.bin" BINARY\r\n  TRACK 01 MODE2/2352\r\n    INDEX 01 00:00:00\r\n' "$B" > "$WORK/cap.cue"
d="$WORK/run/cap_bin"; mkarc "$d" "$B" "$B.bin=$lo" "$B.cue=@$WORK/cap.cue"; capcase "BIN $lo B (largest sector-aligned size <= cap)" PASS "$d"
d="$WORK/run/cap_bin"; mkarc "$d" "$B" "$B.bin=$hi" "$B.cue=@$WORK/cap.cue"; capcase "BIN $hi B (one sector over the cap)" REJECT "$d"

echo "-- extras cap: .jxl + .pdf together <= 41,418,752 B (39.50 MiB)"
cap=41418752
d="$WORK/run/cap_aux"; mkarc "$d" "$B" "$B.iso=@$ISO" "$B.jxl=$((cap/2))" "$B.pdf=$((cap-cap/2))"; capcase "extras = $cap B (== cap)" PASS "$d"
d="$WORK/run/cap_aux"; mkarc "$d" "$B" "$B.iso=@$ISO" "$B.jxl=$((cap/2))" "$B.pdf=$((cap-cap/2+1))"; capcase "extras = $((cap+1)) B (cap + 1)" REJECT "$d"
echo "-- empty extras: a 0-byte .jxl or .pdf is refused, 1 byte is fine"
d="$WORK/run/cap_aux"; mkarc "$d" "$B" "$B.iso=@$ISO" "$B.jxl=0"; capcase "a 0-byte .jxl" REJECT "$d"; eq "  the reason names the empty file" yes "$(yes_if grep -q 'empty disc or extra file' <<<"$S1MSG")"
d="$WORK/run/cap_aux"; mkarc "$d" "$B" "$B.iso=@$ISO" "$B.pdf=0"; capcase "a 0-byte .pdf" REJECT "$d"
d="$WORK/run/cap_aux"; mkarc "$d" "$B" "$B.iso=@$ISO" "$B.jxl=1" "$B.pdf=1"; capcase "1-byte .jxl and .pdf" PASS "$d"

echo "-- file-count caps: 99 .jxl/.pdf extras, 99 BIN tracks, 200 files in total"
why() { eq "  the reason: $1" yes "$(yes_if grep -qF "$1" <<<"$S1MSG")"; }
# files <iso|bin count: 0 = one ISO> <jxl> <pdf> <txt> [jxl extension] [pdf extension]  -> specs
files() {
  local nb=$1 nj=$2 np=$3 nt=$4 je=${5:-jxl} pe=${6:-pdf} i; specs=()
  if [ "$nb" = 0 ]; then specs+=("$B.iso=@$ISO")
  else specs+=("$B.cue=@$WORK/cap.cue"); for ((i=1;i<=nb;i++)); do specs+=("$B (Track $(printf %02d $i)).bin=2352"); done; fi
  for ((i=0;i<nj;i++)); do specs+=("J $(printf %03d $i).$je=10"); done
  for ((i=0;i<np;i++)); do specs+=("P $(printf %03d $i).$pe=10"); done
  for ((i=0;i<nt;i++)); do specs+=("T $(printf %03d $i).txt=10"); done
}
row() { local label=$1 expect=$2; shift 2; files "$@"; d="$WORK/run/cap_n"; mkarc "$d" "$B" "${specs[@]}"; capcase "$label" "$expect" "$d"; }
row "99 extras (50 .jxl + 49 .pdf)" PASS 0 50 49 0
row "100 extras (50 .jxl + 50 .pdf)" REJECT 0 50 50 0;            why "more than 99 combined JXL/PDF extra files"
row "100 extras with .JXL/.Pdf names" REJECT 0 50 50 0 JXL Pdf;   why "more than 99 combined JXL/PDF extra files"
row "99 BIN tracks + .cue" PASS 99 0 0 0
row "100 BIN tracks + .cue" REJECT 100 0 0 0;                     why "more than 99 BIN tracks"
row "199 files (99 BIN + .cue + 99 .jxl)" PASS 99 99 0 0
row "200 files (the same + 1 .txt)" PASS 99 99 0 1
row "201 files (the same + 2 .txt)" REJECT 99 99 0 2;             why "more than 200 files"
row "200 files (ISO + 99 .jxl + 100 .txt)" PASS 0 99 0 100
row "201 files (ISO + 99 .jxl + 101 .txt)" REJECT 0 99 0 101;     why "more than 200 files"
run_cleanser --help; out_has "--help documents both count caps" "max 99 BIN tracks, max 99 combined JXL/PDF extras"

if [ "${WORK_ON_RAM:-0}" = 1 ] && [ "$FULL" = 1 ]; then skip "ISO size cap at the exact byte (8 GiB sparse ISOs)" "RAM-backed work directory: the accepted case would start writing GiB into RAM"
elif need_full "ISO size cap at the exact byte (8 GiB sparse ISOs)"; then
  echo "-- (full) ISO cap (8,547,991,552 B = 8,152 MiB, DVD-9)"
  cap=8547991552
  d="$WORK/run/cap_iso"; mkarc "$d" "$B" "$B.iso=$cap"; capcase "ISO $cap B (== cap)" PASS "$d"
  d="$WORK/run/cap_iso"; mkarc "$d" "$B" "$B.iso=$((cap+2048))"; capcase "ISO $((cap+2048)) B (cap + one sector)" REJECT "$d"
fi

echo "-- a full run at the file-count cap: Verification.txt is larger than the old 128 KiB limit and still fits the new 512 KiB limit"
long=$(printf 'n%.0s' $(seq 1 170)); L="$long (USA)"; st="$WORK/capfull"; d="$WORK/run/cap_full"; rm -rf "$st" "$d"; mkdir -p "$st" "$d"
for ((i=1;i<=99;i++)); do
  n=$(printf %02d $i)
  if [ $i = 1 ]; then cp "$FIX/refcd/Test CD Game (USA).bin" "$st/$L (Track $n).bin"; mode=MODE2/2352; else truncate -s 2352 "$st/$L (Track $n).bin"; mode=AUDIO; fi
  printf 'FILE "%s (Track %s).bin" BINARY\r\n  TRACK %s %s\r\n    INDEX 01 00:00:00\r\n' "$L" "$n" "$n" "$mode" >> "$st/$L.cue"
  head -c 1000 /dev/urandom > "$st/J $(printf %03d $i) $long.jxl"
done
echo notes > "$st/Notes.txt"
( cd "$st" && "$REAL_7Z" a -t7z -mx1 -spd -bso0 -bsp0 "$d/$L.7z" ./* > /dev/null ); rm -rf "$st"
run_cleanser "${FAST[@]}" -d "$d"; eq "99 BIN tracks, .cue, 99 .jxl and a .txt with long names: the run succeeds" 0 "$RC"
x="$WORK/vx.cap"; rm -rf "$x"; mkdir -p "$x"; "$REAL_7Z" x -y -spd -o"$x" "$d/PS2-Games/$L.7z" Verification.txt > /dev/null 2>&1; vs=$(stat -c %s "$x/Verification.txt" 2>/dev/null || echo 0)
eq "  Verification.txt is larger than the old 131,072-byte limit" yes "$(yes_if [ "$vs" -gt 131072 ])"
eq "  and within the new 524,288-byte limit" yes "$(yes_if [ "$vs" -le 524288 ])"
eq "  the output holds 200 files" 200 "$("$REAL_7Z" l -ba -slt -spd "$d/PS2-Games/$L.7z" 2>/dev/null | grep -c '^Path = ')"
eq "  all 99 tracks are listed" 99 "$(grep -aoE '\(Track [0-9]{2}\)\.bin' "$x/Verification.txt" | LC_ALL=C sort -u | wc -l)"
eq "  all 99 extras are listed" 99 "$(grep -aoE 'J [0-9]{3} n+\.jxl' "$x/Verification.txt" | LC_ALL=C sort -u | wc -l)"
