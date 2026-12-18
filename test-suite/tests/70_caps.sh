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

echo "-- extras cap: .jxl + .pdf together <= 41,811,968 B"
cap=41811968
d="$WORK/run/cap_aux"; mkarc "$d" "$B" "$B.iso=@$ISO" "$B.jxl=$((cap/2))" "$B.pdf=$((cap-cap/2))"; capcase "extras = $cap B (== cap)" PASS "$d"
d="$WORK/run/cap_aux"; mkarc "$d" "$B" "$B.iso=@$ISO" "$B.jxl=$((cap/2))" "$B.pdf=$((cap-cap/2+1))"; capcase "extras = $((cap+1)) B (cap + 1)" REJECT "$d"

echo "-- file-count caps: at most 99 non-.txt files and 100 files in total"
many() { local n=$1 t=$2 i; specs=("$B.iso=@$ISO"); for ((i=0;i<n;i++)); do specs+=("$B $(printf %03d $i).jxl=10"); done; for ((i=0;i<t;i++)); do specs+=("$B $(printf %03d $i).txt=10"); done; }
many 98 0; d="$WORK/run/cap_n"; mkarc "$d" "$B" "${specs[@]}"; capcase "1 iso + 98 jxl = 99 non-.txt files" PASS "$d"
many 99 0; d="$WORK/run/cap_n"; mkarc "$d" "$B" "${specs[@]}"; capcase "1 iso + 99 jxl = 100 non-.txt files" REJECT "$d"
many 98 1; d="$WORK/run/cap_n"; mkarc "$d" "$B" "${specs[@]}"; capcase "100 files in total (99 + 1 .txt)" PASS "$d"
many 98 2; d="$WORK/run/cap_n"; mkarc "$d" "$B" "${specs[@]}"; capcase "101 files in total" REJECT "$d"

if [ "${WORK_ON_RAM:-0}" = 1 ] && [ "$FULL" = 1 ]; then skip "ISO size cap at the exact byte (8 GiB sparse ISOs)" "RAM-backed work directory: the accepted case would start writing GiB into RAM"
elif need_full "ISO size cap at the exact byte (8 GiB sparse ISOs)"; then
  echo "-- (full) ISO cap (8,547,991,552 B = 8,152 MiB, DVD-9)"
  cap=8547991552
  d="$WORK/run/cap_iso"; mkarc "$d" "$B" "$B.iso=$cap"; capcase "ISO $cap B (== cap)" PASS "$d"
  d="$WORK/run/cap_iso"; mkarc "$d" "$B" "$B.iso=$((cap+2048))"; capcase "ISO $((cap+2048)) B (cap + one sector)" REJECT "$d"
fi
