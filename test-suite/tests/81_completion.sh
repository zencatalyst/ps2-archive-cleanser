#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# v2.6.0: Bash completion. The script has a hidden pre-scan option --_complete-flags that prints every public option, one
# per line (it is not in --help and not in its own output); completions/ps2_archive_cleanser.sh calls it, so the list is kept in
# one place, and completes the values of the options that take one. These tests keep the list in step with --help and
# exercise the completion function with a pretend command line (COMP_WORDS / COMP_CWORD).
COMP="$(dirname "$SCRIPT")/completions/ps2_archive_cleanser.sh"
cd "$WORK" || exit 1
mkdir -p "$WORK/flags"
"$BASH_BIN" "$SCRIPT" --help | grep -a -E '^  -' | grep -a -o -E -- '(^|[ ,])--?[A-Za-z][A-Za-z0-9-]*' | tr -d ' ,' | LC_ALL=C sort -u > "$WORK/flags/help.txt"
"$BASH_BIN" "$SCRIPT" --_complete-flags > "$WORK/flags/raw.txt" 2> "$WORK/flags/err.txt"; rc=$?
LC_ALL=C sort -u "$WORK/flags/raw.txt" > "$WORK/flags/comp.txt"

echo "-- --_complete-flags"
eq "--_complete-flags: exit 0, nothing on stderr" "0 0" "$rc $(wc -c < "$WORK/flags/err.txt" | tr -d ' ')"
check "the flags it prints are exactly the options in --help" cmp -s "$WORK/flags/help.txt" "$WORK/flags/comp.txt"
eq "  one flag per line, no duplicates" 0 "$(sort "$WORK/flags/raw.txt" | uniq -d | wc -l | tr -d ' ')"
eq "  there are options to complete (a sanity floor)" yes "$(yes_if [ "$(wc -l < "$WORK/flags/comp.txt")" -ge 25 ])"
eq "  every line looks like an option" 0 "$(grep -a -c -v -E '^--?[A-Za-z][A-Za-z0-9-]*$' "$WORK/flags/raw.txt")"
eq "the hidden option is not advertised in --help" 0 "$("$BASH_BIN" "$SCRIPT" --help | grep -a -c -- '_complete')"
eq "  and not in its own output" 0 "$(grep -a -c -- '_complete' "$WORK/flags/raw.txt")"
bad_flags=""
while read -r f; do
  case $f in -h|--help|-v|--version|--ram-usage-guide) continue;; esac
  out=$(timeout 20 "$BASH_BIN" "$SCRIPT" "$f" < /dev/null 2>&1 | head -5)
  case $out in *"Unknown argument"*) bad_flags="$bad_flags $f";; esac
done < "$WORK/flags/comp.txt"
eq "the parser knows every flag it lists (none is an 'Unknown argument')" "" "$bad_flags"

