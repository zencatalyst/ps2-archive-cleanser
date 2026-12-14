#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# PS2-Games/ is created only after the launch prompt is confirmed, and a newly created empty one is removed again
# if the run fails or is interrupted. A directory that already existed is never removed.
D="$ROOT/tools/pty_drive.py"
CNT=$WORK/cnt
there() { [ -e "$1" ] && echo yes || echo no; }
fail1() { # dir  -> run with the first 7z add pass failing
  echo 0 > "$CNT"; PATH="$SHIMS/7z-fail:$PATH" SHIM_CNT=$CNT FAIL_PASS=1 run_cleanser "${FAST[@]}" -d "$1"
}

echo "-- creation is deferred"
d=$(newdir gd1 "$FIX"/iso/*.7z); b=$(snapall "$d")
python3 "$D" --script "$SCRIPT" --dir "$d" --timeout 60 --answer 'launch the task=n' > /dev/null 2>&1
eq "interactive: 'y' to creating PS2-Games, then 'n' at launch -> no PS2-Games directory" "$b" "$(snapall "$d")"
d=$(newdir gd2 "$FIX"/iso/*.7z); touch -d '2010-01-01 00:00:00 UTC' "$d/Test Game (USA).7z"; b=$(snapall "$d")
run_cleanser "${FAST[@]}" -d "$d"
eq "-y -t first with a pre-2014 archive: exit 1" 1 "$RC"; eq "  ... and no PS2-Games directory is created" "$b" "$(snapall "$d")"
d=$(newdir gd3 "$FIX"/iso/*.7z); run_cleanser "${FAST[@]}" -d "$d"
eq "-y success: PS2-Games is created and holds the result" yes "$(there "$d/PS2-Games/Test Game (USA).7z")"
l1=$(strip < "$OUT" | grep -n 'Starting batch operation' | head -1 | cut -d: -f1); l2=$(strip < "$OUT" | grep -n 'Created directory: ".*PS2-Games"' | head -1 | cut -d: -f1)
if [ -n "$l1" ] && [ -n "$l2" ] && [ "$l1" -lt "$l2" ]; then ok "-y: the directory is created after 'Starting batch operation'"; else bad "-y: creation happens after the batch starts" "batch=$l1 created=$l2"; fi
OUT=$WORK/gd3.out; run_cleanser "${FAST[@]}" -d "$d" > /dev/null 2>&1

echo "-- an empty PS2-Games created by this run disappears again on failure"
d=$(newdir gd4 "$FIX"/iso/*.7z); b=$(snapfiles "$d"); fail1 "$d"
eq "failed first game: exit 1" 1 "$RC"; eq "  ... the newly created empty PS2-Games is removed" no "$(there "$d/PS2-Games")"; eq "  ... the original archive is untouched" "$b" "$(snapfiles "$d")"
d=$(newdir gd5 "$FIX"/iso/*.7z); mkdir "$d/PS2-Games"; fail1 "$d"
eq "pre-existing EMPTY PS2-Games is kept on failure" yes "$(there "$d/PS2-Games")"
d=$(newdir gd6 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; echo keep > "$d/PS2-Games/other.txt"; fail1 "$d"
eq "pre-existing non-empty PS2-Games keeps its contents on failure" yes "$(there "$d/PS2-Games/other.txt")"

echo "-- interruption"
for sig in INT TERM; do
  d=$(newdir "gd7$sig" "$FIX"/iso/*.7z)
  python3 "$ROOT/tools/sigrun.py" --script "$SCRIPT" --dir "$d" --wait cnt:1 --signal $sig --shim "$SHIMS/7z-fail" --env BLOCK_PASS=1 --env "SHIM_CNT=$CNT" > "$WORK/sig.txt" 2>&1 || bad "SIG$sig during the first pass: clean exit" "$(cat "$WORK/sig.txt")"
  eq "SIG$sig during the first pass: the newly created empty PS2-Games is removed" no "$(there "$d/PS2-Games")"
  d=$(newdir "gd8$sig" "$FIX"/iso/*.7z); mkdir "$d/PS2-Games"
  python3 "$ROOT/tools/sigrun.py" --script "$SCRIPT" --dir "$d" --wait cnt:1 --signal $sig --shim "$SHIMS/7z-fail" --env BLOCK_PASS=1 --env "SHIM_CNT=$CNT" > "$WORK/sig.txt" 2>&1 || bad "SIG$sig (pre-existing PS2-Games): clean exit" "$(cat "$WORK/sig.txt")"
  eq "SIG$sig during the first pass: a pre-existing PS2-Games is kept" yes "$(there "$d/PS2-Games")"
done

echo "-- PS2-Games is a regular file"
d=$(newdir gd9 "$FIX"/iso/*.7z); echo file > "$d/PS2-Games"; b=$(snapall "$d"); run_cleanser "${FAST[@]}" -d "$d"
eq "exit 1" 1 "$RC"; out_has "clear message" "Output path .* already exists and is not a directory"; eq "nothing is modified (fail-fast)" "$b" "$(snapall "$d")"

echo "-- read-only target directory (needs a private mount namespace)"
if [ "$FAKE_OK" = 1 ]; then
  d=$(newdir gd10 "$FIX"/iso/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; b=$(snapall "$d"); OUT="$WORK/ro.out"
  # shellcheck disable=SC2086
  unshare $UNSHARE_OPTS "$BASH_BIN" -c 'mount --bind "$1" "$1" && mount -o remount,ro,bind "$1" && exec timeout 60 "$2" "$3" "${@:4}"' x "$d" "$BASH_BIN" "$SCRIPT" "${FAST[@]}" -d "$d" > "$OUT" 2>&1 < /dev/null; RC=$?
  eq "a read-only target directory is rejected up front: exit 1" 1 "$RC"
  out_has "  ... with a clear message" "is not readable and writable"
  eq "  ... and nothing is modified" "$b" "$(snapall "$d")"
else skip "read-only target directory" "cannot create a private mount namespace here"; fi
