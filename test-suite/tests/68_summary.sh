#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# The "Run Configuration Summary" printed right before the batch starts must describe what is really going to happen.
GiB=1048576
z() { local c=$(( $1 / 2 )); local o=$(( c + c / 8 + 1 )); echo $(( c * 5248512 + o * 524800 )); }
f2() { awk -v k="$1" 'BEGIN{printf "%.2f", k/1048576}'; }
# the script rounds each addend and the total to 2 decimals independently; "=" if the rounded addends add up, "~" if they drift by 0.01
brk() { # env_kb z_kb extra_kb  -> "<env> + <7z> [+ <extra>] <op> <total>"
  awk -v e="$1" -v z="$2" -v x="$3" 'function r(k){return int(k*100/1048576+0.5)} BEGIN{
    se=r(e); sz=r(z); sx=(x>0)?r(x):0; st=r(e+z+x); op=(se+sz+sx==st)?"=":"~";
    if (x>0) printf "%d.%02d + %d.%02d + %d.%02d %s %d.%02d", se/100,se%100, sz/100,sz%100, sx/100,sx%100, op, st/100,st%100;
    else     printf "%d.%02d + %d.%02d %s %d.%02d", se/100,se%100, sz/100,sz%100, op, st/100,st%100 }'; }
brkre() { brk "$@" | sed 's/ + / \\+ /g'; }   # the same text, escaped for use inside a regular expression
export PATH="$SHIMS/nproc-gnu:$PATH" TRUE_CPUS=8

in_order() { local f=$1; shift; local last=0 n; for p in "$@"; do n=$(grep -n -m1 -- "$p" <(tail -n +$((last+1)) "$f") | cut -d: -f1); [ -n "$n" ] || return 1; last=$((last+n)); done; }

