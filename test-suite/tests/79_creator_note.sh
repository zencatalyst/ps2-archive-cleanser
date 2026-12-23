#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# v2.6.0: the optional Creator's Note. Command line (--creator-note, repeatable up to 15 times, and --creator-note-file),
# an interactive prompt (up to 15 lines, DONE ends it), the Run Configuration Summary, and a fixed 100-column box in
# Verification.txt ("Creator's Note: -" when there is no note). Printable ASCII only, at most 90 columns per line
# (a tab counts as 4 spaces), at most 15 lines, blank lines at the start and the end are dropped. A note box ends with a blank
# row before the bottom border (symmetric with the blank row after the heading); the default box has 3 lines.
export PATH="$SHIMS/nproc-gnu:$PATH" TRUE_CPUS=8
D="$ROOT/tools/pty_drive.py"
VO=(-y -t first --force-with-risks --no-redump-verification --validate-only)
RUN=(-y -t first --force-with-risks --no-redump-verification --no-output-archives-test)
pty() { local d=$1 o=$2; shift 2; python3 "$D" --script "$SCRIPT" --dir "$d" --timeout 120 --out "$o" "$@" > "$o.prompts" 2>&1; PRC=$?; }

border=$(printf '%.0s*' $(seq 1 100))
row()  { printf '| %-96s |' "$1"; }          # a row of the box: 100 columns
nrow() { printf '|    %-90s    |' "$1"; }    # a note line inside the box: 100 columns
# verif <dir> [game]: Verification.txt of an archive that a real run put into <dir>/PS2-Games
verif() { local x="$WORK/vx.$RANDOM$RANDOM"; mkdir -p "$x"; "$REAL_7Z" x -y -o"$x" "$1/PS2-Games/${2:-Test Game (USA)}.7z" Verification.txt > /dev/null 2>&1; cat "$x/Verification.txt"; rm -rf "$x"; }
# box_is <description> <verification text> <expected box lines...>: header line, blank, the box, blank, the Redump status line
box_is() {
  local desc=$1 v=$2; shift 2; local got exp
  got=$(printf '%s\n' "$v" | awk '/^This archive was created using ps2_archive_cleanser\.sh/{f=1; next} f && /^Redump verification/{exit} f')
  exp=$'\n'"$(printf '%s\n' "$@")"
  eq "$desc" "$exp" "$got"
}
widths_are_100() { printf '%s\n' "$2" | awk '/^\*+$/{f=1} f{print length($0)} /^\*+$/{c++; if (c==2) exit}' | sort -u | tr '\n' ' ' | { read -r w; eq "$1" "100 " "$w "; }; }

