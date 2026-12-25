#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
sha1s() { grep -a '^| SHA-1' "$1" | sed 's/.*| \([0-9a-f]\{40\}\) .*/\1/'; }
manifest_of() { 7z x -so -- "$1" Verification.txt 2>/dev/null; }
in_order() { # file pattern... : each pattern must appear after the previous one
  local f=$1; shift; local last=0 n
  for p in "$@"; do n=$(grep -n -m1 -- "$p" <(tail -n +$((last+1)) "$f") | cut -d: -f1); [ -n "$n" ] || return 1; last=$((last+n)); done
}

echo "-- interactive run through a pty: prompt order and results"
d=$(newdir ia "$FIX"/iso/*.7z "$FIX"/cd/*.7z)
python3 "$ROOT/tools/pty_drive.py" --script "$SCRIPT" --dir "$d" --out "$WORK/pty.out" > "$WORK/prompts.txt" 2>&1; rc=$?
eq "interactive run exits 0" 0 "$rc"
eq "both games are in PS2-Games" "Test CD Game (USA).7z|Test Game (USA).7z" "$(ls "$d/PS2-Games" | paste -sd'|')"
if in_order "$WORK/prompts.txt" "scan for game archives" "proceed without Redump" "Do you want to proceed?" "keep working" 'create "PS2-Games"' "timestamp" "Enter choice" "new (output) archives" "input archive" "Creator's Note to" "launch the task"; then ok "prompt order: scan, Redump, proceed, keep working, create PS2-Games, timestamp, hash menu, output test, input test, Creator's Note, launch"; else bad "prompt order" "$(cut -c1-80 "$WORK/prompts.txt" | tr '\n' '|')"; fi
iso_sha=$(rhash --sha1 --simple "$FIX/ref/Test Game (USA).iso" | cut -c1-40)
cd_bin=$(rhash --sha1 --simple "$FIX/refcd/Test CD Game (USA).bin" | cut -c1-40); cd_cue=$(rhash --sha1 --simple "$FIX/refcd/Test CD Game (USA).cue" | cut -c1-40)
eq "ISO manifest SHA-1 equals an independent rhash" "$iso_sha" "$(manifest_of "$d/PS2-Games/Test Game (USA).7z" | sha1s /dev/stdin | head -1)"
eq "BIN/CUE manifest lists the independent SHA-1 of the BIN" 1 "$(manifest_of "$d/PS2-Games/Test CD Game (USA).7z" | sha1s /dev/stdin | grep -c "$cd_bin")"
eq "BIN/CUE manifest lists the independent SHA-1 of the CUE" 1 "$(manifest_of "$d/PS2-Games/Test CD Game (USA).7z" | sha1s /dev/stdin | grep -c "$cd_cue")"

echo "-- hash menu (--display-hash) against independent rhash"
for h in "SHA-1:--sha1" "SHA-512:--sha512" "SHA3-512:--sha3-512"; do
  n=${h%%:*}; o=${h##*:}; d=$(newdir hash "$FIX"/iso/*.7z)
  run_cleanser "${FAST[@]}" --display-hash "$n" -d "$d"
  shown=$(strip < "$OUT" | grep -a "\[$n: " | sed "s/.*\[$n: \([0-9a-f]*\)\].*/\1/" | head -1)
  eq "displayed $n equals rhash" "$(rhash $o --simple "$FIX/ref/Test Game (USA).iso" | cut -d' ' -f1)" "$shown"
done

echo "-- Redump DAT verification"
crc=$(rhash --crc32 --simple "$FIX/ref/Test Game (USA).iso" | cut -d' ' -f1); sha=$(rhash --sha1 --simple "$FIX/ref/Test Game (USA).iso" | cut -d' ' -f1)
d=$(newdir redump_ok "$FIX"/iso/*.7z); mkdat "$d/ps2.dat" "$crc" "$sha"
run_cleanser -y -t first --force-with-risks --redump-verification --no-output-archives-test -d "$d"
eq "matching DAT: exit 0" 0 "$RC"; out_has "matching DAT: reported as verified" "Verified game files against Redump DAT"
d=$(newdir redump_bad "$FIX"/iso/*.7z); mkdat "$d/ps2.dat" "DEADBEEF" "$sha"; b=$(snapall "$d")
run_cleanser -y -t first --force-with-risks --redump-verification --no-output-archives-test -d "$d"
eq "wrong CRC in the DAT: exit 1" 1 "$RC"; eq "wrong CRC in the DAT: nothing touched" "$b" "$(snapall "$d")"
out_has "wrong CRC: the mismatch is reported" "do not match the Redump DAT"

echo "-- timestamps"
mt() { date -u -d "@$(stat -c %Y "$1")" '+%F %T'; }
d=$(newdir ts "$FIX"/old/*.7z); run_cleanser "${FAST[@]}" -t 2020-05-17T12:00:00+02:00 -d "$d"
eq "-t ISO+02:00: exit 0" 0 "$RC"
eq "first archive = base + 2 s (UTC)" "2020-05-17 10:00:02" "$(mt "$d/PS2-Games/Old One (USA).7z")"
eq "second archive = first + 1 min" "2020-05-17 10:01:02" "$(mt "$d/PS2-Games/Old Two (USA).7z")"
eq "Verification.txt inside = base + 1 s" "2020-05-17 10:00:01" "$(TZ=UTC 7z l -slt -- "$d/PS2-Games/Old One (USA).7z" | awk '/^Path = Verification.txt/{f=1} f&&/^Modified/{print substr($3,1) " " substr($4,1,8); exit}')"
eq "the 2004 disc date inside the archive is preserved" "2004-06-15" "$(TZ=UTC 7z l -slt -- "$d/PS2-Games/Old One (USA).7z" | awk '/^Path = Old One \(USA\).iso/{f=1} f&&/^Modified/{print $3; exit}')"
out=$(manifest_of "$d/PS2-Games/Old One (USA).7z")
eq "manifest records the timezone" yes "$(yes_if has "$out" 'UTC+02:00')"
d=$(newdir ts_first "$FIX"/old/*.7z); touch -d '2021-03-04 05:06:07 UTC' "$d/Old One (USA).7z"; touch -d '2021-03-04 05:07:07 UTC' "$d/Old Two (USA).7z"
run_cleanser "${FAST[@]}" -d "$d"
eq "-t first: first archive keeps its time + 2 s" "2021-03-04 05:06:09" "$(mt "$d/PS2-Games/Old One (USA).7z")"
eq "-t first: second archive = first + 1 min" "2021-03-04 05:07:09" "$(mt "$d/PS2-Games/Old Two (USA).7z")"

echo "-- duplicates"
d=$(newdir dup "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; sz=$(stat -c %s "$d/PS2-Games/Test Game (USA).7z")
run_cleanser "${FAST[@]}" -d "$d"
eq "default: exit 0" 0 "$RC"
eq "default: the new copy is moved to Skipped-PS2-Game-Archives" "Test Game (USA).7z" "$(ls "$d/Skipped-PS2-Game-Archives" 2>/dev/null)"
eq "default: the existing archive in PS2-Games is untouched" "$sz" "$(stat -c %s "$d/PS2-Games/Test Game (USA).7z")"
eq "default: the other game is processed" yes "$([ -f "$d/PS2-Games/Second Game (USA).7z" ] && echo yes || echo no)"
d=$(newdir dup2 "$FIX"/iso/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; touch -d '2000-01-01' "$d/PS2-Games/Test Game (USA).7z"
run_cleanser "${FAST[@]}" --overwrite-existing -d "$d"
eq "--overwrite-existing: exit 0" 0 "$RC"; eq "--overwrite-existing: no Skipped directory" no "$([ -d "$d/Skipped-PS2-Game-Archives" ] && echo yes || echo no)"
eq "--overwrite-existing: the archive was replaced" no "$([ "$(mt "$d/PS2-Games/Test Game (USA).7z")" = "2000-01-01 00:00:00" ] && echo yes || echo no)"

echo "-- ramdisk modes (need /dev/shm)"
if need_shm "ramdisk modes"; then
  d=$(newdir rd "$FIX"/iso/*.7z); rm -rf "$SHM/rd1"; mkdir "$SHM/rd1"
  run_cleanser "${FAST[@]}" --ramdisk-dir "$SHM/rd1" -d "$d"
  eq "--ramdisk-dir: exit 0" 0 "$RC"; eq "--ramdisk-dir: the ramdisk is left empty" 0 "$(ls -A "$SHM/rd1" | wc -l)"
  eq "--ramdisk-dir: result is in PS2-Games" yes "$([ -f "$d/PS2-Games/Test Game (USA).7z" ] && echo yes || echo no)"
  d=$(newdir rd_t9 "$FIX"/iso/*.7z); rm -rf "$SHM/rd2"; mkdir "$SHM/rd2"
  PATH="$SHIMS/7z-tfail:$PATH" run_cleanser -y -t first --force-with-risks --no-redump-verification --ramdisk-dir "$SHM/rd2" -d "$d"
  eq "failed 7z t with a ramdisk: exit 1" 1 "$RC"
  out_has "failed 7z t: both locations are reported" "Leaving extracted files in .*/temporary-extracted-archives.* and archive in .*/temporary-processed-archives"
  out_has "failed 7z t: warns that the ramdisk keeps occupying RAM" "will continue to occupy system RAM"
  eq "failed 7z t: the extracted files are kept for inspection" yes "$([ -d "$SHM/rd2/temporary-extracted-archives/Test Game (USA)" ] && echo yes || echo no)"
  rm -rf "$SHM/tgt1"; mkdir "$SHM/tgt1"; cp "$FIX"/iso/*.7z "$SHM/tgt1/"
  run_cleanser "${FAST[@]}" -d "$SHM/tgt1"
  eq "ramdisk-backed target: exit 0" 0 "$RC"; out_has "ramdisk-backed target: warned" "is backed by a ramdisk"
  rm -rf "$SHM/tgt2" "$SHM/rd3"; mkdir "$SHM/tgt2" "$SHM/rd3"; cp "$FIX"/iso/*.7z "$SHM/tgt2/"
  run_cleanser "${FAST[@]}" --ramdisk-dir "$SHM/rd3" -d "$SHM/tgt2"
  out_has "--ramdisk-dir on the same mount as the target: warned" "same ramdisk mount"
fi
d=$(newdir collide "$FIX"/iso/*.7z); mkdir "$d/temporary-extracted-archives"; b=$(snapall "$d")
run_cleanser "${FAST[@]}" -d "$d"
eq "pre-existing staging directory: exit 1" 1 "$RC"; eq "pre-existing staging directory: nothing touched" "$b" "$(snapall "$d")"

echo "-- -d handling"
d=$(newdir pathsA "$FIX"/iso/*.7z); ln -s "$d" "$WORK/run/link1"; run_cleanser "${FAST[@]}" -d "$WORK/run/link1"
eq "-d <symlink>: processed" yes "$([ -f "$d/PS2-Games/Test Game (USA).7z" ] && echo yes || echo no)"
d=$(newdir pathsA "$FIX"/iso/*.7z); ln -sfn "$d" "$WORK/run/link1"; ln -sfn link1 "$WORK/run/link2"; run_cleanser "${FAST[@]}" -d "$WORK/run/link2"
eq "-d <symlink chain>: processed" yes "$([ -f "$d/PS2-Games/Test Game (USA).7z" ] && echo yes || echo no)"
d=$(newdir pathsB/sub "$FIX"/iso/*.7z)
( cd "$WORK/run/pathsB" && timeout 60 "$BASH_BIN" "$SCRIPT" "${FAST[@]}" -d sub > "$WORK/o" 2>&1 < /dev/null )
eq "-d <relative directory>: processed" yes "$([ -f "$d/PS2-Games/Test Game (USA).7z" ] && echo yes || echo no)"
d=$(newdir pathsC "$FIX"/iso/*.7z); ln -sfn "$d" "$WORK/run/cwdlink"
( cd "$WORK/run/cwdlink" && timeout 60 "$BASH_BIN" "$SCRIPT" "${FAST[@]}" > "$WORK/o" 2>&1 < /dev/null )
eq "no -d, cwd reached through a symlink: processed" yes "$([ -f "$d/PS2-Games/Test Game (USA).7z" ] && echo yes || echo no)"
d=$(newdir pathsD/cd1/inner "$FIX"/iso/*.7z); mkdir -p "$WORK/run/pathsD/decoy/cd1/inner"
( cd "$WORK/run/pathsD" && CDPATH="$WORK/run/pathsD/decoy:." timeout 60 "$BASH_BIN" "$SCRIPT" "${FAST[@]}" -d cd1/inner > "$WORK/o" 2>&1 < /dev/null )
eq "CDPATH with a decoy directory first: the right directory is used" yes "$([ -f "$d/PS2-Games/Test Game (USA).7z" ] && echo yes || echo no)"

echo "-- page-cache eviction helper"
fn="$WORK/dfc.txt"; awk '/^drop_file_cache\(\) \{/{p=1} p{print} p&&/^}/{exit}' "$SCRIPT" > "$fn"
if [ "${WORK_ON_RAM:-0}" = 1 ]; then skip "page-cache eviction helper" "RAM-backed work directory (tmpfs pages cannot be evicted)"
elif [ -s "$fn" ] && grep -q '^Cached:' /proc/meminfo; then
  f="$WORK/cache.bin"; head -c 200000000 /dev/urandom > "$f"; sync; cat "$f" > /dev/null
  cached() { awk '/^Cached:/{print int($2/1024)}' /proc/meminfo; }
  a=$(cached); "$BASH_BIN" -c ". '$fn'; drop_file_cache '$f'"; b=$(cached); rm -f "$f"
  if [ $((a-b)) -ge 100 ]; then ok "drop_file_cache frees most of a 190 MiB file from the page cache (freed $((a-b)) MiB)"; else bad "drop_file_cache frees the page cache" "freed only $((a-b)) MiB"; fi
else skip "page-cache eviction helper" "helper or /proc/meminfo Cached not available"; fi
