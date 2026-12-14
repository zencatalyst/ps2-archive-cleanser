#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# Interactive input must be validated: an unrecognised answer is rejected and the question is asked again.

echo "-- structure: every yes/no prompt goes through ask_yn(), and its default matches the prompt text"
eq "no hand-rolled (y/N) or (Y/n) read prompt is left" 0 "$(grep 'read -r -p' "$SCRIPT" | grep -cE '\((y/N|Y/n)\)')"
calls=0; mism=0
while IFS= read -r line; do
  calls=$((calls+1))
  if [[ $line =~ \[default:\ ([YN])\]:\ \"\ ([yn]) ]]; then [ "${BASH_REMATCH[1],,}" = "${BASH_REMATCH[2]}" ] || mism=$((mism+1)); else mism=$((mism+1)); fi
done < <(grep -E '^[^#]*ask_yn "' "$SCRIPT")
if [ "$calls" -ge 10 ]; then ok "ask_yn() is used for the yes/no prompts ($calls call sites)"; else bad "ask_yn() call sites" "found only $calls"; fi
eq "default argument matches the '[default: Y/N]' text at every call site" 0 "$mism"

echo "-- ask_yn() on its own"
fn="$WORK/askyn.txt"
{ awk '/^abort_on_eof\(\) \{/{p=1} p{print} p&&/^}/{exit}' "$SCRIPT"; awk '/^ask_yn\(\) \{/{p=1} p{print} p&&/^}/{exit}' "$SCRIPT"; } > "$fn"
if ! grep -q '^ask_yn()' "$fn"; then bad "ask_yn() could be located in the script"; else
  ask() { # default, then the lines to type ; sets A_RC, A_INVALID, A_OUT
    local def=$1; shift
    A_OUT=$(printf '%s\n' "$@" | "$BASH_BIN" -c ". '$fn'; ask_yn 'Question? ' $def; echo \"RC=\$?\"" 2>&1)
    A_RC=$(printf '%s\n' "$A_OUT" | grep -o 'RC=[0-9]*' | cut -d= -f2); A_INVALID=$(printf '%s\n' "$A_OUT" | grep -c 'Invalid response')
  }
  for spec in "y:0" "Y:0" "yes:0" "YES:0" "Yes:0" " y :0" "n:1" "N:1" "no:1" "NO:1" "  no  :1"; do ask n "${spec%:*}"; eq "typing [${spec%:*}] -> rc ${spec##*:}" "${spec##*:}" "$A_RC"; done
  ask y "";  eq "Enter with default y -> 0" 0 "$A_RC"
  ask n "";  eq "Enter with default n -> 1" 1 "$A_RC"
  ask n nope yess 123 maybe y;  eq "four invalid answers, then y -> 0" 0 "$A_RC";  eq "  ... each invalid answer is reported" 4 "$A_INVALID"
  ask y x n;                    eq "invalid answer, then n -> 1" 1 "$A_RC";       eq "  ... reported once" 1 "$A_INVALID"
  ask y nope "";                eq "invalid answer, then Enter (default y) -> 0" 0 "$A_RC"
  ask y yy;                     eq "EOF after an invalid answer: the function does not return" "" "$A_RC"
  eq "EOF is reported as an abort" yes "$(yes_if has "$A_OUT" "Operation aborted (EOF)")"
  eq "EOF at once: exit status 1, no answer assumed" "1" "$("$BASH_BIN" -c ". '$fn'; ask_yn 'Q? ' y" < /dev/null >/dev/null 2>&1; echo $?)"
fi

echo "-- real runs through a pty: invalid answers are re-asked"
D="$ROOT/tools/pty_drive.py"
pty() { # dir, out-file, then pty_drive args
  local d=$1 o=$2; shift 2
  python3 "$D" --script "$SCRIPT" --dir "$d" --timeout 90 --out "$o" "$@" > "$o.prompts" 2>&1 || true
}
invalids() { strip < "$1" | grep -cE 'Invalid (response|choice)'; }
d=$(newdir pr_final "$FIX"/iso/*.7z)
pty "$d" "$WORK/pr1.out" --answer 'launch the task#1=nope' --answer 'launch the task#2=maybe' --answer 'launch the task#3=n'
eq "launch prompt: 'nope' and 'maybe' are rejected, 'n' then aborts (prompt shown 3 times)" 3 "$(grep -c 'launch the task' "$WORK/pr1.out.prompts")"
eq "launch prompt: each rejection is reported" 2 "$(invalids "$WORK/pr1.out")"
eq "launch prompt: nothing was processed" yes "$([ -z "$(ls "$d/PS2-Games" 2>/dev/null)" ] && [ -f "$d/Test Game (USA).7z" ] && echo yes || echo no)"
d=$(newdir pr_scan "$FIX"/iso/*.7z)
pty "$d" "$WORK/pr2.out" --answer 'scan for#1=yup' --answer 'scan for#2=y'
eq "scan prompt: 'yup' is rejected, then 'y' lets the run continue" yes "$([ -f "$d/PS2-Games/Test Game (USA).7z" ] && echo yes || echo no)"
eq "scan prompt: one rejection reported" 1 "$(invalids "$WORK/pr2.out")"
d=$(newdir pr_cpu "$FIX"/iso/*.7z); b=$(snapfiles "$d")
pty "$d" "$WORK/pr3.out" --env "PATH=$SHIMS/nproc-gnu:$PATH" --env TRUE_CPUS=2 --answer 'proceed anyway#1=yess' --answer 'proceed anyway#2=n'
eq "guard prompt (CPU): 'yess' is rejected, then 'n' aborts without touching anything" "$b" "$(snapfiles "$d")"
eq "guard prompt (CPU): one rejection reported" 1 "$(invalids "$WORK/pr3.out")"
d=$(newdir pr_hash "$FIX"/iso/*.7z)
pty "$d" "$WORK/pr4.out" --answer 'Enter choice#1=4' --answer 'Enter choice#2=sha512' --answer 'Enter choice#3=2'
eq "hash menu: '4' and 'sha512' are rejected (menu shown 3 times)" 3 "$(grep -c 'Enter choice' "$WORK/pr4.out.prompts")"
out=$WORK/pr4.out; OUT=$out
out_has "hash menu: the rejection message names the valid choices" "Invalid choice. Please enter 1, 2, or 3"
out_has "hash menu: choice 2 selects SHA-512" "Display hash: +SHA-512"
out_has "hash menu: SHA-512 is what gets displayed" "\[SHA-512: [0-9a-f]{128}\]"
d=$(newdir pr_eof "$FIX"/iso/*.7z); b=$(snapall "$d")
: | "$BASH_BIN" "$SCRIPT" -d "$d" > "$WORK/eof.out" 2>&1; rc=$?
eq "closed stdin at the first prompt: exit 1" 1 "$rc"; OUT=$WORK/eof.out; out_has "closed stdin: reported as an abort" "Operation aborted \(EOF\)"
eq "closed stdin: nothing touched" "$b" "$(snapall "$d")"
