#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# v2.5.1: error reasons from 7-Zip, fail-fast on encrypted archives (-p), live progress of "7z t", the private temp
# directory for 7-Zip's progress logs, and the Verification.txt layout.
export PATH="$SHIMS/nproc-gnu:$PATH" TRUE_CPUS=8
D="$ROOT/tools/pty_drive.py"
FL=(-y -t first --force-with-risks --no-redump-verification --no-output-archives-test)
# pty: an interactive password prompt would block here, exactly as on a real terminal
pty() { local d=$1 o=$2; shift 2; python3 "$D" --script "$SCRIPT" --dir "$d" --timeout 40 --out "$o" -- "$@" > "$o.prompts" 2>&1; PRC=$?; }

echo "-- encrypted archives fail fast (no password prompt, no hang)"
d=$(newdir en1 "$FIX"/enchdr/*.7z); b=$(snapctime "$d"); pty "$d" "$WORK/en1.out" "${FL[@]}" --validate-only
eq "header-encrypted archive: exit 1 (not a hang)" 1 "$PRC"; OUT=$WORK/en1.out
out_has "  Stage 1 names the possibilities" 'could not be read \(corrupt, encrypted, or invalid \.7z archive\)'; eq "  nothing is modified" "$b" "$(snapctime "$d")"
# v2.5.6: Stage 1 reads the "Encrypted" field of every entry (7z l -slt) and rejects such an archive before anything else happens
# (the input test, Step 3 and any extraction are never reached). Header-encrypted archives cannot be listed and keep the message above.
ENC_MSG='Found an archive named "Test Game \(USA\)\.7z" that contains encrypted files \(encrypted archives are not supported\)\.'
ENC_HINT='Please decrypt or re-create "Test Game \(USA\)\.7z" without a password before relaunching this script\.'
d=$(newdir en2 "$FIX"/encdata/*.7z); b=$(snapctime "$d"); pty "$d" "$WORK/en2.out" "${FL[@]}" --validate-only --input-archives-test
eq "data-encrypted archive, input test: exit 1 (not a hang)" 1 "$PRC"; OUT=$WORK/en2.out
out_has "  Stage 1 rejects it as encrypted" "$ENC_MSG"
out_has "  and says what to do" "$ENC_HINT"
out_has "  and aborts" '^Aborting the process$'
out_lacks "  the input test is never reached" 'Testing input archives'
eq "  nothing is modified" "$b" "$(snapctime "$d")"
d=$(newdir en3 "$FIX"/encdata/*.7z); b=$(snapfiles "$d"); pty "$d" "$WORK/en3.out" "${FL[@]}"
eq "data-encrypted archive, real run: rejected in Stage 1: exit 1" 1 "$PRC"; OUT=$WORK/en3.out
out_has "  with the same message" "$ENC_MSG"
out_has "  and the same hint" "$ENC_HINT"
out_lacks "  Step 3 and the batch are never reached" 'Extraction failed|Starting batch operation'
eq "  the original is untouched and no PS2-Games, staging or Skipped directory is left" "$b" "$(snapfiles "$d")"
eq "  no directory left" "0" "$(find "$d" -mindepth 1 -type d | wc -l | tr -d ' ')"
# an archive in which only ONE extra file is encrypted (the game itself is not) is rejected too
d=$(newdir en4 "$FIX"/iso/*.7z); printf 'extra\n' > "$WORK/en4-extra.txt"
7z a -pSECRET -mhe=off -bd -y "$d/Test Game (USA).7z" "$WORK/en4-extra.txt" > /dev/null 2>&1
n_enc=$(7z l -slt -p "$d/Test Game (USA).7z" 2>/dev/null | grep -ac '^Encrypted = +'); n_plain=$(7z l -slt -p "$d/Test Game (USA).7z" 2>/dev/null | grep -ac '^Encrypted = -')
if [ "$n_enc" -ge 1 ] && [ "$n_plain" -ge 1 ]; then
  b=$(snapctime "$d"); pty "$d" "$WORK/en4.out" "${FL[@]}" --validate-only
  eq "archive with one encrypted extra file ($n_enc encrypted, $n_plain plain entries): exit 1" 1 "$PRC"; OUT=$WORK/en4.out
  out_has "  Stage 1 rejects it as encrypted" "$ENC_MSG"; eq "  nothing is modified" "$b" "$(snapctime "$d")"
else skip "archive with one encrypted extra file" "this 7-Zip encrypted every entry or none ($n_enc encrypted, $n_plain plain)"; fi
# a plain archive next to an encrypted one: the whole run is refused, naming the encrypted archive
d=$(newdir en5 "$FIX"/iso/*.7z); cp "$FIX"/encdata/*.7z "$d/Encrypted Game (USA).7z"
b=$(snapctime "$d"); run_cleanser "${FL[@]}" --validate-only -d "$d"
eq "a plain and an encrypted archive together: exit 1" 1 "$RC"; out_has "  the encrypted one is named" 'Found an archive named "Encrypted Game \(USA\)\.7z" that contains encrypted files'; eq "  nothing is modified" "$b" "$(snapctime "$d")"

echo "-- real 7-Zip error reasons for damaged data"
d=$(newdir er1 "$FIX/bad/Test Game (USA).7z"); run_cleanser "${FL[@]}" --validate-only --input-archives-test -d "$d"
eq "input test: exit 1" 1 "$RC"; out_has "  inline reason" '-> FAILED in [0-9]+m [0-9]+s: "Test Game \(USA\)\.7z" \(CRC Failed'; out_has "  reason in the final list" '^   - "Test Game \(USA\)\.7z" \(CRC Failed'
d=$(newdir er2 "$FIX/bad/Test Game (USA).7z"); b=$(snapfiles "$d"); run_cleanser "${FL[@]}" -d "$d"
eq "Step 3 on damaged data: exit 1" 1 "$RC"; out_has "  the reason is in the error line" '-> ERROR: Extraction failed for "Test Game \(USA\)\.7z" \(CRC Failed'; eq "  the original is untouched" "$b" "$(snapfiles "$d")"
echo "-- generic fallbacks when 7-Zip gives no reason (a 7z that fails silently)"
d=$(newdir er3 "$FIX"/iso/*.7z); PATH="$SHIMS/7z-tfail:$PATH" run_cleanser "${FL[@]}" --validate-only --input-archives-test -d "$d"
eq "input test, silent failure: exit 1" 1 "$RC"; out_has "  falls back to '7z t reported errors'" '-> FAILED in [0-9]+m [0-9]+s: "Test Game \(USA\)\.7z" \(7z t reported errors\)'
d=$(newdir er4 "$FIX"/iso/*.7z); PATH="$SHIMS/7z-tfail:$PATH" run_cleanser -y -t first --force-with-risks --no-redump-verification -d "$d"
eq "Step 9, silent failure: exit 1" 1 "$RC"; out_has "  message without a reason" '-> ERROR: Output archive test failed for "Test Game \(USA\)\.7z"!'

echo "-- live progress of 7z t, and 7-Zip is always called with -p on input archives"
d=$(newdir pg1 "$FIX"/iso/*.7z); PATH="$SHIMS/7z-slowt:$PATH" SHIM_T_SLEEP=3 TMO=60 run_cleanser "${FL[@]}" --validate-only --input-archives-test -d "$d"
eq "slow 7z t: the run completes" 0 "$RC"; out_has "  a progress line with percentage and elapsed time is shown" 'Progress: +[0-9]+% \| Elapsed time: [0-9]{2}m [0-9]{2}s'
LOG=$WORK/dg-7z.log; d=$(newdir pg2 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); : > "$LOG"
PATH="$SHIMS/7z-log:$PATH" SHIM_LOG=$LOG run_cleanser -y -t first --force-with-risks --no-redump-verification --no-output-archives-test --input-archives-test -d "$d"
eq "full run with the input test: exit 0" 0 "$RC"
# calls on .7z archives that are inputs (the output archive in temporary-processed-archives and the extracted .iso files are not)
n_in=$(grep -aE '^(l|t|x) .*\.7z$' "$LOG" | grep -av 'temporary-processed-archives' | grep -ac .); n_p=$(grep -aE '^(l|t|x) .*\.7z$' "$LOG" | grep -av 'temporary-processed-archives' | grep -ac -e ' -p ')
eq "every 7z l/t/x call on an input archive carries -p ($n_in calls)" "$n_in" "$n_p"
if [ "$n_in" -ge 6 ]; then ok "  the audit covers Stage 1, method scan, CRC lookup, input test and extraction ($n_in calls)"; else bad "too few input calls were logged" "$n_in"; fi

echo "-- the private temporary directory for 7-Zip's progress logs"
TMPD=$WORK/mytmp
d=$(newdir tp1 "$FIX"/iso/*.7z); rm -rf "$TMPD"; mkdir -p "$TMPD"; b=$(snapctime "$TMPD")
TMPDIR=$TMPD run_cleanser "${FL[@]}" --validate-only -d "$d"
eq "--validate-only without the input test never touches TMPDIR (mtime and ctime)" "$b" "$(snapctime "$TMPD")"
for sig in INT TERM; do
  d=$(newdir "tp_$sig" "$FIX"/iso/*.7z "$FIX"/iso2/*.7z)
  if python3 "$ROOT/tools/tmpcheck.py" --script "$SCRIPT" --dir "$d" --tmp "$TMPD" --signal $sig --wait-log test_progress.log --shim "$SHIMS/7z-slowt" --arg=--validate-only --arg=--input-archives-test > "$WORK/tc.txt" 2>&1; then ok "SIG$sig during the input test: private dir is 0700, owned by you, and removed"; else bad "SIG$sig during the input test" "$(cat "$WORK/tc.txt")"; fi
done
CNT=$WORK/cnt
d=$(newdir tp3 "$FIX"/iso/*.7z)
if python3 "$ROOT/tools/tmpcheck.py" --script "$SCRIPT" --dir "$d" --tmp "$TMPD" --signal INT --wait-log compress_progress.log --shim "$SHIMS/7z-fail" --env BLOCK_PASS=1 --env "SHIM_CNT=$CNT" --absent 'temporary-extracted-archives/*/.*progress.log' --absent 'temporary-processed-archives/.*progress.log' > "$WORK/tc.txt" 2>&1; then ok "compression: the progress log is in the private directory, not in the staging area, and is removed"; else bad "compression progress log location/cleanup" "$(cat "$WORK/tc.txt")"; fi
rm -rf "$TMPD"; mkdir -p "$TMPD"; d=$(newdir tp4 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); TMPDIR=$TMPD run_cleanser "${FL[@]}" --input-archives-test -d "$d"
eq "successful run (input test + extraction + compression): exit 0" 0 "$RC"; eq "  nothing is left in TMPDIR" 0 "$(find "$TMPD" -mindepth 1 | wc -l | tr -d ' ')"
rm -rf "$TMPD"; mkdir -p "$TMPD"; d=$(newdir tp5 "$FIX/bad/Test Game (USA).7z"); TMPDIR=$TMPD run_cleanser "${FL[@]}" --input-archives-test -d "$d"
eq "failing input test: nothing is left in TMPDIR" 0 "$(find "$TMPD" -mindepth 1 | wc -l | tr -d ' ')"
rm -rf "$TMPD"; mkdir -p "$TMPD"; d=$(newdir tp6 "$FIX/bad/Test Game (USA).7z"); TMPDIR=$TMPD run_cleanser "${FL[@]}" -d "$d"
eq "failing extraction: nothing is left in TMPDIR" 0 "$(find "$TMPD" -mindepth 1 | wc -l | tr -d ' ')"

echo "-- Verification.txt layout"
d=$(newdir vt1 "$FIX"/iso/*.7z "$FIX"/cd/*.7z); run_cleanser "${FL[@]}" -d "$d"
m1=$(7z x -so -- "$d/PS2-Games/Test Game (USA).7z" Verification.txt 2>/dev/null); m2=$(7z x -so -- "$d/PS2-Games/Test CD Game (USA).7z" Verification.txt 2>/dev/null)
eq "the archive name line is quoted" yes "$(yes_if has "$m1" 'Archive: "Test Game (USA).7z"')"
eq "a single-file game has one numbered, quoted heading" 1 "$(printf '%s\n' "$m1" | grep -cE '^[0-9]+\. ".*"$')"; eq "  numbered from 1" yes "$(yes_if has "$m1" '1. "Test Game (USA).iso"')"
eq "BIN/CUE: headings are numbered 1 and 2 in order" "1. \"Test CD Game (USA).bin\"|2. \"Test CD Game (USA).cue\"" "$(printf '%s\n' "$m2" | grep -E '^[0-9]+\. ".*"$' | paste -sd'|')"

echo "-- an unusable TMPDIR is rejected up front, before anything is touched"
tmpcase() { # label tmpdir-value expected-rc args...
  local label=$1 tv=$2 exp=$3; shift 3
  local d; d=$(mkdup_tmp "tz_$label"); local b; b=$(snapctime "$d")
  TMPDIR=$tv TMO=60 run_cleanser "$@" -d "$d"
  eq "$label: exit status $exp" "$exp" "$RC"
  if [ "$exp" = 1 ]; then out_has "  clear error line on stdout" '^Error: Temporary (directory|path) '; fi
  eq "  nothing is modified (no duplicate moved, nothing created)" "$b" "$(snapctime "$d")"
  eq "  stderr is empty" 0 "$("$BASH_BIN" -c 'TMPDIR=$1 timeout 60 bash "$2" "${@:4}" -d "$3" 2>&1 >/dev/null < /dev/null | wc -c' x "$tv" "$SCRIPT" "$d" "$@" | tr -d ' ')"
}
mkdup_tmp() { local d; d=$(newdir "$1" "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; printf '%s' "$d"; }
echo plain > "$WORK/tmp_is_a_file"; ln -sfn "$WORK/does-not-exist" "$WORK/tmp_dangling"
tmpcase nonexistent /nonexistent_ps2ct 1 "${FL[@]}"
tmpcase regular-file "$WORK/tmp_is_a_file" 1 "${FL[@]}"
tmpcase dangling-symlink "$WORK/tmp_dangling" 1 "${FL[@]}"
tmpcase validate-input /nonexistent_ps2ct 1 "${FL[@]}" --validate-only --input-archives-test
OUT=$OUT; out_lacks "  validate-only + input test: the first archive is not announced" 'Testing input archive \['
tmpcase validate-only-ok /nonexistent_ps2ct 0 "${FL[@]}" --validate-only
mkdir -p "$WORK/tmp_slash"; d=$(newdir tz_slash "$FIX"/iso/*.7z); TMPDIR="$WORK/tmp_slash/" run_cleanser "${FL[@]}" --validate-only --input-archives-test -d "$d"
eq "TMPDIR with a trailing slash works" 0 "$RC"; eq "  and nothing is left in it" 0 "$(find "$WORK/tmp_slash" -mindepth 1 | wc -l | tr -d ' ')"
if [ "$FAKE_OK" = 1 ]; then
  mkdir -p "$WORK/tmp_ro"; d=$(mkdup_tmp tz_ro); b=$(snapctime "$d"); OUT="$WORK/ro-tmp.out"
  # shellcheck disable=SC2086
  unshare $UNSHARE_OPTS "$BASH_BIN" -c 'mount --bind "$1" "$1" && mount -o remount,ro,bind "$1" && TMPDIR="$1" exec timeout 60 "$2" "$3" "${@:5}" -d "$4"' x "$WORK/tmp_ro" "$BASH_BIN" "$SCRIPT" "$d" "${FL[@]}" > "$OUT" 2>&1 < /dev/null; RC=$?
  eq "read-only TMPDIR: exit 1" 1 "$RC"; out_has "  message names the problem" '^Error: Temporary directory .* is not writable or accessible'; eq "  nothing is modified" "$b" "$(snapctime "$d")"
else skip "read-only TMPDIR" "cannot create a private mount namespace here"; fi
echo "-- mktemp fails although TMPDIR looks fine: detected before anything is touched"
d=$(mkdup_tmp tz_mk1); b=$(snapctime "$d"); PATH="$SHIMS/mktemp-fail:$PATH" run_cleanser "${FL[@]}" --validate-only --input-archives-test -d "$d"
eq "validate-only + input test: exit 1" 1 "$RC"; out_has "  clean error message" '^Error: Failed to create temporary log directory in '
out_lacks "  no archive test is announced" 'Testing input archives|Testing input archive \['; eq "  nothing is modified" "$b" "$(snapctime "$d")"
d=$(mkdup_tmp tz_mk2); b=$(snapctime "$d"); PATH="$SHIMS/mktemp-fail:$PATH" run_cleanser "${FL[@]}" -d "$d"
eq "real -y run with a duplicate: exit 1" 1 "$RC"; out_has "  clean error message" '^Error: Failed to create temporary log directory in '
out_lacks "  the batch is never started" 'Starting batch operation'; eq "  the duplicate is not moved and nothing is created" "$b" "$(snapctime "$d")"
d=$(newdir tz_mk3 "$FIX"/iso/*.7z); b=$(snapctime "$d"); PATH="$SHIMS/mktemp-fail:$PATH" run_cleanser "${FL[@]}" -d "$d"
eq "real -y run without PS2-Games: exit 1" 1 "$RC"; eq "  no PS2-Games directory is created" "$b" "$(snapctime "$d")"
d=$(mkdup_tmp tz_mk4); b=$(snapctime "$d"); rm -rf "$WORK/mytmp3"; mkdir "$WORK/mytmp3"; tb=$(snapctime "$WORK/mytmp3")
TMPDIR="$WORK/mytmp3" PATH="$SHIMS/mktemp-fail:$PATH" run_cleanser "${FL[@]}" --validate-only -d "$d"
eq "validate-only without the input test never calls mktemp (works even if it fails): exit 0" 0 "$RC"
eq "  target and TMPDIR are untouched" "$b $tb" "$(snapctime "$d") $(snapctime "$WORK/mytmp3")"
echo "-- interactive launch prompt: the log directory is created only after the launch is confirmed"
pty_i() { local d=$1 o=$2; shift 2; python3 "$D" --script "$SCRIPT" --dir "$d" --timeout 60 --out "$o" "$@" > "$o.prompts" 2>&1; PRC=$?; }
d=$(mkdup_tmp tz_i1); b=$(snapctime "$d"); rm -rf "$WORK/mytmp4"; mkdir "$WORK/mytmp4"; tb=$(snapctime "$WORK/mytmp4")
pty_i "$d" "$WORK/i1.out" --env "TMPDIR=$WORK/mytmp4" --answer 'existing archives=s' --answer 'launch the task=n'
eq "decline at the launch prompt: exit 0" 0 "$PRC"; OUT=$WORK/i1.out; out_has "  reported as aborted" "Operation aborted by user\."
eq "  the target and TMPDIR (mtime and ctime) are untouched" "$b $tb" "$(snapctime "$d") $(snapctime "$WORK/mytmp4")"
d=$(mkdup_tmp tz_i2); b=$(snapctime "$d")
pty_i "$d" "$WORK/i2.out" --env "PATH=$SHIMS/mktemp-fail:$PATH" --answer 'existing archives=s'
eq "confirm the launch with a failing mktemp: exit 1" 1 "$PRC"; OUT=$WORK/i2.out; out_has "  clean error message" '^Error: Failed to create temporary log directory in '
out_lacks "  the batch is never started" 'Starting batch operation'; eq "  the skipped duplicate is not moved and nothing is created" "$b" "$(snapctime "$d")"

echo "-- every archive that is not a real 7z is rejected (-t7z): real gzip, bzip2, xz, zip and tar files renamed to .7z"
for kind in gzip bzip2 xz zip tar; do
  d=$(newdir ms_$kind "$FIX/masq/$kind/Test Game (USA).7z"); b=$(snapctime "$d"); run_cleanser "${FL[@]}" -d "$d"
  eq "renamed $kind: exit 1" 1 "$RC"; out_has "  Stage 1 reports it as unreadable" 'could not be read \(corrupt, encrypted, or invalid \.7z archive\)'; eq "  nothing is modified" "$b" "$(snapctime "$d")"
done
LOG=$WORK/dg-7z-t7z.log; d=$(newdir ms_audit "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); : > "$LOG"
PATH="$SHIMS/7z-log:$PATH" SHIM_LOG=$LOG run_cleanser -y -t first --force-with-risks --no-redump-verification --input-archives-test -d "$d"
eq "full run (input test and output test on): exit 0" 0 "$RC"
n_all=$(grep -aE '^(l|t|x|a) .*\.7z$' "$LOG" | grep -ac .); n_t=$(grep -aE '^(l|t|x|a) .*\.7z$' "$LOG" | grep -ac -e '-t7z')
eq "every 7z call on a .7z archive (list, test, extract, add) forces -t7z ($n_all calls)" "$n_all" "$n_t"
if [ "$n_all" -ge 12 ]; then ok "  the audit covers inputs and outputs ($n_all calls)"; else bad "too few calls logged" "$n_all"; fi
