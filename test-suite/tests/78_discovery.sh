#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# v2.5.5-v2.5.7: the numbered archive lists (name on one line, size on the next, aligned to the number width), the notice for
# files the script ignores (.zip, .rar, .wim, tar/compressed files, split volumes) with the pointer to the README, and the
# wording of --help / --version. The lists are printed before any archive is opened, so most checks use empty or sparse
# files with an exact size (they make the run stop in Stage 1, which is irrelevant here).
export PATH="$SHIMS/nproc-gnu:$PATH" TRUE_CPUS=8
VO=(-y -t first --force-with-risks --no-redump-verification --validate-only)
mkfake() { truncate -s "$3" "$1/$2"; }                       # mkfake <dir> <name> <bytes>
list_block() { strip < "$OUT" | awk -v h="$1" 'index($0,h)==1{f=1} f && /^--------------------/{exit} f'; }   # from the header line to the dashes
line_of() { strip < "$OUT" | grep -anE -- "$1" | head -1 | cut -d: -f1; }

echo "-- archive list: numbered, one size line per archive, exact units"
d=$(newdir ls1); mkfake "$d" "Game A (USA).7z" 0; mkfake "$d" "Game B (USA).7z" 1048576; mkfake "$d" "Game C (USA).7z" 1610612736
b=$(snapall "$d"); run_cleanser "${VO[@]}" -d "$d"
exp=$'Archives found (3):\n  1. Game A (USA).7z\n       (0.00 MiB / 0.00 GiB)\n  2. Game B (USA).7z\n       (1.00 MiB / 0.00 GiB)\n  3. Game C (USA).7z\n       (1536.00 MiB / 1.50 GiB)\n\nTotal Archive Size: 1.50 GiB'
eq "0 B, 1 MiB and 1.5 GiB: the whole list block, byte for byte" "$exp" "$(list_block 'Archives found')"
eq "  nothing is modified" "$b" "$(snapall "$d")"

d=$(newdir ls2); for i in $(seq 1 12); do mkfake "$d" "Game $i (USA).7z" 1048576; done
run_cleanser "${VO[@]}" -d "$d"
out_has "12 archives: the header counts them" '^Archives found \(12\):$'
out_has "  number width follows the count: ' 1.' is padded to two digits" '^   1\. Game 1 \(USA\)\.7z$'
out_has "  ... also the last single digit" '^   9\. Game 9 \(USA\)\.7z$'
out_has "  ... and two-digit numbers are not padded" '^  10\. Game 10 \(USA\)\.7z$'
out_has "  ... up to the last one" '^  12\. Game 12 \(USA\)\.7z$'
out_has "  the size line is indented to the width of the number plus 6" '^        \(1\.00 MiB / 0\.00 GiB\)$'
eq "  natural order: 'Game 2' is listed before 'Game 10'" yes "$(yes_if [ "$(line_of '^   2\. Game 2 ')" -lt "$(line_of '^  10\. Game 10 ')" ])"
eq "  one size line per archive" 12 "$(strip < "$OUT" | grep -acE '^        \(1\.00 MiB / 0\.00 GiB\)$')"
out_has "  the total (12 MiB)" '^Total Archive Size: 0\.01 GiB$'

d=$(newdir ls3); for n in '100% %s (USA).7z' '-dash (USA).7z' "quote'n (USA).7z" 'Pokémon (USA).7z'; do mkfake "$d" "$n" 2097152; done
run_cleanser "${VO[@]}" -d "$d"
has_entry() { strip < "$OUT" | NAME="$1" awk '{ sub(/^ +[0-9]+\. /, ""); if ($0 == ENVIRON["NAME"]) f=1 } END{ exit !f }'; }   # a list entry with exactly this name
for n in '100% %s (USA).7z' '-dash (USA).7z' "quote'n (USA).7z" 'Pokémon (USA).7z'; do eq "name printed verbatim, as a list entry: $n" yes "$(yes_if has_entry "$n")"; done
eq "  every one of them has its size line" 4 "$(strip < "$OUT" | grep -acF '(2.00 MiB / 0.00 GiB)')"