echo "-- command line: contract and validation (everything is checked before the target directory is touched)"
d=$(newdir cn_cli "$FIX"/iso/*.7z); b=$(snapctime "$d")
cn() { run_cleanser "$@" -d "$d"; }
cn --creator-note x;                                                         eq "--creator-note without -y: exit 1" 1 "$RC"; out_has "  says that -y is required" "Option '--creator-note' requires non-interactive mode"
cn --creator-note-file "$FIX/iso/none.txt";                                  eq "--creator-note-file without -y: exit 1" 1 "$RC"; out_has "  says that -y is required" "Option '--creator-note-file' requires non-interactive mode"
printf 'a\n' > "$WORK/cn_one.txt"
cn -y -t first --creator-note x --creator-note-file "$WORK/cn_one.txt";      eq "both options: exit 1" 1 "$RC"; out_has "  they exclude each other" "Cannot specify both '--creator-note' and '--creator-note-file'"
cn -y -t first --creator-note-file "$WORK/cn_one.txt" --creator-note x;      eq "both options, other order: exit 1" 1 "$RC"; out_has "  they exclude each other" "Cannot specify both"
run_cleanser -y -t first -d "$d" --creator-note;                             eq "--creator-note as the last argument: exit 1" 1 "$RC"; out_has "  needs a value" "Option '--creator-note' requires an argument"
run_cleanser -y -t first -d "$d" --creator-note-file;                        eq "--creator-note-file as the last argument: exit 1" 1 "$RC"; out_has "  needs a value" "Option '--creator-note-file' requires an argument"
cn -y -t first --creator-note-file -x;                                       eq "--creator-note-file with a value starting with '-': exit 1" 1 "$RC"; out_has "  needs a value" "Option '--creator-note-file' requires an argument"
cn -y -t first --creator-note-file=;                                         eq "--creator-note-file= (empty): exit 1" 1 "$RC"; out_has "  needs a non-empty value" "requires a non-empty argument"
lines16=(); for i in $(seq 1 16); do lines16+=(--creator-note "line $i"); done
cn "${VO[@]}" "${lines16[@]}";                                               eq "16 lines: exit 1" 1 "$RC"; out_has "  at most 15" "can be specified at most 15 times \\(max 15 lines\\)"
cn "${VO[@]}" "${lines16[@]:0:30}";                                          eq "15 lines: accepted" 0 "$RC"; out_has "  summary: 15 lines" "Creator's note: +Custom \\(15 lines\\)"
cn "${VO[@]}" --creator-note "$(printf 'a%.0s' $(seq 1 90))";                eq "a 90-column line: accepted" 0 "$RC"
cn "${VO[@]}" --creator-note "$(printf 'a%.0s' $(seq 1 91))";                eq "a 91-column line: exit 1" 1 "$RC"; out_has "  the width is reported" "'--creator-note' line 1 is 91 columns wide after tab expansion \\(maximum allowed is 90 columns\\)"
cn "${VO[@]}" --creator-note "$(printf '\t%.0s' $(seq 1 22))x";              eq "22 tabs + 1 character = 89 columns: accepted" 0 "$RC"
cn "${VO[@]}" --creator-note "$(printf '\t%.0s' $(seq 1 23))x";              eq "23 tabs + 1 character = 93 columns (a tab counts as 4): exit 1" 1 "$RC"; out_has "  the width is reported" "line 1 is 93 columns wide"
cn "${VO[@]}" --creator-note "caf$(printf '\xc3\xa9')";                      eq "non-ASCII text: exit 1" 1 "$RC"; out_has "  line 1 is named" "Invalid characters in '--creator-note' line 1\\. Only printable ASCII characters \\(0x20-0x7E\\) and tabs are allowed"
cn "${VO[@]}" --creator-note ok --creator-note "a$(printf '\x7f')b";         eq "a DEL character on line 2: exit 1" 1 "$RC"; out_has "  line 2 is named" "Invalid characters in '--creator-note' line 2"
cn "${VO[@]}" --creator-note "-x";                                           eq "a value that starts with '-': accepted as text" 0 "$RC"; out_has "  it is a note line" "Creator's note: +Custom \\(1 line\\)"
cn "${VO[@]}" --creator-note --validate-only;                                 eq "--creator-note followed by a known option: exit 1 (the option is not swallowed as text)" 1 "$RC"; out_has "  the message names the option and the escape" "requires an argument \\(<TEXT>\\); got option '--validate-only'\\. Pass '--creator-note=--validate-only' if you literally want that text"
cn "${VO[@]}" --creator-note -d;                                              eq "--creator-note -d (a known option): exit 1" 1 "$RC"; out_has "  reported" "got option '-d'"
cn "${VO[@]}" --creator-note --creator-note;                                  eq "--creator-note --creator-note: exit 1" 1 "$RC"; out_has "  reported" "got option '--creator-note'"
cn "${VO[@]}" --creator-note=--validate-only;                                 eq "--creator-note=--validate-only: accepted as text" 0 "$RC"; out_has "  one note line" "Creator's note: +Custom \\(1 line\\)"
cn "${VO[@]}" --creator-note -x --creator-note "-- dashes";                   eq "values that only start with '-' but are not options: accepted" 0 "$RC"; out_has "  two note lines" "Creator's note: +Custom \\(2 lines\\)"
cn --creator-note "caf$(printf '\xc3\xa9')";                                   eq "an invalid note without -y: the missing -y is reported first" 1 "$RC"; out_has "  not the invalid character" "requires non-interactive mode"; out_lacks "  and no character error" "Invalid characters"
cn "${VO[@]}" --creator-note="hello world";                                  eq "--creator-note=TEXT form: accepted" 0 "$RC"; out_has "  one line" "Creator's note: +Custom \\(1 line\\)"
cn "${VO[@]}" --creator-note "" --creator-note "  ";                         eq "only blank lines: accepted" 0 "$RC"; out_has "  they are dropped: no note" "Creator's Note: None \\(empty after trimming blank lines\\)"; out_has "  summary" "Creator's note: +None"
cn "${VO[@]}";                                                               out_has "no option: the -y line says None" "Non-interactive mode \\(-y\\): Creator's Note: None"; out_has "  summary" "Creator's note: +None"; out_lacks "  no preview box" "Creator's Note Preview"
eq "none of these runs changed the target directory" "$b" "$(snapctime "$d")"

echo "-- command line: --creator-note-file"
printf 'one\r\ntwo\twith tab\r\n\r\nlast' > "$WORK/cn_crlf.txt"      # CRLF line ends, a tab, a blank line, no final newline
printf 'a\0b\n' > "$WORK/cn_nul.txt"; seq 1 16 > "$WORK/cn_16.txt"; head -c 5000 /dev/zero | tr '\0' 'a' > "$WORK/cn_big.txt"
{ printf 'x'; head -c 4094 /dev/zero | tr '\0' ' '; printf '\n'; } > "$WORK/cn_4096.txt"; { printf 'x'; head -c 4095 /dev/zero | tr '\0' ' '; printf '\n'; } > "$WORK/cn_4097.txt"
: > "$WORK/cn_empty.txt"; printf 'caf\xc3\xa9\n' > "$WORK/cn_utf8.txt"; printf '%s\n' "$(printf 'a%.0s' $(seq 1 91))" > "$WORK/cn_wide.txt"
cp "$WORK/cn_crlf.txt" "$WORK/cn file with spaces.txt"
cn "${VO[@]}" --creator-note-file "$WORK/cn_crlf.txt";               eq "CRLF + tab + no final newline: accepted" 0 "$RC"; out_has "  4 lines" "Creator's note: +Custom \\(4 lines\\)"
cn "${VO[@]}" --creator-note-file="$WORK/cn_crlf.txt";               eq "--creator-note-file=FILE form: accepted" 0 "$RC"
cn "${VO[@]}" --creator-note-file "$WORK/cn file with spaces.txt";   eq "a file name with spaces: accepted" 0 "$RC"
cn "${VO[@]}" --creator-note-file "$WORK/cn_empty.txt";              eq "an empty file: accepted, no note" 0 "$RC"; out_has "  summary" "Creator's note: +None"
cn "${VO[@]}" --creator-note-file "$WORK/nonexistent.txt";           eq "a missing file: exit 1" 1 "$RC"; out_has "  reported" "Creator's Note file \".*nonexistent\\.txt\" does not exist"
cn "${VO[@]}" --creator-note-file "$WORK";                           eq "a directory: exit 1" 1 "$RC"; out_has "  reported" "is not a regular file"
cn "${VO[@]}" --creator-note-file "$WORK/cn_big.txt";                eq "a file over 4 KiB: exit 1" 1 "$RC"; out_has "  reported" "exceeds the 4 KiB \\(4,096 bytes\\) size limit"
cn "${VO[@]}" --creator-note-file "$WORK/cn_4096.txt";               eq "a file of exactly 4,096 bytes (one character, then spaces): accepted, the spaces are trimmed" 0 "$RC"; out_has "  one line" "Creator's note: +Custom \\(1 line\\)"
cn "${VO[@]}" --creator-note-file "$WORK/cn_4097.txt";               eq "a file of 4,097 bytes: exit 1" 1 "$RC"; out_has "  reported" "exceeds the 4 KiB"
cn "${VO[@]}" --creator-note-file "$WORK/cn_16.txt";                 eq "a file with 16 lines: exit 1" 1 "$RC"; out_has "  reported" "has more than 15 lines \\(maximum allowed is 15 lines\\)"
cn "${VO[@]}" --creator-note-file "$WORK/cn_nul.txt";                eq "a file with a NUL byte: exit 1" 1 "$RC"; out_has "  reported" "Invalid characters in Creator's Note file \".*cn_nul\\.txt\" on line 1"
cn "${VO[@]}" --creator-note-file "$WORK/cn_utf8.txt";               eq "a UTF-8 file: exit 1" 1 "$RC"; out_has "  reported" "Invalid characters in Creator's Note file \".*cn_utf8\\.txt\" on line 1"
cn "${VO[@]}" --creator-note-file "$WORK/cn_wide.txt";               eq "a 91-column line in a file: exit 1" 1 "$RC"; out_has "  reported" "Line 1 of Creator's Note file \".*cn_wide\\.txt\" is 91 columns wide"
if [ "$(id -u)" = 0 ]; then skip "an unreadable file is refused" "running as root"; else
  cp "$WORK/cn_one.txt" "$WORK/cn_secret.txt"; chmod 000 "$WORK/cn_secret.txt"
  cn "${VO[@]}" --creator-note-file "$WORK/cn_secret.txt"; eq "an unreadable file: exit 1" 1 "$RC"; out_has "  reported" "is not readable \\(permission denied\\)"; chmod 600 "$WORK/cn_secret.txt"
fi
eq "none of these runs changed the target directory" "$b" "$(snapctime "$d")"

echo "-- Run Configuration Summary and preview box (--validate-only)"
cn "${VO[@]}" --creator-note "Dumped by me" --creator-note "Source: example.org"
out_has "two lines: summary" "Creator's note: +Custom \\(2 lines\\)"
out_has "  preview heading" "^Creator's Note Preview \\(as written to Verification\\.txt\\):$"
strip < "$OUT" | grep -a -F -x -q -- "$border" && ok "  the preview box has the 100-asterisk border" || bad "  the preview box has the 100-asterisk border"
out_has "  header row" '^\| Creator.s Note: +\|$'
out_has "  first note line" '^\|    Dumped by me +    \|$'
out_has "  second note line" '^\|    Source: example\.org +    \|$'
cn "${VO[@]}" --creator-note one;  out_has "one line: singular wording" "Creator's note: +Custom \\(1 line\\)"
cn "${VO[@]}" --creator-note "";   out_lacks "blank only: no preview" "Creator's Note Preview"

echo "-- Verification.txt: the default box, a custom note from the command line, and a note from a file"
d=$(newdir cn_v1 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); run_cleanser "${RUN[@]}" -d "$d"; eq "run without a note: exit 0" 0 "$RC"
v=$(verif "$d"); box_is "no note: a 3-line box 'Creator's Note: -' between the header line and the Redump status line" "$v" "$border" "$(row "Creator's Note: -")" "$border"
widths_are_100 "  every line of the box is 100 columns wide" "$v"
d=$(newdir cn_v2 "$FIX"/iso/*.7z "$FIX"/iso2/*.7z)
run_cleanser "${RUN[@]}" --creator-note "" --creator-note "Dumped by me" --creator-note "" --creator-note $'Tab\there' --creator-note "- starts with a dash" --creator-note "" -d "$d"; eq "run with a note: exit 0" 0 "$RC"
v=$(verif "$d"); box_is "custom note: blank lines at both ends dropped, inner blank kept, a tab is 4 spaces, a leading '-' kept" "$v" "$border" "$(row "Creator's Note:")" "$(row "")" "$(nrow "Dumped by me")" "$(nrow "")" "$(nrow "Tab    here")" "$(nrow "- starts with a dash")" "$(row "")" "$border"
widths_are_100 "  every line of the box is 100 columns wide" "$v"
v2=$(verif "$d" "Second Game (USA)"); eq "  the second game of the run carries the same note" "$(printf '%s\n' "$v" | awk '/^\*+$/{f=1} f{print} /^\*+$/{c++; if (c==2) exit}')" "$(printf '%s\n' "$v2" | awk '/^\*+$/{f=1} f{print} /^\*+$/{c++; if (c==2) exit}')"
d=$(newdir cn_v3 "$FIX"/iso/*.7z); run_cleanser "${RUN[@]}" --creator-note-file "$WORK/cn_crlf.txt" -d "$d"; eq "run with a note file: exit 0" 0 "$RC"
v=$(verif "$d"); box_is "note from a CRLF file" "$v" "$border" "$(row "Creator's Note:")" "$(row "")" "$(nrow "one")" "$(nrow "two    with tab")" "$(nrow "")" "$(nrow "last")" "$(row "")" "$border"
d=$(newdir cn_v4 "$FIX"/iso/*.7z); run_cleanser "${RUN[@]}" --creator-note "$(printf 'W%.0s' $(seq 1 90))" -d "$d"; v=$(verif "$d")
box_is "a 90-column line fills the box exactly" "$v" "$border" "$(row "Creator's Note:")" "$(row "")" "$(nrow "$(printf 'W%.0s' $(seq 1 90))")" "$(row "")" "$border"
widths_are_100 "  every line of the box is 100 columns wide" "$v"

echo "-- interactive: the Creator's Note prompt"
d=$(newdir cn_i0 "$FIX"/iso/*.7z); pty "$d" "$WORK/cn_i0.out" --
eq "interactive run, Enter at the prompt (default N): exit 0" 0 "$PRC"; OUT=$WORK/cn_i0.out
out_has "  the prompt shows its default" "Do you want to add a Creator's Note to Verification\\.txt\\? \\(y/N\\) \\[default: N\\]"
out_has "  summary: None" "Creator's note: +None"; out_lacks "  no line prompts" "Line 1/15"
v=$(verif "$d"); box_is "  Verification.txt carries the default box" "$v" "$border" "$(row "Creator's Note: -")" "$border"

d=$(newdir cn_i1 "$FIX"/iso/*.7z)
# rules are tried in order: the retry answers (#2) come first; line 1 is invalid first (non-ASCII), line 2 is too wide first
pty "$d" "$WORK/cn_i1.out" --answer "Creator's Note to=y" --answer "Line 1/15#2=First line" --answer "Line 1/15=caf$(printf '\xc3\xa9')" \
  --answer "Line 2/15#2=" --answer "Line 2/15=$(printf 'x%.0s' $(seq 1 95))" --answer "Line 3/15=Third line" --answer "Line 4/15=DONE" --
eq "yes, with a rejected and a too wide line, a blank line and DONE: exit 0" 0 "$PRC"; OUT=$WORK/cn_i1.out
out_has "  the non-ASCII line is rejected" "Invalid line: only printable ASCII characters \\(0x20-0x7E\\) and tabs are allowed\\. Please re-enter line 1\\."
out_has "  the 95-column line is rejected" "Invalid line: 95 columns exceeds the 90-column limit \\(after tab expansion\\)\\. Please re-enter line 2\\."
eq "  line 1 was asked twice, line 2 twice, line 3 and 4 once" "2 2 1 1" "$(for n in 1 2 3 4; do printf '%s ' "$(grep -a -c "Line $n/15 (or DONE)" "$WORK/cn_i1.out.prompts")"; done | sed 's/ $//')"
out_has "  summary: 3 lines (First line, blank, Third line)" "Creator's note: +Custom \\(3 lines\\)"
v=$(verif "$d"); box_is "  Verification.txt carries the note" "$v" "$border" "$(row "Creator's Note:")" "$(row "")" "$(nrow "First line")" "$(nrow "")" "$(nrow "Third line")" "$(row "")" "$border"

d=$(newdir cn_i2 "$FIX"/iso/*.7z); a=(--answer "Creator's Note to=y"); for i in $(seq 1 15); do a+=(--answer "Line $i/15=Row $i"); done
pty "$d" "$WORK/cn_i2.out" "${a[@]}" --
eq "15 lines typed: the prompt ends by itself (no 'Line 16/15', no DONE needed): exit 0" 0 "$PRC"; OUT=$WORK/cn_i2.out
out_lacks "  no 16th line is asked" "Line 16/15"; out_has "  summary: 15 lines" "Creator's note: +Custom \\(15 lines\\)"
v=$(verif "$d"); eq "  Verification.txt has all 15 lines" 15 "$(printf '%s\n' "$v" | grep -a -c '^|    Row ')"

d=$(newdir cn_i3 "$FIX"/iso/*.7z); pty "$d" "$WORK/cn_i3.out" --answer "Creator's Note to=y" --answer "Line 1/15=DONE" --
eq "yes, then DONE at once: exit 0, no note" 0 "$PRC"; OUT=$WORK/cn_i3.out; out_has "  summary: None" "Creator's note: +None"

echo "-- interactive: end of input at the Creator's Note prompts aborts cleanly"
# answers for every prompt before the Creator's Note prompt, taken from a normal interactive run, then 'y', then the input ends
d=$(newdir cn_e0 "$FIX"/iso/*.7z); pty "$d" "$WORK/cn_e0.out" --
awk -F'\t' '{print $2}' "$WORK/cn_e0.out.prompts" | awk -v RS='\n' 'BEGIN{ORS="\n"} {print}' > "$WORK/cn_e0.answers"
n=$(grep -a -n "Creator's Note to" "$WORK/cn_e0.out.prompts" | head -1 | cut -d: -f1)
if [ -n "$n" ]; then
  { head -n $((n - 1)) "$WORK/cn_e0.answers"; echo y; } > "$WORK/cn_e1.stdin"
  d=$(newdir cn_e1 "$FIX"/iso/*.7z); b=$(snapall "$d")
  STDIN="$WORK/cn_e1.stdin" run_cleanser -d "$d"
  eq "end of input at the first note line: exit 1" 1 "$RC"; out_has "  reported as an abort" "Operation aborted \\(EOF\\)"
  eq "  nothing in the target directory was changed" "$b" "$(snapall "$d")"
else skip "end of input at the note prompt" "the prompt sequence could not be determined"; fi
