#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
need_fake_meminfo "RAM model tests" || exit 0
GiB=1048576
z() { local c=$(( $1 / 2 )); local o=$(( c + c / 8 + 1 )); echo $(( c * 5248512 + o * 524800 )); }   # worst-case 7z RAM (KiB) for T threads
declare -A ENVKB=( [3g]=$((3*GiB)) [1g]=$GiB [512m]=524288 [128m]=131072 )
declare -A USABLE_X=( [disk]=0 [rd]=$((8*GiB)) [tgt]=$((24*GiB)) )
declare -A FREE_X=(   [disk]=0 [rd]=$((8*GiB)) [tgt]=$((16*GiB)) )
if [ "$FULL" = 1 ]; then THREADS=(4 6 8 10 12 16 20 24 28 32); BTHREADS=(4 8 10 32); else THREADS=(4 10 32); BTHREADS=(4 10); fi
MODES=(disk); if [ -n "${SHM:-}" ]; then MODES=(disk rd tgt); else skip "ramdisk modes of the RAM model" "/dev/shm is not available"; fi
if [ "${WORK_ON_RAM:-0}" = 1 ]; then    # a target on tmpfs is (correctly) treated as ramdisk-backed, so "disk" and "rd" cannot be tested
  skip "disk and --ramdisk-dir modes of the RAM model" "RAM-backed work directory (use --workdir on a real disk)"; MODES=(); [ -n "${SHM:-}" ] && MODES=(tgt)
fi
export PATH="$SHIMS/nproc-gnu:$PATH" TRUE_CPUS=8       # keep the CPU guard out of the way

# mode_args <mode> -> MARGS (array) and, for the ramdisk-target mode, a fresh target on /dev/shm
mode_args() {
  local d; d=$(newdir ram "$FIX"/iso/*.7z)
  case $1 in
    disk) MARGS=(-d "$d");;
    rd)   mkdir -p "$SHM/rd"; MARGS=(-d "$d" --ramdisk-dir "$SHM/rd");;
    tgt)  rm -rf "$SHM/tgt"; mkdir -p "$SHM/tgt"; cp "$FIX"/iso/*.7z "$SHM/tgt/"; MARGS=(-d "$SHM/tgt");;
  esac
}

echo "-- required usable RAM printed by the guard vs an independent formula (MemTotal faked to 4 GiB so the guard always fires)"
for T in "${THREADS[@]}"; do for mode in "${MODES[@]}"; do for ek in 3g 1g 512m 128m; do
  mode_args "$mode"
  TMO=30 run_cleanser_meminfo 4194304 3000000 -y -t first --no-redump-verification --compression-threads "$T" --env-ram-usage "$ek" "${MARGS[@]}"
  got=$(strip < "$OUT" | grep -aoE 'less than the required [0-9.]+ GiB' | head -1 | grep -oE '[0-9.]+ GiB' | cut -d' ' -f1)
  want=$(awk -v z="$(z "$T")" -v x="${USABLE_X[$mode]}" -v e="${ENVKB[$ek]}" 'BEGIN{printf "%.4f", (z+x+e)/1048576}')
  if [ -n "$got" ] && near "$got" "$want"; then ok "T=$T $mode env=$ek: required $got GiB"; else bad "T=$T $mode env=$ek" "printed [$got], formula $want"; fi
done; done; done

echo "-- exact KiB boundaries of the usable-RAM guard and of the free-RAM floor"
for T in "${BTHREADS[@]}"; do for mode in "${MODES[@]}"; do
  req=$(( $(z "$T") + ${USABLE_X[$mode]} + 3*GiB )); floor=$(( $(z "$T") + ${FREE_X[$mode]} - GiB ))
  while IFS='|' read -r label tot av expect; do
    mode_args "$mode"
    TMO=3 run_cleanser_meminfo "$tot" "$av" -y -t first --force-with-risks --no-redump-verification --no-output-archives-test --compression-threads "$T" "${MARGS[@]}"
    got=""; strip < "$OUT" | grep -aq 'less than the required' && got="WARN"
    strip < "$OUT" | grep -aq 'GiB of free RAM must be available' && got="${got}FREE"
    eq "T=$T $mode: $label" "$expect" "$got"
  done <<LIST
MemTotal == required, avail == floor|$req|$floor|
MemTotal == required-1 KiB|$((req-1))|$floor|WARN
avail == floor-1 KiB|$req|$((floor-1))|FREE
both comfortably above|$((req+GiB))|$((floor+1))|
LIST
done; done

echo "-- --env-ram-usage >= MemTotal is a hard error (not overridable), but only when it is passed explicitly"
hard="must be less than detected usable system RAM"
d=$(newdir ramhard "$FIX"/iso/*.7z); b=$(snapall "$d")
TMO=20 run_cleanser_meminfo 16777216 15000000 "${FAST[@]}" -d "$d" --env-ram-usage 16g
eq "MemTotal 16 GiB + --env-ram-usage 16g (even with --force-with-risks): exit 1" 1 "$RC"; out_has "  ... with the hard-rejection message" "$hard"
eq "  ... and nothing is touched" "$b" "$(snapall "$d")"
TMO=20 run_cleanser_meminfo 16075940 15000000 "${FAST[@]}" -d "$d" --env-ram-usage 16g
eq "MemTotal 15.33 GiB + 16g: exit 1" 1 "$RC"
TMO=20 run_cleanser_meminfo 65536 50000 "${FAST[@]}" -d "$d" --env-ram-usage 128m
eq "MemTotal 64 MiB + 128m: exit 1" 1 "$RC"
TMO=3 run_cleanser_meminfo 16777216 15000000 "${FAST[@]}" -d "$d" --env-ram-usage 15g;  out_lacks "MemTotal 16 GiB + 15g: not hard-rejected" "$hard"
TMO=3 run_cleanser_meminfo 2097152 1800000 "${FAST[@]}" -d "$d";                         out_lacks "MemTotal 2 GiB + default 3g (flag not passed): not hard-rejected" "$hard"
TMO=20 run_cleanser_meminfo 4194304 3000000 --ram-usage-guide --env-ram-usage 1024g;      eq "--ram-usage-guide --env-ram-usage 1024g works on a small host (exempt)" 0 "$RC"