echo "-- one rounding rule: the list and the totals round the same bytes the same way (exact half-way sizes, awk %.2f)"
# 128 MiB = 0.125 GiB, 640 MiB = 0.625 GiB, 1152 MiB = 1.125 GiB: exactly half-way, so a different rule in the list and in the total shows up here
for spec in "134217728:128.00:0.12" "671088640:640.00:0.62" "1207959552:1152.00:1.12"; do
  IFS=: read -r sz mib gib <<<"$spec"
  d=$(newdir "tie-$sz"); mkfake "$d" "Tie Game (USA).7z" "$sz"; run_cleanser "${VO[@]}" -d "$d"
  out_has "$mib MiB: the list line says $gib GiB" "^       \\($mib MiB / $gib GiB\\)\$"
  out_has "  and 'Total Archive Size' says the same $gib GiB" "^Total Archive Size: $gib GiB\$"
done
d=$(newdir tie-mib); mkfake "$d" "Tie Game (USA).7z" 229769216; run_cleanser "${VO[@]}" -d "$d"     # 219.125 MiB
out_has "219.125 MiB rounds like awk %.2f does (half to even), not half up" '^       \(219\.12 MiB / 0\.21 GiB\)$'

echo "-- a long list: the number width follows the count and the sizes stay in order (they are read in several batches)"
# 1300 long names (~230 KB of arguments, more than one batch) with distinct sizes: entry N is exactly N MiB
d=$(newdir ls5); pad=$(printf 'x%.0s' $(seq 1 100))
for i in $(seq 1 1300); do mkfake "$d" "$(printf 'Game %04d %s (USA).7z' "$i" "$pad")" $((i * 1048576)); done
run_cleanser "${VO[@]}" -d "$d"
out_has "1300 archives: the header counts them" '^Archives found \(1300\):$'
eq "  1300 entries" 1300 "$(strip < "$OUT" | grep -acE '^ +[0-9]+\. Game [0-9]{4} x+ \(USA\)\.7z$')"
out_has "  width 4: ' 1.' is padded to four digits" "^     1\\. Game 0001 x+ \\(USA\\)\\.7z\$"
out_has "  ... and the last entry is not" "^  1300\\. Game 1300 x+ \\(USA\\)\\.7z\$"
for n in 1 640 1000 1300; do
  line=$(strip < "$OUT" | grep -aA1 -E "^ +$n\\. Game $(printf '%04d' "$n") x+ " | tail -n 1 | sed 's/^ *//')
  case $n in 1) want='(1.00 MiB / 0.00 GiB)';; 640) want='(640.00 MiB / 0.62 GiB)';; 1000) want='(1000.00 MiB / 0.98 GiB)';; 1300) want='(1300.00 MiB / 1.27 GiB)';; esac
  eq "  entry $n carries its own size (read in the right order)" "$want" "$line"
done
out_has "  total of 1 + 2 + ... + 1300 MiB" '^Total Archive Size: 825\.83 GiB$'

