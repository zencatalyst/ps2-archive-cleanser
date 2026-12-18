#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
d=$(newdir cli "$FIX"/iso/*.7z)
before=$(snapall "$d")
untouched() { [ "$before" = "$(snapall "$d")" ]; }

echo "-- option contract: every one of these must exit 1 and leave the directory untouched"
while IFS= read -r line; do
  [ -z "$line" ] && continue
  read -ra args <<< "$line"
  run_cleanser "${args[@]}" -d "$d"
  if [ "$RC" = 1 ] && untouched; then ok "reject: $line"; else bad "reject: $line" "rc=$RC untouched=$(untouched && echo yes || echo NO)"; fi
done <<'LIST'
-y
-t first
--display-hash SHA-1
--skip-existing
--force-with-risks
-y -t first --redump-verification --no-redump-verification
-y -t first --skip-existing --overwrite-existing
-y -t first --output-archives-test --no-output-archives-test
-y -t first --input-archives-test --no-input-archives-test
-y --validate-only
-y -t first --integrity-test
-y -t first --no-integrity-test
--integrity-test
--no-integrity-test
--validate-only
--output-archives-test
--no-output-archives-test
--input-archives-test
--no-input-archives-test
-y -t first --display-hash MD5
-y -t 2013-12-31T23:59:59Z
-y -t bogus
--foo
-y -t first --compression-threads
--env-ram-usage 64m
--env-ram-usage 2000g
--env-ram-usage 3
-y -t first --ramdisk-dir /nonexistent_dir_ps2ct
-y -t first extra_positional
LIST
nonram=$ROOT
if [ "$(stat -f -c %T "$nonram" 2>/dev/null)" != tmpfs ] && [ "$(stat -f -c %T "$nonram" 2>/dev/null)" != ramfs ]; then
  run_cleanser -y -t first --ramdisk-dir "$nonram" -d "$d"
  if [ "$RC" = 1 ] && untouched; then ok "reject: --ramdisk-dir on a non-ramdisk directory"; else bad "reject: --ramdisk-dir on a non-ramdisk directory" "rc=$RC"; fi
else skip "reject: --ramdisk-dir on a non-ramdisk directory" "the package directory is itself on a ramdisk"; fi

echo "-- -d validation"
for t in /nonexistent_dir_ps2ct / ; do
  run_cleanser "${FAST[@]}" -d "$t"; eq "-d $t is rejected (exit 1)" 1 "$RC"
done
ln -sfn / "$WORK/slash_link"; run_cleanser "${FAST[@]}" -d "$WORK/slash_link"; eq "-d <symlink to /> is rejected (exit 1)" 1 "$RC"

echo "-- pre-scan options win over everything else (exit 0)"
for a in "-h" "-v" "--ram-usage-guide" "-y --bogus -h" "--bogus --ram-usage-guide" "-h --compression-threads 99"; do
  read -ra args <<< "$a"; run_cleanser "${args[@]}"; eq "[$a] exits 0" 0 "$RC"
done

echo "-- --compression-threads: overflow and invalid values (both '--opt v' and '--opt=v' forms)"
for v in 18446744073709551620 99999999999999999999 18446744073709551616 100 04 08 0 2 3 5 7 34 36 64 -4 4.0 0x4 abc "" " 4" "4 " 1e1; do
  for form in sep eq; do
    if [ $form = sep ]; then run_cleanser "${FAST[@]}" -d "$d" --compression-threads "$v"; else run_cleanser "${FAST[@]}" -d "$d" "--compression-threads=$v"; fi
    if [ "$RC" = 1 ] && untouched && strip < "$OUT" | grep -aqE "Invalid value|requires an argument"; then ok "threads=[$v] ($form) rejected"; else bad "threads=[$v] ($form) rejected" "rc=$RC"; fi
  done
done
interactive_rc() { "$BASH_BIN" "$SCRIPT" -d "$d" --compression-threads 99999999999999999999 < /dev/null > /dev/null 2>&1; echo $?; }
eq "overflow value is also rejected without -y (interactive mode)" 1 "$(interactive_rc)"
for v in 4 6 32; do
  e=$(newdir cli_ok "$FIX"/iso/*.7z); TMO=8 run_cleanser "${FAST[@]}" -d "$e" --compression-threads $v
  out_has "valid --compression-threads $v is accepted" "Compression threads: $v "
done

echo "-- --env-ram-usage validation"
for v in 64m 127m 1025g 1048577m 2000g 3 3gb g m 0g 0m 03g -1g 1.5g 0x10g abc "" 99999999999999999999g 18446744073709551616m; do
  run_cleanser --ram-usage-guide --env-ram-usage "$v"; r1=$RC
  run_cleanser "${FAST[@]}" -d "$d" --env-ram-usage "$v"
  if [ "$r1" = 1 ] && [ "$RC" = 1 ] && untouched; then ok "env-ram-usage=[$v] rejected (guide and run)"; else bad "env-ram-usage=[$v] rejected" "guide rc=$r1, run rc=$RC"; fi
done
for v in 128m 1g 1024G 512M; do run_cleanser --ram-usage-guide --env-ram-usage "$v"; eq "guide accepts --env-ram-usage $v" 0 "$RC"; done
