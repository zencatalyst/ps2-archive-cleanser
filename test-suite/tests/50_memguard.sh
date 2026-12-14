#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
need_fake_meminfo "99% memory guard tests" || exit 0
# The guard must fire when MemAvailable is <= 1% of MemTotal (>= 99% used), also when MemAvailable is 0.
echo "-- check_memory_safety(): exact boundaries (return 1 = limit exceeded)"
fn="$WORK/cms.txt"; awk '/^check_memory_safety\(\) \{/{p=1} p{print} p&&/^}/{exit}' "$SCRIPT" > "$fn"
if [ ! -s "$fn" ]; then bad "check_memory_safety() could be located in the script"; exit 0; fi
mk() { # total avail [swap]   ('-' omits a line)
  { echo "MemFree:  1000 kB"
    if [ "${3:-}" = swap ]; then [ "$2" != - ] && echo "MemAvailable: $2 kB"; [ "$1" != - ] && echo "MemTotal: $1 kB"
    else [ "$1" != - ] && echo "MemTotal: $1 kB"; [ "$2" != - ] && echo "MemAvailable: $2 kB"; fi
    echo "Buffers: 5 kB"; } > "$WORK/fm.txt"
}
chk() { # label total avail expected-rc [swap]
  mk "$2" "$3" "${5:-}"
  rc=$(with_meminfo_file "$WORK/fm.txt" "$BASH_BIN" -c ". '$fn'; check_memory_safety; echo \$?" 2>&1 | tail -1)
  eq "$1 (MemTotal=$2, MemAvailable=$3)" "$4" "$rc"
}
chk "exactly 1.00% available -> kill"           4087608 40876 1
chk "1 kB above 1.00% -> safe"                  4087608 40877 0
chk "MemAvailable 0 -> kill (not skipped)"      4087608 0 1
chk "1.10% available -> safe"                   4087608 45000 0
chk "1.9999% available -> safe"                 4087608 81751 0
chk "exact 1.00% of 16,000,000 -> kill"         16000000 160000 1
chk "16,000,000 + 1 kB -> safe"                 16000000 160001 0
chk "meminfo lines in swapped order, 1% -> kill" 4087608 40876 1 swap
chk "MemAvailable line missing -> safe (cannot judge)" 4087608 - 0
chk "MemTotal line missing -> safe (cannot judge)"     - 40876 0
chk "MemTotal 0 -> safe"                        0 0 0

if need_full "live memory-guard kill during a real compression pass"; then
  echo "-- (full) live game pass with MemAvailable switched mid-run"
  for spec in "40876:kill" "0:kill" "40877:ok"; do
    av=${spec%%:*}; ex=${spec##*:}
    d=$(newdir "memlive_$av" "$FIX"/bigaux/*.7z)
    if python3 "$ROOT/tools/memkill.py" --script "$SCRIPT" --dir "$d" --avail-after "$av" --expect "$ex" --unshare-opts="$UNSHARE_OPTS" > "$WORK/mk.txt" 2>&1; then ok "MemAvailable=$av mid-pass -> $ex"; else bad "MemAvailable=$av mid-pass -> $ex" "$(cat "$WORK/mk.txt")"; fi
  done
fi