echo "-- the completion script"
if [ ! -r "$COMP" ]; then skip "completion function tests" "no completions/ps2_archive_cleanser.sh next to the script"; exit 0; fi
CD="$WORK/compdir"; rm -rf "$CD"; mkdir -p "$CD/dirA" "$CD/dirB" "$CD/dirC with space"; echo x > "$CD/note.txt"; echo x > "$CD/other.txt"
cp "$SCRIPT" "$CD/ps2_archive_cleanser.sh"; chmod +x "$CD/ps2_archive_cleanser.sh"
# a second tree for the command written as ~/..., quoted, or with escaped spaces (kept apart so it does not show up in the directory completions)
CD2="$WORK/compdir2"; rm -rf "$CD2"; mkdir -p "$CD2/home/bin" "$CD2/dir with space"; cp "$SCRIPT" "$CD2/home/bin/ps2_archive_cleanser.sh"; cp "$SCRIPT" "$CD2/dir with space/ps2_archive_cleanser.sh"; chmod +x "$CD2/home/bin/ps2_archive_cleanser.sh" "$CD2/dir with space/ps2_archive_cleanser.sh"
# comp <index of the word being completed> <words...>: the completions, one per line, sorted (C locale)
comp() {
  local idx=$1; shift
  ( cd "$CD" && IDX=$idx HOME="$CD2/home" PATH="$CD:$PATH" "$BASH_BIN" -c 'source "$1"; shift; COMP_WORDS=("$@"); COMP_CWORD=$IDX; COMP_LINE="${COMP_WORDS[*]}"; COMP_POINT=${#COMP_LINE}; _ps2_archive_cleanser_completions; [ ${#COMPREPLY[@]} -gt 0 ] && printf "%s\n" "${COMPREPLY[@]}" | LC_ALL=C sort' _ "$COMP" "$@" 2>&1 )
}
nl=$'\n'
eq "an option prefix: --comp" "--compression-threads" "$(comp 1 ./ps2_archive_cleanser.sh --comp)"
eq "  --ram gives the two options that start with it" "--ram-usage-guide${nl}--ramdisk-dir" "$(comp 1 ./ps2_archive_cleanser.sh --ram)"
eq "  a bare '-' offers every flag of --_complete-flags" "$(cat "$WORK/flags/comp.txt")" "$(comp 1 ./ps2_archive_cleanser.sh -)"
eq "  an empty word offers every flag" "$(cat "$WORK/flags/comp.txt")" "$(comp 1 ./ps2_archive_cleanser.sh "")"
eq "  after other options: -y -t first --v" "--validate-only${nl}--version" "$(comp 4 ./ps2_archive_cleanser.sh -y -t first --v)"
eq "  a word that is not an option: nothing" "" "$(comp 1 ./ps2_archive_cleanser.sh abc)"
eq "-t completes 'first'" "first" "$(comp 2 ./ps2_archive_cleanser.sh -t f)"
eq "--timestamp completes 'first'" "first" "$(comp 2 ./ps2_archive_cleanser.sh --timestamp "fi")"
eq "--display-hash S" "SHA-1${nl}SHA-512${nl}SHA3-512" "$(comp 2 ./ps2_archive_cleanser.sh --display-hash S)"
eq "--display-hash with an empty word offers all six values" "1${nl}2${nl}3${nl}SHA-1${nl}SHA-512${nl}SHA3-512" "$(comp 2 ./ps2_archive_cleanser.sh --display-hash "")"
eq "--compression-threads 1" "10${nl}12${nl}14${nl}16${nl}18" "$(comp 2 ./ps2_archive_cleanser.sh --compression-threads 1)"
eq "--compression-threads with an empty word: the 15 even values 4 to 32" "4 6 8 10 12 14 16 18 20 22 24 26 28 30 32" "$(comp 2 ./ps2_archive_cleanser.sh --compression-threads "" | LC_ALL=C sort -n | tr '\n' ' ' | sed 's/ $//')"
eq "--compression-threads=2 (one word with '=')" "--compression-threads=20${nl}--compression-threads=22${nl}--compression-threads=24${nl}--compression-threads=26${nl}--compression-threads=28" "$(comp 1 ./ps2_archive_cleanser.sh --compression-threads=2)"
eq "--compression-threads = 2 ('=' as a separate word)" "20${nl}22${nl}24${nl}26${nl}28" "$(comp 3 ./ps2_archive_cleanser.sh --compression-threads = 2)"
eq "--env-ram-usage 1" "1g" "$(comp 2 ./ps2_archive_cleanser.sh --env-ram-usage 1)"
eq "-d dir: directories only, names with spaces stay one entry" "dirA${nl}dirB${nl}dirC with space" "$(comp 2 ./ps2_archive_cleanser.sh -d dir)"
eq "--target-dir=dir (keeps the prefix)" "--target-dir=dirA${nl}--target-dir=dirB${nl}--target-dir=dirC with space" "$(comp 1 ./ps2_archive_cleanser.sh --target-dir=dir)"
eq "--ramdisk-dir with an empty word: directories, not files" "dirA${nl}dirB${nl}dirC with space" "$(comp 2 ./ps2_archive_cleanser.sh --ramdisk-dir "")"
eq "--creator-note-file no: files" "note.txt" "$(comp 2 ./ps2_archive_cleanser.sh --creator-note-file no)"
eq "--creator-note-file with an empty word: files and directories" "dirA${nl}dirB${nl}dirC with space${nl}note.txt${nl}other.txt${nl}ps2_archive_cleanser.sh" "$(comp 2 ./ps2_archive_cleanser.sh --creator-note-file "")"
eq "--creator-note takes free text: nothing is offered" "" "$(comp 2 ./ps2_archive_cleanser.sh --creator-note "")"
eq "  not even for a value that starts with '-'" "" "$(comp 2 ./ps2_archive_cleanser.sh --creator-note -)"
eq "the command found through PATH (ps2_archive_cleanser.sh --val)" "--validate-only" "$(comp 1 ps2_archive_cleanser.sh --val)"
eq "the command given with an absolute path" "--validate-only" "$(comp 1 "$CD/ps2_archive_cleanser.sh" --valid)"
eq "a command that does not exist: nothing, and no error text" "" "$(comp 1 ./does_not_exist.sh --val)"
echo "-- v2.7.x: '=' after an option that takes no value, and the command written as ~/..., quoted, or with escaped spaces"
eq "--validate-only= : nothing is offered (it does not fall through to all flags)" "" "$(comp 1 ./ps2_archive_cleanser.sh --validate-only=)"
eq "--validate-only = (split words): nothing is offered" "" "$(comp 3 ./ps2_archive_cleanser.sh --validate-only = "")"
eq "-y= : nothing is offered" "" "$(comp 1 ./ps2_archive_cleanser.sh -y=)"
eq "a value completion still works after the change (--compression-threads=3)" "--compression-threads=30${nl}--compression-threads=32" "$(comp 1 ./ps2_archive_cleanser.sh --compression-threads=3)"
# shellcheck disable=SC2088  # the literal ~/ is the point: bash-completion passes it unexpanded
eq "the command as ~/bin/ps2_archive_cleanser.sh (HOME is expanded)" "--validate-only" "$(comp 1 '~/bin/ps2_archive_cleanser.sh' --val)"
eq "the command in double quotes, with a space in the path" "--validate-only" "$(comp 1 "\"$CD2/dir with space/ps2_archive_cleanser.sh\"" --val)"
eq "the command in single quotes, with a space in the path" "--validate-only" "$(comp 1 "'$CD2/dir with space/ps2_archive_cleanser.sh'" --val)"
eq "the command with escaped spaces (dir\\ with\\ space)" "--validate-only" "$(comp 1 "$CD2/dir\\ with\\ space/ps2_archive_cleanser.sh" --val)"
echo "-- v2.7.2: '=' after a short flag, backslash-escaped command paths, and --creator-note against every flag"
for f in -y -d -t; do eq "$f = (split words): nothing is offered" "" "$(comp 3 ./ps2_archive_cleanser.sh "$f" = "")"; done
eq "-t= (one word): nothing is offered" "" "$(comp 1 ./ps2_archive_cleanser.sh -t=)"
odd="$CD2/odd (x) [y] \\z"; mkdir -p "$odd"; cp "$SCRIPT" "$odd/ps2_archive_cleanser.sh"; chmod +x "$odd/ps2_archive_cleanser.sh"
eq "a command path with escaped spaces, (), [] and a backslash" "--validate-only" "$(comp 1 "$(printf '%q' "$odd/ps2_archive_cleanser.sh")" --val)"
eq "  the same path in single quotes is taken literally" "--validate-only" "$(comp 1 "'$odd/ps2_archive_cleanser.sh'" --val)"
eq "  a single-quoted ~/ is not expanded: nothing" "" "$(comp 1 "'~/bin/ps2_archive_cleanser.sh'" --val)"
swallowed=""
while read -r f; do
  # these five act before argument parsing, wherever they appear: they print their page and nothing is run
  case $f in -h|--help|-v|--version|--ram-usage-guide) continue;; esac
  out=$(timeout 20 "$BASH_BIN" "$SCRIPT" -y -t first --creator-note "$f" < /dev/null 2>&1)
  case $out in *"got option '$f'"*) ;; *) swallowed="$swallowed $f";; esac