echo "-- -y mode: defaults"
d=$(newdir sm_def "$FIX"/iso/*.7z); sz=$(stat -c %s "$FIX"/iso/*.7z)
run_cleanser "${FAST[@]}" -d "$d"
eq "run succeeds" 0 "$RC"
strip < "$OUT" > "$WORK/sm.txt"
eq "the summary block is printed exactly once" 1 "$(grep -c 'Run Configuration Summary:' "$WORK/sm.txt")"
if in_order "$WORK/sm.txt" "Run Configuration Summary:" "Starting batch operation" "Processing:"; then ok "the summary comes before 'Starting batch operation' and before any processing"; else bad "summary position"; fi
OUT=$WORK/sm.txt
out_has "target directory (quoted)" "Target directory: +\"$d\"\$"
out_has "archive count and size" "Archives to process: 1 \($(f2 "$sz") MiB total\)"
out_has_disk "storage mode: disk"    "Storage mode: +Disk \(\"$d\"\)"
Z=$(z 4)
out_has "compression line (4 threads)" "Compression: +LZMA2 \(-md=512m, -mmt=4; 7z RAM <= $(f2 "$Z") GiB, -mmemuse=$((Z/1024))m\)"
out_has_disk "environment RAM and required usable RAM" "Environment RAM: +3.00 GiB \(required usable RAM: $(brkre $((3*GiB)) "$Z" 0) GiB\)"
out_has "redump verification disabled" "Redump verification: +Disabled"
out_has "no duplicates"          "Duplicate handling: +None found"
out_has "output archive test disabled (--no-output-archives-test)" "Output archive test: +Disabled"
out_has "input archive test not run (default)" "Input archive test: +Not run"
out_has "default display hash"   "Display hash: +SHA-1"

echo "-- -y mode: --compression-threads 8, --env-ram-usage 512m, custom timestamp, --display-hash, --ramdisk-dir, duplicate skipped"
if need_shm "summary with a ramdisk"; then
  d=$(newdir sm_opts "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; rm -rf "$SHM/smrd"; mkdir "$SHM/smrd"
  sz2=$(stat -c %s "$FIX"/iso2/*.7z)
  run_cleanser -y -t 2020-05-17T12:00:00+09:00 --force-with-risks --no-redump-verification --no-output-archives-test --ramdisk-dir "$SHM/smrd" --compression-threads 8 --env-ram-usage 512m --display-hash SHA3-512 -d "$d"
  eq "run succeeds" 0 "$RC"; strip < "$OUT" > "$WORK/sm.txt"; OUT=$WORK/sm.txt; Z=$(z 8)
  out_has "archive count excludes the skipped duplicate" "Archives to process: 1 \($(f2 "$sz2") MiB total\)"
  out_has_disk "storage mode: disk + ramdisk-dir" "Storage mode: +Disk \+ --ramdisk-dir \(\"$SHM/smrd/temporary-extracted-archives\"\)"
  out_has "compression line (8 threads)" "-mmt=8; 7z RAM <= $(f2 "$Z") GiB, -mmemuse=$((Z/1024))m\)"
  out_has_disk "environment RAM 0.50 and required usable RAM (+8 GiB for the ramdisk)" "Environment RAM: +0.50 GiB \(required usable RAM: $(brkre $((GiB/2)) "$Z" $((8*GiB))) GiB\)"
  out_has "base timestamp in local time and UTC" "Base timestamp: +2020-05-17 12:00:00 \(UTC\+09:00\) \[2020-05-17 03:00:00 UTC\]"
  out_has "skipped duplicate (announced, not yet moved)" "Duplicate handling: +Skip 1 existing archive \(will be moved to Skipped-PS2-Game-Archives/\)"
  eq "  ... and it is moved only after the batch starts" yes "$([ -f "$d/Skipped-PS2-Game-Archives/Test Game (USA).7z" ] && echo yes || echo no)"
  out_has "display hash SHA3-512" "Display hash: +SHA3-512"
fi
echo "-- -y mode: ramdisk-backed target"
if need_shm "summary with a ramdisk-backed target"; then
  rm -rf "$SHM/smt"; mkdir "$SHM/smt"; cp "$FIX"/iso/*.7z "$SHM/smt/"; run_cleanser "${FAST[@]}" -d "$SHM/smt"; strip < "$OUT" > "$WORK/sm.txt"; OUT=$WORK/sm.txt; Z=$(z 4)
  out_has "storage mode: ramdisk-backed target" "Storage mode: +Ramdisk-backed target \(\"$SHM/smt\"\)"
  out_has "required usable RAM includes 24 GiB" "required usable RAM: $(brkre $((3*GiB)) "$Z" $((24*GiB))) GiB"
fi
echo "-- -y mode: Redump on, duplicate overwritten, output archive test on"
d=$(newdir sm_dat "$FIX"/iso/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"
mkdat "$d/ps2.dat" "$(rhash --crc32 --simple "$FIX/ref/Test Game (USA).iso" | cut -d' ' -f1)" "$(rhash --sha1 --simple "$FIX/ref/Test Game (USA).iso" | cut -d' ' -f1)"
run_cleanser -y -t first --force-with-risks --redump-verification --overwrite-existing -d "$d"; strip < "$OUT" > "$WORK/sm.txt"; OUT=$WORK/sm.txt
eq "run succeeds" 0 "$RC"
out_has "redump enabled with the DAT version" "Redump verification: +Enabled \(DAT version: 2026-11-01 00-00-00\)"
out_has "duplicate overwritten" "Duplicate handling: +Overwrite 1 existing archive in PS2-Games/"
out_has "output archive test enabled" "Output archive test: +Enabled \(7z t\)"

echo "-- interactive mode: the summary reflects the answers given"
d=$(newdir sm_int "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"
python3 "$ROOT/tools/pty_drive.py" --script "$SCRIPT" --dir "$d" --timeout 60 --out "$WORK/smi.out" --answer 'existing archives=s' --answer 'change the base timestamp=y' --answer 'new \(output\) archives=n' --answer 'Enter choice=3' --answer 'launch the task=n' > "$WORK/smi.prompts" 2>&1
strip < "$WORK/smi.out" > "$WORK/smi.txt"; OUT=$WORK/smi.txt
out_has "custom timestamp from the ISO prompt" "Base timestamp: +2020-05-17 12:00:00 \(UTC\+09:00\) \[2020-05-17 03:00:00 UTC\]"
out_has "duplicate skipped (answer s)" "Duplicate handling: +Skip 1 existing archive \(will be moved to Skipped-PS2-Game-Archives/\)"
out_has "output archive test disabled (answer n)" "Output archive test: +Disabled"
out_has "input archive test not run (default N)" "Input archive test: +Not run"
out_has "hash menu choice 3" "Display hash: +SHA3-512"
eq "the summary is shown right before the launch prompt" yes "$(yes_if in_order "$WORK/smi.txt" 'Run Configuration Summary:' 'Duplicate handling:' 'Display hash:' 'Output archive test:' 'Input archive test:' 'Everything set')"
eq "declining the launch prompt starts nothing" yes "$([ ! -f "$d/PS2-Games/Second Game (USA).7z" ] && echo yes || echo no)"

echo "-- the required-RAM breakdown: addends and total, and '=' versus '~' when two-decimal rounding drifts"
need_disk "required-RAM breakdown (disk mode)" || exit 0
drift=0; wrong=0; n=0
for T in 4 6 8 10 12 16 20 24 28 32; do for ek in 3g 1g 512m 128m; do
  case $ek in 3g) ev=$((3*GiB));; 1g) ev=$GiB;; 512m) ev=524288;; 128m) ev=131072;; esac
  d=$(newdir "sm_brk" "$FIX"/iso/*.7z); TMO=20 run_cleanser -y -t first --force-with-risks --no-redump-verification --no-output-archives-test --validate-only --compression-threads "$T" --env-ram-usage "$ek" -d "$d"
  got=$(strip < "$OUT" | grep -a 'Environment RAM:' | sed 's/.*required usable RAM: //; s/ GiB).*//')
  want=$(brk "$ev" "$(z "$T")" 0); n=$((n+1))
  [ "$got" = "$want" ] || { wrong=$((wrong+1)); echo "   T=$T env=$ek: got [$got] want [$want]"; }
  case $got in *"~"*) drift=$((drift+1));; esac
done; done
eq "breakdown matches an independent calculation in all $n thread/env combinations" 0 "$wrong"
if [ "$drift" -ge 1 ]; then ok "the '~' form really occurs ($drift of $n combinations drift by 0.01), and is printed exactly then"; else bad "no rounding drift case found to test '~'"; fi