echo "-- archive lists with real archives: found / already exist / remaining"
d=$(newdir ls4 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"
run_cleanser "${VO[@]}" -d "$d"
eq "run succeeds: exit 0" 0 "$RC"
out_has "found: header" '^Archives found \(2\):$'
out_has "  1. Second Game" '^  1\. Second Game \(USA\)\.7z$'
out_has "  2. Test Game" '^  2\. Test Game \(USA\)\.7z$'
dup=$(strip < "$OUT" | grep -aA2 'The following archives already exist in' | sed 's/^ *//' | paste -sd'|')
eq "already exist: warning + numbered entry + size line" yes "$(yes_if grep -qE 'WARNING: The following archives already exist in ".*PS2-Games" \(1\):\|1\. Test Game \(USA\)\.7z\|\([0-9]+\.[0-9]{2} MiB / [0-9]+\.[0-9]{2} GiB\)$' <<<"$dup")"
out_has "remaining: header" '^Remaining archives to process \(1\):$'
out_has "  only the game that is not a duplicate" '^  1\. Second Game \(USA\)\.7z$'
out_has "  its total" '^Total Remaining Archive Size: [0-9]+\.[0-9]{2} GiB$'
eq "every entry has a size line (found 2 + already exist 1 + remaining 1)" 4 "$(strip < "$OUT" | grep -acE '^       \([0-9]+\.[0-9]{2} MiB / [0-9]+\.[0-9]{2} GiB\)$')"
out_lacks "the old one-line format 'name.7z (x MiB / y GiB)' is gone" '\.7z \([0-9.]+ MiB'

echo "-- files that are not .7z are ignored, with a notice and a pointer to the README"
NOTE_TAIL='\(only single-volume \.7z archives are supported; convert other formats to \.7z first, see README\.md\)\.$'
# 7 files + 1 symlink that must be counted; a directory called *.zip, a zip inside a sub-directory and non-archive files must not be
d=$(newdir ig1 "$FIX"/iso/*.7z)
for f in A.zip B.RAR C.7z.001 D.part1.rar E.tar.gz F.r00 G.z01; do echo x > "$d/$f"; done; ln -s A.zip "$d/link.zip"
mkdir "$d/Dir.zip" "$d/sub"; echo x > "$d/sub/inner.zip"; for f in notes.txt dump.dat disc.iso track.bin track.cue run.sh README.md extra.jxl manual.pdf; do echo x > "$d/$f"; done
b=$(snapctime "$d"); run_cleanser "${VO[@]}" -d "$d"
eq "mixed directory: exit 0" 0 "$RC"
out_has "  7 files + 1 symlink counted, plural wording, quotes the directory, ends with the README pointer" "^Notice: Ignored 8 non-\\.7z or split archive files in \".*\" $NOTE_TAIL"
out_has "  the valid archive is still processed" '^Archives found \(1\):$'
out_lacks "  there is no 'No .7z archives found'" 'No \.7z archives found'
eq "  nothing is modified" "$b" "$(snapctime "$d")"

d=$(newdir ig2 "$FIX"/iso/*.7z); echo x > "$d/Only.zip"; run_cleanser "${VO[@]}" -d "$d"
out_has "exactly one: singular wording ('1 ... file in')" "^Notice: Ignored 1 non-\\.7z or split archive file in \".*\" $NOTE_TAIL"

d=$(newdir ig3 "$FIX"/iso/*.7z); for f in notes.txt dump.dat disc.iso track.bin track.cue run.sh README.md extra.jxl manual.pdf data.json archive.zip.txt backup.7z.bak partial.7z.part; do echo x > "$d/$f"; done
run_cleanser "${VO[@]}" -d "$d"; eq "only non-archive files next to the game: exit 0" 0 "$RC"; out_lacks "  no notice (none of them is an archive)" 'Notice: Ignored'

d=$(newdir ig4 "$FIX"/iso/*.7z); ln -s "Test Game (USA).7z" "$d/Linked (USA).7z"
run_cleanser "${VO[@]}" -d "$d"
out_has "a symlinked .7z keeps its own notice" '^Notice: Ignored 1 symlinked \.7z file in ".*" \(symlinks are skipped for safety\)\.$'
out_lacks "  and is not counted as an unsupported archive" 'non-\.7z or split'

# every extension the script looks for (and both letter cases), in one directory: the count must match
EXTS=(zip rar wim tar gz tgz bz2 tbz tbz2 xz txz zst tzst lz lz4 lzma lzh lha cab arj ace 7z.001 zip.001 rar.001 z01 r00 z99 r99)
d=$(newdir ig5 "$FIX"/iso/*.7z); i=0; for e in "${EXTS[@]}"; do i=$((i+1)); echo x > "$d/low$i.$e"; echo x > "$d/UP$i.$(printf '%s' "$e" | tr '[:lower:]' '[:upper:]')"; done
n=$(( ${#EXTS[@]} * 2 )); run_cleanser "${VO[@]}" -d "$d"
out_has "all ${#EXTS[@]} extensions, lower and upper case: $n files are counted" "^Notice: Ignored $n non-\\.7z or split archive files in "

echo "-- no .7z archives at all"
d=$(newdir ig6); echo x > "$d/Game.zip"; echo x > "$d/Game.rar"; b=$(snapctime "$d"); run_cleanser "${VO[@]}" -d "$d"
eq "only unsupported files: exit 0" 0 "$RC"
out_has "  the notice" "^Notice: Ignored 2 non-\\.7z or split archive files in \".*\" $NOTE_TAIL"
out_has "  'No .7z archives found'" '^No \.7z archives found in ".*"\.$'
out_has "  the conversion pointer" '^Convert non-\.7z or split game archives to single-volume \.7z archives first \(see README\.md for PeaZip Store-mode conversion steps\)\.$'
eq "  in this order: notice, 'No .7z archives found', pointer" yes "$(yes_if [ "$(line_of '^Notice: Ignored')" -lt "$(line_of '^No \.7z archives found')" ] && [ "$(line_of '^No \.7z archives found')" -lt "$(line_of '^Convert non-')" ])"
eq "  nothing is modified" "$b" "$(snapctime "$d")"
d=$(newdir ig7); b=$(snapctime "$d"); run_cleanser "${VO[@]}" -d "$d"
eq "empty directory: exit 0" 0 "$RC"; out_has "  'No .7z archives found'" '^No \.7z archives found in ".*"\.$'
out_lacks "  no notice and no conversion pointer" 'Notice: Ignored|Convert non-'
eq "  nothing is modified" "$b" "$(snapctime "$d")"

echo "-- a real run leaves the ignored files alone"
d=$(newdir ig8 "$FIX"/iso/*.7z); echo "zip data" > "$d/Other.zip"; echo "rar data" > "$d/Other.rar"; mkdir "$d/sub"; echo x > "$d/sub/Inner.zip"
ig_before=$(cd "$d" && stat -c '%n %s %Y' Other.zip Other.rar sub/Inner.zip)
run_cleanser -y -t first --force-with-risks --no-redump-verification --no-output-archives-test -d "$d"
eq "run with ignored files next to a game: exit 0" 0 "$RC"; out_has "  the notice is shown" '^Notice: Ignored 2 non-\.7z or split archive files in '
eq "  the ignored files are untouched (name, size, mtime)" "$ig_before" "$(cd "$d" && stat -c '%n %s %Y' Other.zip Other.rar sub/Inner.zip)"
eq "  the game was processed into PS2-Games" yes "$(yes_if [ -f "$d/PS2-Games/Test Game (USA).7z" ])"
eq "  nothing ignored was moved into PS2-Games or Skipped-PS2-Game-Archives" 0 "$(find "$d/PS2-Games" "$d/Skipped-PS2-Game-Archives" -type f ! -name '*.7z' 2>/dev/null | wc -l | tr -d ' ')"

echo "-- help and version text"
h=$("$BASH_BIN" "$SCRIPT" --help); v=$("$BASH_BIN" "$SCRIPT" --version)
eq "--help: 'single-volume, unencrypted .7z input archives'" yes "$(yes_if has "$h" 'Only single-volume, unencrypted .7z input archives are accepted')"
eq "--help: names the formats that are ignored, split volumes and PeaZip Store mode" yes "$(yes_if has "$h" '.zip, .rar, .wim, .tar/.gz/.bz2/.xz/.zst, and split volumes')"
eq "--help: ... PeaZip Store mode" yes "$(yes_if has "$h" 'PeaZip Store mode')"
eq "--help: no 'single-file' wording (a game archive holds several files)" no "$(yes_if has "$h" 'single-file')"
eq "--help: documentation heading followed by an https URL to the README" yes "$(yes_if grep -qE '^  https://[^ ]+/README\.md$' <<<"$(printf '%s\n' "$h" | grep -A1 '^Documentation (README):$' | tail -n 1)")"
eq "--version: repository line with an https URL" yes "$(yes_if grep -qE '^Repository: https://[^ ]+$' <<<"$v")"
eq "no markdown link syntax in --help or --version" 0 "$(printf '%s\n%s\n' "$h" "$v" | grep -cE '\]\(|\[https?://')"