done < "$WORK/flags/comp.txt"
eq "--creator-note refuses each listed flag (other than those five) as its text" "" "$swallowed"
echo "-- v2.7.2: Tab right after '=' (bash passes '=' itself as the current word)"
eq "--display-hash= lists the six values" "$(comp 2 ./ps2_archive_cleanser.sh --display-hash "")" "$(comp 2 ./ps2_archive_cleanser.sh --display-hash =)"
eq "  and they are not empty" 6 "$(comp 2 ./ps2_archive_cleanser.sh --display-hash = | wc -w)"
eq "--timestamp= offers 'first'" "first" "$(comp 2 ./ps2_archive_cleanser.sh --timestamp =)"
eq "--target-dir= lists directories" "$(comp 2 ./ps2_archive_cleanser.sh --target-dir "")" "$(comp 2 ./ps2_archive_cleanser.sh --target-dir =)"
eq "--validate-only= offers nothing" "" "$(comp 2 ./ps2_archive_cleanser.sh --validate-only =)"
for f in -t -d -y; do eq "$f= offers nothing" "" "$(comp 2 ./ps2_archive_cleanser.sh "$f" =)"; done
reg=$("$BASH_BIN" -c 'source "$1"; complete -p ps2_archive_cleanser.sh ./ps2_archive_cleanser.sh' _ "$COMP" 2>&1)
eq "registered for 'ps2_archive_cleanser.sh' and './ps2_archive_cleanser.sh'" "2" "$(printf '%s\n' "$reg" | grep -a -c -- '-F _ps2_archive_cleanser_completions')"
eq "sourcing the file prints nothing" "" "$("$BASH_BIN" -c 'source "$1"' _ "$COMP" 2>&1)"
