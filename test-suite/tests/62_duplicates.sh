#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# Duplicate handling: the [o]verwrite / [s]kip / [E]xit prompt, and the fact that nothing is moved or created
# until the launch prompt has been confirmed.
D="$ROOT/tools/pty_drive.py"
pty() { local d=$1 o=$2; shift 2; python3 "$D" --script "$SCRIPT" --dir "$d" --timeout 90 --out "$o" "$@" > "$o.prompts" 2>&1; PRC=$?; }
mkdup() { # name -> directory holding "Test Game" (also present in PS2-Games, a duplicate) and "Second Game"
  local d; d=$(newdir "$1" "$FIX"/iso/*.7z "$FIX"/iso2/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; printf '%s' "$d"
}
invalids() { strip < "$1" | grep -c 'Invalid response'; }
mt() { date -u -d "@$(stat -c %Y "$1")" '+%F %T'; }
gone() { [ ! -e "$1" ] && echo yes || echo no; }
there() { [ -e "$1" ] && echo yes || echo no; }

echo "-- the [o]verwrite / [s]kip / [E]xit prompt (interactive)"
d=$(mkdup dp1); b=$(snapall "$d")
pty "$d" "$WORK/dp1.out" --answer 'existing archives#1=y' --answer 'existing archives#2=n' --answer 'existing archives#3=foo' --answer 'existing archives#4=e'
eq "'y', 'n' and 'foo' are rejected, 'e' is accepted (prompt shown 4 times)" 4 "$(grep -c 'existing archives' "$WORK/dp1.out.prompts")"
eq "each invalid answer is reported" 3 "$(invalids "$WORK/dp1.out")"
eq "'e': exit status 0" 0 "$PRC"; eq "'e': nothing is modified" "$b" "$(snapall "$d")"
OUT=$WORK/dp1.out; out_has "'e': reported as aborted by the user" "Operation aborted by user."
d=$(mkdup dp2); b=$(snapall "$d"); pty "$d" "$WORK/dp2.out"
eq "plain Enter means exit (default E): status 0" 0 "$PRC"; eq "plain Enter: nothing is modified" "$b" "$(snapall "$d")"
for w in exit EXIT; do d=$(mkdup dp3); b=$(snapall "$d"); pty "$d" "$WORK/dp3.out" --answer "existing archives=$w"; eq "'$w' exits without modifying anything" "$b" "$(snapall "$d")"; done
d=$(mkdup dp4); b=$(snapall "$d"); : | "$BASH_BIN" "$SCRIPT" -d "$d" > "$WORK/dp4.out" 2>&1; rc=$?
eq "closed stdin before the prompt: exit 1, untouched" "1 $b" "$rc $(snapall "$d")"

echo "-- skip: announced first, moved only after the launch prompt is confirmed"
d=$(mkdup dp5); b=$(snapall "$d")
pty "$d" "$WORK/dp5.out" --answer 'existing archives=s' --answer 'launch the task=n'
OUT=$WORK/dp5.out
out_has "announced as 'will be moved'" "Skip 1 existing archive \(will be moved to Skipped-PS2-Game-Archives/\)"
eq "declining at the launch prompt: nothing was moved or created" "$b" "$(snapall "$d")"
d=$(mkdup dp6); pty "$d" "$WORK/dp6.out" --answer 'existing archives=s'
eq "skip + launch: exit 0" 0 "$PRC"
eq "skip + launch: the duplicate was moved to Skipped-PS2-Game-Archives" yes "$(there "$d/Skipped-PS2-Game-Archives/Test Game (USA).7z")"
eq "skip + launch: the other game was processed" yes "$(there "$d/PS2-Games/Second Game (USA).7z")"
eq "skip + launch: the existing archive is still in PS2-Games" yes "$(there "$d/PS2-Games/Test Game (USA).7z")"
eq "skip + launch: no archive is left in the target directory" 0 "$(ls "$d"/*.7z 2>/dev/null | wc -l)"
d=$(mkdup dp7); touch -d 2000-01-01 "$d/PS2-Games/Test Game (USA).7z"
for w in o overwrite; do
  d=$(mkdup dp7); touch -d '2000-01-01 00:00:00 UTC' "$d/PS2-Games/Test Game (USA).7z"; pty "$d" "$WORK/dp7.out" --answer "existing archives=$w"
  eq "'$w' + launch: the existing archive was replaced" no "$([ "$(mt "$d/PS2-Games/Test Game (USA).7z")" = "2000-01-01 00:00:00" ] && echo yes || echo no)"
  eq "'$w' + launch: no Skipped-PS2-Game-Archives directory" yes "$(gone "$d/Skipped-PS2-Game-Archives")"
done

echo "-- every archive is a duplicate"
mkall() { local d; d=$(newdir "$1" "$FIX"/iso/*.7z); mkdir "$d/PS2-Games"; cp "$FIX"/iso/*.7z "$d/PS2-Games/"; printf '%s' "$d"; }
d=$(mkall dpa1); b=$(snapall "$d"); pty "$d" "$WORK/dpa1.out" --answer 'existing archives=s' --answer 'Move 1 duplicate=n'
OUT=$WORK/dpa1.out; out_has "interactive: the move-and-exit confirmation is asked" 'Move 1 duplicate archive to "Skipped-PS2-Game-Archives/" and exit\? \(Y/n\) \[default: Y\]'
eq "interactive 'n': exit 0, untouched" "0 $b" "$PRC $(snapall "$d")"
d=$(mkall dpa2); pty "$d" "$WORK/dpa2.out" --answer 'existing archives=s' --answer 'Move 1 duplicate='
eq "interactive Enter (default Y): exit 0" 0 "$PRC"; eq "interactive Enter: the duplicate was moved" yes "$(there "$d/Skipped-PS2-Game-Archives/Test Game (USA).7z")"
eq "interactive Enter: nothing is left in the target directory" 0 "$(ls "$d"/*.7z 2>/dev/null | wc -l)"
d=$(mkall dpa3); run_cleanser "${FAST[@]}" -d "$d"
eq "-y: exit 0" 0 "$RC"; out_has "-y: the confirmation is echoed as auto-answered y" 'Move 1 duplicate archive to "Skipped-PS2-Game-Archives/" and exit\? \(Y/n\) \[default: Y\]: y'
eq "-y: the duplicate was moved" yes "$(there "$d/Skipped-PS2-Game-Archives/Test Game (USA).7z")"

echo "-- -y mode"
d=$(mkdup dpy1); run_cleanser "${FAST[@]}" -d "$d"
eq "default (skip): exit 0" 0 "$RC"
ln_batch=$(strip < "$OUT" | grep -n 'Starting batch operation' | head -1 | cut -d: -f1); ln_move=$(strip < "$OUT" | grep -n 'Moved 1 duplicate archive' | head -1 | cut -d: -f1)
if [ -n "$ln_batch" ] && [ -n "$ln_move" ] && [ "$ln_batch" -lt "$ln_move" ]; then ok "the duplicate is moved after 'Starting batch operation'"; else bad "the duplicate is moved after 'Starting batch operation'" "batch line=$ln_batch move line=$ln_move"; fi
eq "default (skip): the duplicate is in Skipped-PS2-Game-Archives" yes "$(there "$d/Skipped-PS2-Game-Archives/Test Game (USA).7z")"
d=$(mkdup dpy2); run_cleanser "${FAST[@]}" --skip-existing -d "$d"; eq "--skip-existing: duplicate moved" yes "$(there "$d/Skipped-PS2-Game-Archives/Test Game (USA).7z")"
d=$(mkdup dpy3); touch -d '2000-01-01 00:00:00 UTC' "$d/PS2-Games/Test Game (USA).7z"; run_cleanser "${FAST[@]}" --overwrite-existing -d "$d"
eq "--overwrite-existing: replaced, nothing skipped" "no yes" "$([ "$(mt "$d/PS2-Games/Test Game (USA).7z")" = "2000-01-01 00:00:00" ] && echo yes || echo no) $(gone "$d/Skipped-PS2-Game-Archives")"
d=$(mkdup dpy4); mkdir "$d/Skipped-PS2-Game-Archives"; echo junk > "$d/Skipped-PS2-Game-Archives/Test Game (USA).7z"; run_cleanser "${FAST[@]}" -d "$d"
eq "a same-named file already in Skipped-PS2-Game-Archives is replaced (mv -f, intentional)" "$(stat -c %s "$FIX"/iso/*.7z)" "$(stat -c %s "$d/Skipped-PS2-Game-Archives/Test Game (USA).7z")"
d=$(mkdup dpy5); echo file > "$d/Skipped-PS2-Game-Archives"; b=$(snapall "$d"); run_cleanser "${FAST[@]}" -d "$d"
eq "Skipped path is a regular file: exit 1" 1 "$RC"; out_has "  ... with a clear message" "Skipped archives path .* already exists and is not a directory"
eq "  ... and nothing is modified (fail-fast)" "$b" "$(snapall "$d")"

echo "-- which archive is 'first' after duplicates are skipped (-t first)"
# "Aaa Game" sorts before "Old One"; Old One's disc is dated 2004, so the base time chosen from the archive's mtime is what shows
d=$(newdir dpf "$FIX"/aaa/*.7z "$FIX/old/Old One (USA).7z"); mkdir "$d/PS2-Games"; cp "$FIX"/aaa/*.7z "$d/PS2-Games/"
touch -d '2021-01-01 00:00:00 UTC' "$d/Aaa Game (USA).7z"; touch -d '2022-02-02 02:02:02 UTC' "$d/Old One (USA).7z"
run_cleanser "${FAST[@]}" -d "$d"
eq "the base time comes from the first remaining archive, not from the skipped duplicate" "2022-02-02 02:02:04" "$(mt "$d/PS2-Games/Old One (USA).7z")"
d=$(newdir dpf2 "$FIX"/aaa/*.7z "$FIX/old/Old One (USA).7z"); mkdir "$d/PS2-Games"; cp "$FIX"/aaa/*.7z "$d/PS2-Games/"
touch -d '2021-01-01 00:00:00 UTC' "$d/Aaa Game (USA).7z"; touch -d '2010-01-01 00:00:00 UTC' "$d/Old One (USA).7z"; b=$(snapall "$d")
run_cleanser "${FAST[@]}" -d "$d"
eq "first remaining archive older than 2014: exit 1" 1 "$RC"
eq "  ... and the skipped duplicate was NOT moved (nothing is touched before the rejection)" "$b" "$(snapall "$d")"
