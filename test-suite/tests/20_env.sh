#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"

echo "-- empty PATH: pure-Bash pre-scan options must not need any external command"
for a in "--ram-usage-guide" "--ram-usage-guide --env-ram-usage 1g" "-h" "-v" "--_complete-flags"; do
  read -ra args <<< "$a"
  env -i PATH= "$BASH_BIN" "$SCRIPT" "${args[@]}" > "$WORK/e.out" 2> "$WORK/e.err"; rc=$?
  "$BASH_BIN" "$SCRIPT" "${args[@]}" > "$WORK/n.out" 2> /dev/null
  eq "[$a] exit 0 with an empty PATH" 0 "$rc"
  eq "[$a] no stderr output with an empty PATH" 0 "$(wc -c < "$WORK/e.err")"
  check "[$a] stdout identical to a normal run" cmp -s "$WORK/e.out" "$WORK/n.out"
done

echo "-- locale preamble picks C.UTF-8 only when the system lists it (compared with an independent grep)"
pre=$(awk '/^avail_locales=/{f=1; next} f{print} /^unset avail_locales/{exit}' "$SCRIPT")
if [ -z "$pre" ]; then bad "locale preamble could be located in the script"; else
  while IFS= read -r -d '' list; do
    got=$("$BASH_BIN" -c 'set -euo pipefail; avail_locales=$1; '"$pre"'; printf %s "$LC_ALL"' x "$list" 2>&1)
    if printf '%s\n' "$list" | grep -qiE '^C\.utf-?8$'; then exp=C.UTF-8; else exp=C; fi
    eq "locale list [$(printf '%s' "$list" | tr '\n\r' '|~')] -> $exp" "$exp" "$got"
  done < <(printf '%s\0' "C.UTF-8" "C.utf8" "c.utf8" "C.UTF8" "C.utf-8" $'POSIX\nC\nC.utf8\nen_US.utf8' $'en_US.utf8\nC.UTF-8\n' "myC.utf8" "C.utf8extra" $'C\nPOSIX\nen_US.utf8' "" $'C.utf8\r' " C.utf8")
fi

echo "-- CPU thread detection ignores OMP_NUM_THREADS / OMP_THREAD_LIMIT"
cpu_run() { # (label for readability), then env assignments..., then script args after --
  shift; local envs=()
  while [ "$1" != "--" ]; do envs+=("$1"); shift; done; shift
  local d; d=$(newdir cpu "$FIX"/iso/*.7z)
  env "${envs[@]}" PATH="$SHIMS/nproc-gnu:$PATH" TMO=8 "$BASH_BIN" -c 'timeout 8 "$0" "$@"' "$BASH_BIN" "$SCRIPT" "$@" -d "$d" > "$WORK/cpu.out" 2>&1 < /dev/null; RC=$?
  OUT=$WORK/cpu.out
}
cpu_run A TRUE_CPUS=8 OMP_NUM_THREADS=2 OMP_THREAD_LIMIT=1 -- "${FAST[@]}"
out_lacks "8 CPUs + OMP_NUM_THREADS=2 + OMP_THREAD_LIMIT=1: no CPU warning" "Detected CPU thread count"
out_has   "8 CPUs + OMP vars: the run proceeds" "Processing:"
cpu_run B TRUE_CPUS=1 OMP_NUM_THREADS=16 OMP_THREAD_LIMIT=16 -- -y -t first --no-redump-verification
out_has   "1 CPU + OMP_NUM_THREADS=16: real count (1) is reported" "Detected CPU thread count is 1"
eq        "1 CPU + OMP_NUM_THREADS=16: aborts under -y" 1 "$RC"
out_lacks "1 CPU + OMP_NUM_THREADS=16: nothing is processed" "Processing:"
cpu_run C TRUE_CPUS=3 -- -y -t first --no-redump-verification
out_has   "3 CPUs (control): warning reports 3" "Detected CPU thread count is 3"
eq        "3 CPUs (control): aborts under -y" 1 "$RC"
cpu_run D TRUE_CPUS=8 OMP_NUM_THREADS=2 -- "${FAST[@]}" --compression-threads 6
out_lacks "8 CPUs + OMP=2 + --compression-threads 6: no oversubscription warning" "Requested --compression-threads"
cpu_run E TRUE_CPUS=8 -- "${FAST[@]}" --compression-threads 10
out_has   "8 CPUs + --compression-threads 10: oversubscription warning" "Requested --compression-threads"
cpu_run F TRUE_CPUS=3 -- --no-redump-verification
# (no -y: the option contract error comes first, before any CPU check)
out_has "an option that needs -y, without -y: reported before the CPU check" "requires non-interactive mode"; out_lacks "  so the CPU warning is not shown" "Detected CPU thread count"
# interactive decline at the CPU prompt (it is the first guard)
d=$(newdir cpu_i "$FIX"/iso/*.7z); b=$(snapall "$d")
printf 'n\n' | env TRUE_CPUS=3 PATH="$SHIMS/nproc-gnu:$PATH" "$BASH_BIN" "$SCRIPT" -d "$d" > "$WORK/cpu.out" 2>&1; rc=$?
eq "3 CPUs, interactive: answering 'n' at the CPU prompt exits 0" 0 "$rc"
OUT=$WORK/cpu.out; out_has "3 CPUs, interactive: the warning reports 3 and the minimum of 4" "Detected CPU thread count is 3 \\(less than the recommended minimum of 4 threads\\)"
eq "3 CPUs, interactive: nothing is touched after 'n'" "$b" "$(snapall "$d")"
# real nproc, whatever this host has
real=$(env -u OMP_NUM_THREADS -u OMP_THREAD_LIMIT nproc)
d=$(newdir cpu_real "$FIX"/iso/*.7z)
if [ "$real" -ge 4 ]; then
  OMP_NUM_THREADS=2 TMO=8 run_cleanser "${FAST[@]}" -d "$d"; out_lacks "real nproc ($real CPUs) + OMP_NUM_THREADS=2: no CPU warning" "Detected CPU thread count"
else
  OMP_NUM_THREADS=16 TMO=8 run_cleanser "${FAST[@]}" -d "$d"; out_has "real nproc ($real CPUs) + OMP_NUM_THREADS=16: real count is reported" "Detected CPU thread count is $real"
fi

echo "-- dependency check: all missing tools are reported together, nothing is touched"
dep="$WORK/depbin"; rm -rf "$dep"; mkdir -p "$dep"
for f in /usr/bin/* /bin/*; do b=${f##*/}; case $b in 7z|7zz|7za|rhash|bchunk) ;; *) ln -sf "$f" "$dep/$b" 2>/dev/null;; esac; done
d=$(newdir dep "$FIX"/iso/*.7z); b=$(snapall "$d")
OUT=$WORK/dep.out; PATH=$dep "$BASH_BIN" "$SCRIPT" -y -t first --force-with-risks -d "$d" > "$OUT" 2>&1 < /dev/null; RC=$?
eq "missing 7z/rhash/bchunk: exit 1" 1 "$RC"
out_has "7z is reported" "- 7z "
out_has "rhash is reported" "- rhash"
out_has "bchunk is reported" "- bchunk"
eq "missing tools: directory untouched" "$b" "$(snapall "$d")"
