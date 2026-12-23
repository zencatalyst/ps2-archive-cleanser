#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
LOG=$WORK/7z-calls.log
blocks_of() { 7z l -slt -sccUTF-8 -- "$1" | awk '/^----------/{h=1;next} h&&/^Path = /{p=substr($0,8)} h&&/^Block = /{print p "\t" substr($0,9)}'; }
block_of()  { blocks_of "$1" | awk -F'\t' -v n="$2" '$1==n{print $2}'; }
method_of() { 7z l -slt -sccUTF-8 -- "$1" | awk -v n="$2" '/^----------/{h=1;next} h&&/^Path = /{p=substr($0,8)} h&&p==n&&/^Method = /{print substr($0,10); exit}'; }

echo "-- Step 8 block order (manifest -> extras -> game) and archive structure"
layout() { # label fixture-dir game-file expected-passes extras(yes|no) reference-dir
  local label=$1 src=$2 game=$3 nb=$4 extras=$5 ref=$6
  local d; d=$(newdir "s8_$label" "$FIX/$src"/*.7z); : > "$LOG"
  PATH="$SHIMS/7z-log:$PATH" SHIM_LOG=$LOG run_cleanser "${FAST[@]}" -d "$d"
  eq "$label: run succeeds" 0 "$RC"
  local arc; arc=$(ls "$d"/PS2-Games/*.7z 2>/dev/null | head -1)
  [ -n "$arc" ] || { bad "$label: output archive exists"; return; }
  local calls first last second; calls=$(grep -a '^a ' "$LOG"); first=$(printf '%s\n' "$calls" | head -1); last=$(printf '%s\n' "$calls" | tail -1); second=$(printf '%s\n' "$calls" | sed -n 2p)
  eq "$label: number of 7z add passes" "$nb" "$(printf '%s\n' "$calls" | wc -l)"
  eq "$label: first pass writes Verification.txt" yes "$(yes_if has "$first" Verification.txt)"
  eq "$label: first pass does not touch the game" no "$(yes_if has "$first" "$game")"
  eq "$label: last pass adds the game" yes "$(yes_if has "$last" "$game")"
  eq "$label: last pass uses -ms=8g" yes "$(yes_if has "$last" -ms=8g)"
  eq "$label: -ms=8g appears on exactly one pass" 1 "$(printf '%s\n' "$calls" | grep -c -e '-ms=8g')"
  # v2.5.9: -mmc=256 (more match-finder cycles) on every pass; -snh is gone (it does nothing for 7z), -snl (symlinks stay links) is kept
  eq "$label: every pass uses -m0=LZMA2 -mmf=bt4 (pinned) -mx9 -md=512m -mfb=256 -mmc=256 -mqs=on" "$nb" "$(printf '%s\n' "$calls" | awk '/ -m0=LZMA2 / && / -mmf=bt4 / && / -mx9 / && / -md=512m / && / -mfb=256 / && / -mmc=256 / && / -mqs=on /' | wc -l | tr -d ' ')"
  eq "$label: every pass keeps -snl" "$nb" "$(printf '%s\n' "$calls" | grep -c -e ' -snl ')"
  eq "$label: no pass uses -snh" 0 "$(printf '%s\n' "$calls" | grep -c -e '-snh')"
  out_has "$label: the Step 8 status line lists the same settings" '^8\. Recompressing with ultra-settings \(-m0=LZMA2, -mmf=bt4, -mmt=[0-9]+, -mx=9, -md=512m, -mfb=256, -mmc=256, -ms=8g, -mqs=on\)\.\.\.$'
  [ "$extras" = yes ] && eq "$label: the middle pass adds the extras" yes "$(yes_if has "$second" .jxl)"
  eq "$label: archive has $nb independent blocks" "$nb" "$(7z l -slt -- "$arc" | awk -F' = ' '/^Blocks = /{print $2; exit}')"
  eq "$label: Verification.txt is in block 0" 0 "$(block_of "$arc" Verification.txt)"
  eq "$label: the game is in the last block" $((nb-1)) "$(block_of "$arc" "$game")"
  [ "$extras" = yes ] && eq "$label: the extras are in block 1" 1 "$(block_of "$arc" "Aux Game (USA).jxl")"
  check "$label: 7z t passes on the result" 7z t -- "$arc"
  local x="$WORK/x_$label"; rm -rf "$x"; mkdir -p "$x"
  7z x -y -o"$x" -- "$arc" "$game" >/dev/null 2>&1
  eq "$label: game-only extraction is bit-identical to the original" "$(rhash --sha1 --simple "$FIX/$ref/$game" | cut -c1-40)" "$(rhash --sha1 --simple "$x/$game" 2>/dev/null | cut -c1-40)"
}
layout iso iso "Test Game (USA).iso" 2 no ref
layout cd  cd  "Test CD Game (USA).bin" 2 no refcd
layout aux aux "Aux Game (USA).iso" 3 yes refaux

echo "-- Step 9 compression-method check reads the game's block, not the manifest's block 0"
prog=$(awk '/final_method=\$\(7z l /{f=1;next} f&&/^    '\'')$/{exit} f{print}' "$SCRIPT")
if [ -z "$prog" ]; then bad "the Step 9 awk filter could be located in the script"; else
  arc=$(ls "$WORK"/run/s8_aux/PS2-Games/*.7z | head -1)
  got=$(7z l -slt -sccUTF-8 -- "$arc" | awk "$prog")
  eq "small game: reported method is the game's own ($(method_of "$arc" 'Aux Game (USA).iso'))" "$(method_of "$arc" 'Aux Game (USA).iso')" "$got"
  naive=$(7z l -slt -sccUTF-8 -- "$arc" | awk '/^----------/{h=1;next} h&&/^Method = /{print substr($0,10); exit}')
  if [ "$naive" != "$got" ]; then ok "control: a naive 'first Method line' read would have been wrong ($naive)"; else bad "control: naive read differs from the game's method"; fi
  if need_full "Step 9 reports LZMA2:29 for a 420 MiB game (manifest block first)"; then
    w="$WORK/s9"; rm -rf "$w"; mkdir -p "$w"; cd "$w" || exit 1
    truncate -s 420M "Z Game (USA).iso"; echo manifest > Verification.txt; head -c 40000 /dev/urandom > Z.jxl
    O="-t7z -m0=LZMA2 -mmt=2 -mx1 -md=512m -bso0 -bsp0 -snl"
    7z a $O -- z.7z Verification.txt >/dev/null; 7z a $O -- z.7z Z.jxl >/dev/null; 7z a $O -ms=8g -- z.7z "Z Game (USA).iso" >/dev/null
    eq "420 MiB game: final method is LZMA2:29" "LZMA2:29" "$(7z l -slt -sccUTF-8 -- z.7z | awk "$prog")"
    eq "420 MiB game: block 0 (manifest) has a different, small dictionary" "no" "$(yes_if has "$(method_of z.7z Verification.txt)" LZMA2:29)"
    cd "$ROOT" || exit 1; rm -rf "$w"
  fi
fi

echo "-- a failing 7z in any pass: exit 1, originals untouched, no .tmp or staging left"
CNT=$WORK/cnt
failpass() { # fixture-dir pass-number
  local d; d=$(newdir "fail_$1_$2" "$FIX/$1"/*.7z); local before; before=$(snapfiles "$d"); echo 0 > "$CNT"
  PATH="$SHIMS/7z-fail:$PATH" SHIM_CNT=$CNT FAIL_PASS=$2 run_cleanser "${FAST[@]}" -d "$d"
  if [ "$RC" = 1 ] && [ "$before" = "$(snapfiles "$d")" ] && [ -z "$(leftovers "$d")" ]; then ok "$1: failing pass $2 -> rc 1, files untouched, nothing left behind"
  else bad "$1: failing pass $2" "rc=$RC untouched=$([ "$before" = "$(snapfiles "$d")" ] && echo yes || echo NO) leftovers=[$(leftovers "$d" | tr '\n' ' ')]"; fi
}
failpass aux 1; failpass aux 2; failpass aux 3; failpass iso 1; failpass iso 2

echo "-- SIGINT / SIGTERM at each compression pass: exit 130, clean tree, no live 7z"
for sig in INT TERM; do for p in 1 2 3; do
  d=$(newdir "sig_$sig$p" "$FIX"/aux/*.7z)
  if python3 "$ROOT/tools/sigrun.py" --script "$SCRIPT" --dir "$d" --wait "cnt:$p" --signal $sig --shim "$SHIMS/7z-fail" --env "BLOCK_PASS=$p" --env "SHIM_CNT=$CNT" > "$WORK/sig.txt" 2>&1; then ok "SIG$sig during pass $p"; else bad "SIG$sig during pass $p" "$(cat "$WORK/sig.txt")"; fi
done; done

echo "-- the elapsed timers: Step 3 (extraction) and Step 8 each have their own; Step 8 has one timer across all its passes"
# a slow extraction makes the Step 3 timer show several seconds, so it is ahead of the first Step 8 line (this made the full-mode check flaky)
mkdir -p "$WORK/slowx"
# the single quotes are intended: the generated shell script has to see $1 itself
# shellcheck disable=SC2016
{ echo '#!/bin/sh'; echo '[ "$1" = x ] && sleep 2.5'; echo "exec \"$REAL_7Z\" \"\$@\""; } > "$WORK/slowx/7z"
chmod +x "$WORK/slowx/7z"
d=$(newdir s8_slow "$FIX"/aux/*.7z); PATH="$WORK/slowx:$PATH" run_cleanser "${FAST[@]}" -d "$d"
eq "slow extraction: run succeeds" 0 "$RC"
progress_lines "$OUT" > "$WORK/prog2.txt"
eq "  the Step 3 timer reached at least 2 s" yes "$(yes_if [ "$(grep -a -v 'Pass' "$WORK/prog2.txt" | sed -E 's/.*Elapsed time: ([0-9]+)m ([0-9]+)s.*/\1 \2/' | awk '{t=$1*60+$2; if (t>m) m=t} END{print m+0}')" -ge 2 ])"
eq "  the Step 8 timer still never decreases" 0 "$(grep -a 'Pass' "$WORK/prog2.txt" | sed -E 's/.*Elapsed time: ([0-9]+)m ([0-9]+)s.*/\1 \2/' | awk '{t=$1*60+$2; if (NR>1 && t<p) b++; p=t} END{print b+0}')"
eq "  and its passes are labelled in order" "manifest extras game" "$(grep -aoE 'Pass [0-9]/3: [a-z]+' "$WORK/prog2.txt" | awk '{print $3}' | uniq | tr '\n' ' ' | sed 's/ $//')"

if need_full "slow Step 8 checks (progress, real game-pass signals, Step 3 signals, write amplification)"; then
  echo "-- (full) 3-pass run on a 120 MiB game: progress display"
  d=$(newdir s8_big "$FIX"/bigaux/*.7z); : > "$LOG"
  PATH="$SHIMS/7z-log:$PATH" SHIM_LOG=$LOG TMO=280 run_cleanser "${FAST[@]}" -d "$d"
  eq "big game: run succeeds" 0 "$RC"
  progress_lines "$OUT" > "$WORK/prog.txt"
  eq "progress never decreases" 0 "$(grep -a 'Pass' "$WORK/prog.txt" | sed -E 's/.*Progress: *([0-9]+)%.*/\1/' | awk 'NR>1 && $1<p {b++} {p=$1} END{print b+0}')"
  # only the Step 8 lines ('Pass'): Step 3 (extraction) prints "Progress" lines with a timer of its own that starts again at 0
  eq "Step 8 elapsed time never decreases (one timer across all passes)" 0 "$(grep -a 'Pass' "$WORK/prog.txt" | sed -E 's/.*Elapsed time: ([0-9]+)m ([0-9]+)s.*/\1 \2/' | awk '{t=$1*60+$2; if (NR>1 && t<p) b++; p=t} END{print b+0}')"
  eq "passes are labelled in order manifest, extras, game" "manifest extras game" "$(grep -aoE 'Pass [0-9]/3: [a-z]+' "$WORK/prog.txt" | awk '{print $3}' | uniq | tr '\n' ' ' | sed 's/ $//')"
  # the script prints only while 7z is running, so the last value is whatever the last 1 s poll saw: it need not be near 100
  last=$(grep -a 'Pass' "$WORK/prog.txt" | tail -1 | sed -E 's/.*Progress: *([0-9]+)%.*/\1/')
  eq "last displayed percentage is above 0 and at most 100" yes "$(awk -v v="$last" 'BEGIN{print (v ~ /^[0-9]+$/ && v+0 > 0 && v+0 <= 100) ? "yes" : "no, it was [" v "]"}')"
  out_lacks "no shell arithmetic/octal errors" "octal|syntax error|unbound variable"
  echo "-- (full) signals during the real game pass (a real .7z.tmp exists)"
  for sig in INT TERM; do
    d=$(newdir "sigbig_$sig" "$FIX"/bigaux/*.7z)
    if python3 "$ROOT/tools/sigrun.py" --script "$SCRIPT" --dir "$d" --wait "log:-ms=8g" --delay 6 --signal $sig --shim "$SHIMS/7z-log" --env "SHIM_LOG=$LOG" > "$WORK/sig.txt" 2>&1; then ok "SIG$sig during the real game pass"; else bad "SIG$sig during the real game pass" "$(cat "$WORK/sig.txt")"; fi
  done
  echo "-- (full) signals during Step 3 (extraction, hashing)"
  for sig in INT TERM; do for m in "3. Extracting" "Computing hash values"; do
    d=$(newdir "sig3_$sig" "$FIX"/big/*.7z)
    if python3 "$ROOT/tools/sigrun.py" --script "$SCRIPT" --dir "$d" --wait "marker:$m" --delay 0.4 --signal $sig > "$WORK/sig.txt" 2>&1; then ok "SIG$sig during '$m'"; else bad "SIG$sig during '$m'" "$(cat "$WORK/sig.txt")"; fi
  done; done
  echo "-- (full) why the order matters: bytes written by 7z when appending a small file to a big block"
  res=$(python3 "$ROOT/tools/wamp.py" "$WORK/wamp" 200); st=$?
  if [ $st -eq 0 ]; then
    read -r old new blk <<< "$res"
    eq "old order (game first) writes about 2x the block" yes "$(yes_if awk -v o="$old" -v b="$blk" 'BEGIN{exit !(o>1.8*b)}')"
    eq "new order (game last) writes about 1x the block"  yes "$(yes_if awk -v n="$new" -v b="$blk" 'BEGIN{exit !(n<1.2*b)}')"
  else skip "write amplification premise" "/proc/<pid>/io is not readable here"; fi
fi
