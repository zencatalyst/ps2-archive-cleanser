#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# Optional read-only "7z t" of the remaining input archives during setup (--input-archives-test / interactive prompt).
export PATH="$SHIMS/nproc-gnu:$PATH" TRUE_CPUS=8
D="$ROOT/tools/pty_drive.py"
IT=(-y -t first --force-with-risks --no-redump-verification --no-output-archives-test --input-archives-test)
pty() { local d=$1 o=$2; shift 2; python3 "$D" --script "$SCRIPT" --dir "$d" --timeout 90 --out "$o" "$@" > "$o.prompts" 2>&1; PRC=$?; }
invalids() { strip < "$1" | grep -c 'Invalid response'; }
in_order() { local f=$1; shift; local last=0 n; for p in "$@"; do n=$(grep -n -m1 -- "$p" <(tail -n +$((last+1)) "$f") | cut -d: -f1); [ -n "$n" ] || return 1; last=$((last+n)); done; }
# three games: Aaa (good), Second (corrupt), Test (corrupt)
mk3() { local d; d=$(newdir "$1" "$FIX"/aaa/*.7z "$FIX/bad/Second Game (USA).7z" "$FIX/bad/Test Game (USA).7z"); printf '%s' "$d"; }

echo "-- the fixtures behave as intended (listing works, 7z t fails)"
eq "a corrupted archive can still be listed" 0 "$(7z l -slt -- "$FIX/bad/Test Game (USA).7z" >/dev/null 2>&1; echo $?)"
eq "a corrupted archive fails 7z t" yes "$(7z t -- "$FIX/bad/Test Game (USA).7z" >/dev/null 2>&1 && echo no || echo yes)"

echo "-- every archive is tested, every failure is listed, nothing is modified"
d=$(mk3 it1); b=$(snapctime "$d"); run_cleanser "${IT[@]}" --validate-only -d "$d"
eq "2 corrupt of 3: exit 1" 1 "$RC"
for i in 1 2 3; do out_has "  archive $i of 3 is tested" "Testing input archive \[$i/3\]"; done
eq "  the good archive passes and the two corrupt ones fail" "1 2" "$(strip < "$OUT" | grep -ac -e '-> OK in') $(strip < "$OUT" | grep -ac -e '-> FAILED in')"
out_has "  failure block with the count" 'Input archive test failed for 2 of 3 archive\(s\)'
out_has "  both corrupt archives are named" '- "Second Game \(USA\)\.7z"'; out_has "  ... both" '- "Test Game \(USA\)\.7z"'
out_has "  'No files were modified.'" '^No files were modified\.'
out_lacks "  no summary and no launch after a failure" 'Run Configuration Summary|Starting batch operation'
eq "  nothing is modified" "$b" "$(snapctime "$d")"
d=$(newdir it2 "$FIX/bad/Test Game (USA).7z"); run_cleanser "${IT[@]}" --validate-only -d "$d"; eq "1 corrupt of 1: exit 1" 1 "$RC"; out_has "  singular wording" 'failed for 1 of 1 archive\(s\)'

echo "-- all good: the summary reports the result"
d=$(newdir it3 "$FIX"/aaa/*.7z "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); b=$(snapctime "$d"); run_cleanser "${IT[@]}" --validate-only -d "$d"
eq "exit 0" 0 "$RC"; out_has "  finish line" 'Input archive test finished in [0-9]+m [0-9]+s: 3 passed, 0 failed\.'
out_has "  summary line" 'Input archive test: +Passed \(3 archives, [0-9]+m [0-9]+s\)'; eq "  nothing is modified" "$b" "$(snapctime "$d")"
d=$(newdir it3b "$FIX"/iso/*.7z); run_cleanser "${IT[@]}" --validate-only -d "$d"; out_has "single archive: 'Passed (1 archive, ...)'" 'Input archive test: +Passed \(1 archive, '
echo "-- without --validate-only the batch starts only if every input archive passed"
d=$(newdir it4 "$FIX"/aaa/*.7z "$FIX"/iso/*.7z); run_cleanser "${IT[@]}" -d "$d"
eq "all good: exit 0" 0 "$RC"; eq "  both games were processed" 2 "$(ls "$d"/PS2-Games/*.7z 2>/dev/null | wc -l)"
d=$(mk3 it5); b=$(snapctime "$d"); run_cleanser "${IT[@]}" -d "$d"
eq "corrupt archives: exit 1" 1 "$RC"; eq "  nothing is modified" "$b" "$(snapctime "$d")"; eq "  no PS2-Games directory is created" no "$([ -e "$d/PS2-Games" ] && echo yes || echo no)"
echo "-- defaults and flags"
d=$(newdir it6 "$FIX"/iso/*.7z); run_cleanser -y -t first --force-with-risks --no-redump-verification -d "$d"
out_has "-y: input test is off by default" 'Non-interactive mode \(-y\): Input archive test: Disabled'; out_has "  ... and the summary says 'Not run'" 'Input archive test: +Not run'; out_lacks "  ... and nothing is tested" 'Testing input archives'
d=$(newdir it7 "$FIX"/iso/*.7z); run_cleanser -y -t first --force-with-risks --no-redump-verification --no-input-archives-test -d "$d"; out_has "--no-input-archives-test is echoed" 'Non-interactive mode \(--no-input-archives-test\): Input archive test: Disabled'
d=$(newdir it8 "$FIX"/iso/*.7z); run_cleanser "${IT[@]}" -d "$d"; out_has "--input-archives-test is echoed" 'Non-interactive mode \(--input-archives-test\): Input archive test: Enabled'

echo "-- which archives are tested"
d=$(newdir it9 "$FIX/bad/Test Game (USA).7z" "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"   # a CORRUPT duplicate + a good game
run_cleanser "${IT[@]}" --validate-only -d "$d"
eq "corrupt duplicate that is skipped: not tested, validation passes (exit 0)" 0 "$RC"; out_has "  only the remaining archive is tested" 'Testing input archive \[1/1\]: "Second Game \(USA\)\.7z"'
d=$(newdir it10 "$FIX/bad/Test Game (USA).7z" "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"
run_cleanser "${IT[@]}" --validate-only --overwrite-existing -d "$d"
eq "corrupt duplicate that would be overwritten: tested and caught (exit 1)" 1 "$RC"; out_has "  both archives are tested" 'Testing input archive \[2/2\]'
d=$(newdir it11 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; b=$(snapall "$d/PS2-Games" | grep 'Test Game')
run_cleanser "${IT[@]}" -d "$d"; eq "archives already in PS2-Games are not tested or touched" "$b" "$(snapall "$d/PS2-Games" | grep 'Test Game')"; out_lacks "  the duplicate is not in the input test" 'Testing input archive \[[0-9]+/[0-9]+\]: "Test Game \(USA\)\.7z"'

echo "-- same memory limit as extraction, one 7z t per archive"
LOG=$WORK/it-7z.log
d=$(newdir it12 "$FIX"/aaa/*.7z "$FIX"/iso/*.7z); : > "$LOG"; PATH="$SHIMS/7z-log:$PATH" SHIM_LOG=$LOG run_cleanser "${IT[@]}" --validate-only -d "$d"
eq "two archives -> two 7z t calls" 2 "$(grep -ac '^t ' "$LOG")"; eq "  each with -mmemuse=11788m (4 threads)" 2 "$(grep -a '^t ' "$LOG" | grep -c -e '-mmemuse=11788m')"
d=$(newdir it13 "$FIX"/iso/*.7z); : > "$LOG"; PATH="$SHIMS/7z-log:$PATH" SHIM_LOG=$LOG run_cleanser "${IT[@]}" --validate-only --compression-threads 8 -d "$d"
eq "with --compression-threads 8: -mmemuse=23064m" 1 "$(grep -a '^t ' "$LOG" | grep -c -e '-mmemuse=23064m')"

echo "-- interruption: SIGINT/SIGTERM during the input test"
for sig in INT TERM; do
  d=$(newdir "it_sig$sig" "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); b=$(snapctime "$d")
  if python3 "$ROOT/tools/sigrun.py" --script "$SCRIPT" --dir "$d" --wait "marker:Testing input archive" --delay 1.5 --signal $sig --shim "$SHIMS/7z-slowt" --arg=--input-archives-test --arg=--validate-only > "$WORK/sig.txt" 2>&1; then ok "SIG$sig during the input test: exit 130, no live 7z"; else bad "SIG$sig during the input test" "$(cat "$WORK/sig.txt")"; fi
  eq "  SIG$sig: nothing is modified" "$b" "$(snapctime "$d")"
done

echo "-- 99% memory guard during the input test"
if need_fake_meminfo "memory guard during the input test"; then
  d=$(newdir it_mem1 "$FIX"/iso/*.7z); b=$(snapctime "$d"); : > "$LOG"
  PATH="$SHIMS/7z-log:$PATH" SHIM_LOG=$LOG TMO=60 run_cleanser_meminfo 4087608 40876 "${IT[@]}" --validate-only -d "$d"
  eq "memory already at 99% before the test: exit 1" 1 "$RC"; out_has "  the test is not started" "Aborting archive test to protect system stability"
  eq "  no 7z t was launched" 0 "$(grep -ac '^t ' "$LOG")"; eq "  nothing is modified" "$b" "$(snapctime "$d")"
  d=$(newdir it_mem2 "$FIX"/iso/*.7z)
  if python3 "$ROOT/tools/memkill.py" --script "$SCRIPT" --dir "$d" --avail-after 40876 --expect kill --unshare-opts="$UNSHARE_OPTS" --marker "Testing input archive" --shim "$SHIMS/7z-slowt" --arg=--input-archives-test --arg=--validate-only > "$WORK/mk.txt" 2>&1; then ok "memory reaching 99% during a running 7z t kills it: exit 1, nothing left behind"; else bad "99% guard during a running 7z t" "$(cat "$WORK/mk.txt")"; fi
fi

echo "-- interactive: prompt order, wording, defaults, validation"
d=$(newdir ia1 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); pty "$d" "$WORK/ia1.out" --answer 'input archive=y'
eq "interactive run with the input test: exit 0" 0 "$PRC"
if in_order "$WORK/ia1.out.prompts" "timestamp" "Enter choice" "new (output) archives" "input archive" "launch the task"; then ok "prompt order: timestamp, hash menu, output-archive test, input-archive test, launch"; else bad "prompt order" "$(cut -c1-70 "$WORK/ia1.out.prompts" | tr '\n' '|')"; fi
eq "the input prompt names the count (2 archives, plural)" yes "$(yes_if grep -q "Run '7z t' on the 2 input archives now (read-only; can take a long time for large libraries)? (y/N) \[default: N\]" "$WORK/ia1.out.prompts")"
OUT=$WORK/ia1.out; out_has "answer y: the tests run before the summary" 'Testing input archives'; out_has "  ... and the summary reports them" 'Input archive test: +Passed \(2 archives'
strip < "$WORK/ia1.out" > "$WORK/ia1.txt"
if in_order "$WORK/ia1.txt" "Testing input archives" "Run Configuration Summary" "Everything set"; then ok "  tests, then summary, then the launch prompt"; else bad "tests, summary, launch order"; fi
d=$(newdir ia2 "$FIX"/iso/*.7z); pty "$d" "$WORK/ia2.out"
eq "the input prompt says '1 input archive' for a single archive" yes "$(yes_if grep -q "on the 1 input archive now" "$WORK/ia2.out.prompts")"
OUT=$WORK/ia2.out; out_lacks "default (Enter) = N: nothing is tested" 'Testing input archives'; out_has "  ... and the summary says Not run" 'Input archive test: +Not run'
d=$(newdir ia3 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; pty "$d" "$WORK/ia3.out" --answer 'existing archives=s'
eq "after skipping a duplicate the prompt says 'remaining input archive'" yes "$(yes_if grep -q "on the 1 remaining input archive now" "$WORK/ia3.out.prompts")"
d=$(newdir ia4 "$FIX"/iso/*.7z); pty "$d" "$WORK/ia4.out" --answer 'input archive#1=nope' --answer 'input archive#2=n'
eq "an invalid answer is rejected and the question asked again" "1 2" "$(invalids "$WORK/ia4.out") $(grep -c 'input archive' "$WORK/ia4.out.prompts")"
d=$(mk3 ia5); b=$(snapctime "$d"); pty "$d" "$WORK/ia5.out" --answer 'input archive=y'
eq "interactive, corrupt archives: exit 1" 1 "$PRC"; OUT=$WORK/ia5.out; out_has "  failures listed" 'failed for 2 of 3 archive\(s\)'
eq "  nothing is modified (the PS2-Games directory approved earlier is not created)" "$b" "$(snapctime "$d")"
