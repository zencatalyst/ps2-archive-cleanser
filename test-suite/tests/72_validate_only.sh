#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# --validate-only: runs the whole setup wizard and stops before the batch. It must change nothing, fail exactly like a real run,
# and say honestly what it did and did not check.
export PATH="$SHIMS/nproc-gnu:$PATH" TRUE_CPUS=8
VO=(-y -t first --force-with-risks --no-redump-verification --validate-only)
tmpls() { { find "${TMPDIR:-/tmp}" /dev/shm -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | grep -v '^ps2ct\.'; } | sort; }
mkdup() { local d; d=$(newdir "$1" "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; printf '%s' "$d"; }
mkdat_for() { mkdat "$1/ps2.dat" "$(rhash --crc32 --simple "$FIX/ref/Test Game (USA).iso" | cut -d' ' -f1)" "$(rhash --sha1 --simple "$FIX/ref/Test Game (USA).iso" | cut -d' ' -f1)"; }
# The closing report has several lines (v2.5.5+). closing_has joins them - from the "-> Validation only" line to the end of the
# output, indentation and blank lines removed - with " | " and matches an anchored ERE against that single line.
closing_block() { strip < "$OUT" | awk '/^-> Validation only \(--validate-only\):/{f=1} f' | sed -e 's/^ *//' -e '/^$/d' | paste -sd'|' | sed 's/|/ | /g'; }
closing_has() { local blk; blk=$(closing_block); if grep -aqE -- "$2" <<<"$blk"; then ok "$1"; else bad "$1" "pattern not found: $2 | got: ${blk:0:420}"; fi; }
PFX='^-> Validation only \(--validate-only\): \| Passed: +'
NC=' \| Not checked: '
TAIL='disc contents \(SYSTEM\.CNF/BOOT2\), extraction and compression\. \| No files were modified\.$'
CL_OFF_OFF="${PFX}archive layout, size/count caps, environment guards and duplicate handling\.${NC}Redump DAT verification, input archive integrity \(use --input-archives-test\), ${TAIL}"
CL_ON_OFF="${PFX}archive layout, size/count caps, Redump DAT verification, environment guards and duplicate handling\.${NC}input archive integrity \(use --input-archives-test\), ${TAIL}"
CL_OFF_ON="${PFX}archive layout, size/count caps, environment guards, duplicate handling and input archive integrity \(7z t\)\.${NC}Redump DAT verification, ${TAIL}"
CL_ON_ON="${PFX}archive layout, size/count caps, Redump DAT verification, environment guards, duplicate handling and input archive integrity \(7z t\)\.${NC}${TAIL}"
# every archive is a duplicate: the report starts with the duplicate count and says that nothing remains to process
DUPHEAD='^-> Validation only \(--validate-only\): '
DUPMID='would be moved to ".*Skipped-PS2-Game-Archives"\. \| No remaining archives to process in ".*"\. \| Passed: +'
DUPNC=' \| Not checked: '
DUPREST='base timestamp \(no remaining archives\), input archive integrity \(all archives skipped\), '
CL_DUP1_OFF="${DUPHEAD}1 duplicate archive ${DUPMID}archive layout, size/count caps, environment guards and duplicate handling\.${DUPNC}Redump DAT verification, ${DUPREST}${TAIL}"
CL_DUP2_OFF="${DUPHEAD}2 duplicate archives ${DUPMID}archive layout, size/count caps, environment guards and duplicate handling\.${DUPNC}Redump DAT verification, ${DUPREST}${TAIL}"
CL_DUP1_ON="${DUPHEAD}1 duplicate archive ${DUPMID}archive layout, size/count caps, Redump DAT verification, environment guards and duplicate handling\.${DUPNC}${DUPREST}${TAIL}"

vo_case() { # label expected-rc dir shmdir(or "") args...  -> runs, then checks exit status and that nothing changed
  local label=$1 exp=$2 d=$3 shm=$4; shift 4
  local b a tb ta
  b=$(snapctime "$d"; [ -n "$shm" ] && snapctime "$shm"); tb=$(tmpls)
  run_cleanser "$@" -d "$d"
  a=$(snapctime "$d"; [ -n "$shm" ] && snapctime "$shm"); ta=$(tmpls)
  eq "$label: exit status $exp" "$exp" "$RC"
  eq "$label: nothing is modified (mtime and ctime of the whole tree)" "$b" "$a"
  eq "$label: no new files in the temp directories" "$tb" "$ta"
}

echo "-- zero writes, and the right exit status, in every scenario"
d=$(newdir vo1 "$FIX"/iso/*.7z); vo_case "plain" 0 "$d" "" "${VO[@]}"
out_has "  Run Configuration Summary starts with the Mode line" "Mode: +Validation only \(no files will be modified\)"
out_lacks "  the batch is never started" "Starting batch operation"
closing_has "  closing message (no Redump, no input test)" "$CL_OFF_OFF"
out_has "  PS2-Games is announced as 'would be created'" 'Directory ".*PS2-Games" would be created when the task launches'
d=$(newdir vo2 "$FIX"/iso/*.7z); mkdat_for "$d"; vo_case "Redump DAT matches" 0 "$d" "" -y -t first --force-with-risks --redump-verification --validate-only
closing_has "  closing message (Redump on, no input test)" "$CL_ON_OFF"
d=$(newdir vo3 "$FIX"/iso/*.7z); mkdat_for "$d"; sed -i 's/crc="[0-9a-fA-F]*"/crc="DEADBEEF"/' "$d/ps2.dat"
vo_case "Redump DAT mismatch" 1 "$d" "" -y -t first --force-with-risks --redump-verification --validate-only
out_has "  the mismatch is reported as in a real run" "do not match the Redump DAT"
d=$(mkdup vo4); vo_case "duplicate skipped, other game remains" 0 "$d" "" "${VO[@]}"
out_has "  announced with 'would be'" 'Skipping existing archives \(would be moved to'
out_has "  summary keeps 'Skip 1 existing archive (will be moved ...)'" 'Skip 1 existing archive \(will be moved to Skipped-PS2-Game-Archives/\)'
d=$(mkdup vo5); vo_case "duplicate overwrite" 0 "$d" "" "${VO[@]}" --overwrite-existing
out_has "  announced with 'would be overwritten'" 'Existing archives in ".*PS2-Games" would be overwritten'
d=$(newdir vo6 "$FIX"/iso/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; vo_case "all archives are duplicates" 0 "$d" "" "${VO[@]}"
closing_has "  its own report (1 duplicate, no Redump): count, nothing remaining, what was and was not checked" "$CL_DUP1_OFF"
out_lacks "  the move-and-exit prompt is not shown or auto-answered" 'Move 1 duplicate archive to .* and exit\?'
d=$(newdir vo15 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$FIX"/iso2/*.7z "$d/PS2-Games/"; vo_case "all archives are duplicates (two of them)" 0 "$d" "" "${VO[@]}"
closing_has "  plural wording: '2 duplicate archives would be moved'" "$CL_DUP2_OFF"
d=$(newdir vo16 "$FIX"/iso/*.7z); mkdat_for "$d"; mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; vo_case "all archives are duplicates, Redump DAT on" 0 "$d" "" -y -t first --force-with-risks --redump-verification --validate-only
closing_has "  Redump DAT verification is listed as passed, not as unchecked" "$CL_DUP1_ON"
d=$(newdir vo17 "$FIX"/iso/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; vo_case "all archives are duplicates, --input-archives-test" 0 "$d" "" "${VO[@]}" --input-archives-test
closing_has "  the input test is reported as skipped because every archive is skipped" "$CL_DUP1_OFF"
d=$(newdir vo7 "$FIX"/iso/*.7z)
if need_shm "--ramdisk-dir"; then rm -rf "$SHM/vo7"; mkdir "$SHM/vo7"; vo_case "--ramdisk-dir" 0 "$d" "$SHM/vo7" "${VO[@]}" --ramdisk-dir "$SHM/vo7"
  rm -rf "$SHM/vo8"; mkdir "$SHM/vo8"; cp "$FIX"/iso/*.7z "$SHM/vo8/"; vo_case "ramdisk-backed target" 0 "$SHM/vo8" "" "${VO[@]}"; fi
d=$(newdir vo9 "$FIX/old/Old One (USA).7z"); touch -d '2010-01-01 00:00:00 UTC' "$d/Old One (USA).7z"; vo_case "first archive older than 2014" 1 "$d" "" "${VO[@]}"
d=$(newdir vo10 "$FIX"/iso/*.7z); vo_case "custom -t timestamp" 0 "$d" "" -y -t 2020-05-17T12:00:00+09:00 --force-with-risks --no-redump-verification --validate-only
out_has "  the timestamp is shown" 'Base timestamp: +2020-05-17 12:00:00 \(UTC\+09:00\)'
d=$(newdir vo11 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); vo_case "--input-archives-test" 0 "$d" "" "${VO[@]}" --input-archives-test
closing_has "  closing message (no Redump, input test)" "$CL_OFF_ON"
d=$(newdir vo12 "$FIX"/iso/*.7z); mkdat_for "$d"; vo_case "--input-archives-test + Redump" 0 "$d" "" -y -t first --force-with-risks --redump-verification --validate-only --input-archives-test
closing_has "  closing message (Redump on, input test)" "$CL_ON_ON"
d=$(newdir vo13 "$FIX"/iso/*.7z); vo_case "--output-archives-test is accepted and shown" 0 "$d" "" "${VO[@]}" --output-archives-test; out_has "  ... as enabled" "Output archive test: +Enabled \(7z t\)"
d=$(newdir vo14 "$FIX"/iso/*.7z); vo_case "--no-output-archives-test is accepted and shown" 0 "$d" "" "${VO[@]}" --no-output-archives-test; out_has "  ... as disabled" "Output archive test: +Disabled"

echo "-- a validate-only run fails exactly like a real run (same exit status, same first error line)"
first_err() { strip < "$1" | grep -aE '^(Error|WARNING|-> ERROR|ERROR)' | head -1 | sed "s#$2#<DIR>#g"; }
parity() { # label dir-setup-function args...
  local label=$1 setup=$2; shift 2
  local d; d=$($setup "par_$label"); cp -a "$d" "$d.real"
  run_cleanser "$@" --validate-only -d "$d"; local rv=$RC ev; ev=$(first_err "$OUT" "$d")
  run_cleanser "$@" -d "$d.real"; local rr=$RC er; er=$(first_err "$OUT" "$d.real")
  if [ "$rv" = "$rr" ] && [ "$rr" != 0 ]; then ok "$label: validate-only and the real run both exit $rr"; else bad "$label: exit status" "validate-only $rv, real run $rr (expected the same non-zero status)"; fi
  eq "$label: the first error line is identical" "$er" "$ev"
}
s_dat() { local d; d=$(newdir "$1" "$FIX"/iso/*.7z); mkdat_for "$d"; sed -i 's/crc="[0-9a-fA-F]*"/crc="DEADBEEF"/' "$d/ps2.dat"; printf '%s' "$d"; }
s_old() { local d; d=$(newdir "$1" "$FIX/old/Old One (USA).7z"); touch -d '2010-01-01 00:00:00 UTC' "$d/Old One (USA).7z"; printf '%s' "$d"; }
s_gfile() { local d; d=$(newdir "$1" "$FIX"/iso/*.7z); echo x > "$d/PS2-Games"; printf '%s' "$d"; }
s_sfile() { local d; d=$(mkdup "$1"); echo x > "$d/Skipped-PS2-Game-Archives"; printf '%s' "$d"; }
s_stage() { local d; d=$(newdir "$1" "$FIX"/iso/*.7z); mkdir "$d/temporary-extracted-archives"; printf '%s' "$d"; }
s_plain() { newdir "$1" "$FIX"/iso/*.7z; }
parity redump s_dat -y -t first --force-with-risks --redump-verification
parity pre2014 s_old -y -t first --force-with-risks --no-redump-verification
parity gamesfile s_gfile -y -t first --force-with-risks --no-redump-verification
parity skippedfile s_sfile -y -t first --force-with-risks --no-redump-verification
parity staging s_stage -y -t first --force-with-risks --no-redump-verification
TRUE_CPUS=2 parity cpuguard s_plain -y -t first --no-redump-verification     # guards behave as in a real run: abort unless --force-with-risks
TRUE_CPUS=2 run_cleanser -y -t first --no-redump-verification --force-with-risks --validate-only -d "$(newdir par_cpu_fr "$FIX"/iso/*.7z)"
eq "with --force-with-risks the same guard only warns and validation continues: exit 0" 0 "$RC"; out_has "  ... and the warning is shown" "Detected CPU thread count is 2"

echo "-- help text"
h=$("$BASH_BIN" "$SCRIPT" --help)
for f in --validate-only --input-archives-test --no-input-archives-test --output-archives-test --no-output-archives-test; do eq "--help documents $f" yes "$(yes_if has "$h" "$f")"; done
eq "--help no longer mentions --integrity-test" no "$(yes_if has "$h" "integrity-test")"
