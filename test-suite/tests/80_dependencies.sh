#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# v2.6.0: the startup dependency check. It runs after the pre-scan flags and the pure-Bash option checks and before any
# external command is used. It requires Bash 5.2+, the 24 external commands the script calls, and 7-Zip 23.01+ (read from
# the banner that a bare "7z" prints), and it reports every problem at once. (nproc, getconf and locale are optional.)
DEPS=(7z bchunk rhash awk date stat sort find xargs df touch mktemp dd grep tr tail cut mv rm rmdir mkdir basename sync sleep)
ENVB=$(command -v env); TMOB=$(command -v timeout)
# mkpath <dir> [commands to leave out...]: a PATH directory holding symlinks to the real tools, without the given ones
mkpath() {
  local dir=$1; shift; local c p s
  rm -rf "$dir"; mkdir -p "$dir"
  for c in "${DEPS[@]}"; do
    for s in "$@"; do [ "$c" = "$s" ] && continue 2; done
    if [ "$c" = 7z ]; then p=$REAL_7Z; else p=$(command -v "$c"); fi
    [ -n "$p" ] && ln -s "$p" "$dir/$c"
  done
}
# fake7z <dir> <banner...>: replaces 7z in the PATH directory by a program that prints the banner on stderr
fake7z() { local dir=$1; shift; rm -f "$dir/7z"; { echo '#!/bin/sh'; for l in "$@"; do printf "echo '%s' >&2\n" "$l"; done; } > "$dir/7z"; chmod +x "$dir/7z"; }
# deprun <pathdir> <args...>: the script with ONLY that directory as PATH
deprun() { local pd=$1; shift; OUT="$WORK/dep.$RANDOM$RANDOM"; "$TMOB" 60 "$ENVB" PATH="$pd" "$BASH_BIN" "$SCRIPT" "$@" < /dev/null > "$OUT" 2>&1; RC=$?; }
LAST='Please install or upgrade the required dependencies before launching the ps2_archive_cleanser\.sh script\.'
VO=(-y -t first --force-with-risks --no-redump-verification --validate-only)
P="$WORK/deps/all"; mkpath "$P"
d=$(newdir dep_ok "$FIX"/iso/*.7z)

echo "-- all 24 commands present: no dependency message, the run goes on"
deprun "$P" "${VO[@]}" -d "$d"
eq "a validation run with only those 24 commands on PATH: exit 0" 0 "$RC"
out_lacks "  no dependency error" "required commands were not found|7z version|Could not determine 7z version|$LAST"
out_has "  the run reached the summary" "Validation only"

echo "-- each command missing on its own is named (7z and awk also name their package)"
for c in "${DEPS[@]}"; do
  case $c in 7z) item="  - 7z (package: 7zip)";; awk) item="  - awk (package: gawk or mawk)";; *) item="  - $c";; esac
  mkpath "$WORK/deps/m" "$c"; deprun "$WORK/deps/m" -y -t first -d "$d"
  if [ "$RC" = 1 ] && strip < "$OUT" | grep -a -q -x "Error: The following required command was not found:" \
     && [ "$(strip < "$OUT" | grep -a -c '^  - ')" = 1 ] && strip < "$OUT" | grep -a -q -x -F -- "$item"; then ok "missing '$c': exit 1, reported alone (singular wording)"; else bad "missing '$c': exit 1, reported alone (singular wording)" "rc=$RC: $(strip < "$OUT" | head -4 | tr '\n' '|')"; fi
done
mkpath "$WORK/deps/m" xargs; deprun "$WORK/deps/m" -y -t first -d "$d"; out_has "the message ends with the install hint" "$LAST"

echo "-- all problems are reported together, in the order of the check"
mkpath "$WORK/deps/m" xargs rhash bchunk 7z; deprun "$WORK/deps/m" -y -t first -d "$d"
eq "four commands missing: exit 1" 1 "$RC"; out_has "  plural wording" "^Error: The following required commands were not found:$"
eq "  one message lists all four, in the order of the check" "- 7z (package: 7zip)|- bchunk|- rhash|- xargs" "$(strip < "$OUT" | grep -a '^  - ' | sed 's/^  //' | paste -sd'|')"
mkpath "$WORK/deps/m" rhash; fake7z "$WORK/deps/m" "7-Zip 22.01 (x64) : Copyright (c) 1999-2022 Igor Pavlov : 2022-07-15"; deprun "$WORK/deps/m" -y -t first -d "$d"
eq "a missing command and a too old 7z together: exit 1" 1 "$RC"
out_has "  the missing command is listed (singular wording)" "^Error: The following required command was not found:$"; out_has "  ... and named" "^  - rhash$"; out_has "  and the 7z version is reported" "^Error: 7z version 22\\.01 detected; 7zip 23\\.01 or newer is required\\.$"
out_has "  with one closing hint" "$LAST"; eq "  the hint appears once" 1 "$(strip < "$OUT" | grep -a -c "$LAST")"

echo "-- the 7-Zip version is read from the banner of a bare '7z'"
vcase() { # vcase <accept|reject:<M.m>|unknown> <banner lines...>
  local want=$1; shift; mkpath "$WORK/deps/v" 7z; fake7z "$WORK/deps/v" "$@"
  deprun "$WORK/deps/v" -y -t first -d "$WORK/no-such-dir"
  case $want in
    accept) if ! strip < "$OUT" | grep -a -q -E "7z version|Could not determine 7z version" && strip < "$OUT" | grep -a -q 'Target directory .* does not exist'; then ok "accepted: $1"; else bad "accepted: $1" "$(strip < "$OUT" | head -3 | tr '\n' '|')"; fi;;
    reject:*) local v=${want#reject:}
      if [ "$RC" = 1 ] && strip < "$OUT" | grep -a -q -x "Error: 7z version $v detected; 7zip 23\.01 or newer is required\."; then ok "rejected ($v): $1"; else bad "rejected ($v): $1" "rc=$RC $(strip < "$OUT" | head -3 | tr '\n' '|')"; fi;;
    unknown) if [ "$RC" = 1 ] && strip < "$OUT" | grep -a -q -x "Error: Could not determine 7z version; 7zip 23\.01 or newer is required\."; then ok "not understood: $1"; else bad "not understood: $1" "rc=$RC $(strip < "$OUT" | head -3 | tr '\n' '|')"; fi;;
  esac
}
vcase reject:22.01 "7-Zip 22.01 (x64) : Copyright (c) 1999-2022 Igor Pavlov : 2022-07-15"
vcase reject:23.00 "7-Zip 23.00 (x64) : Copyright (c) 1999-2023 Igor Pavlov : 2023-05-07"
vcase reject:16.02 "7-Zip [64] 16.02 : Copyright (c) 1999-2016 Igor Pavlov : 2016-05-21" "p7zip Version 16.02 (locale=en_US.UTF-8,Utf16=on,HugeFiles=on,64 bits,4 CPUs)"
vcase reject:9.20 "7-Zip 9.20  Copyright (c) 1999-2010 Igor Pavlov  2010-11-18"
vcase accept "7-Zip 23.01 (x64) : Copyright (c) 1999-2023 Igor Pavlov : 2023-06-20"
vcase accept "7-Zip 24.09 (x64) : Copyright (c) 1999-2024 Igor Pavlov : 2024-11-29"
vcase accept "7-Zip (r) 25.01 (x64) : Copyright (c) 1999-2025 Igor Pavlov : 2025-08-03"
vcase accept "7-Zip (z) 26.06 (x64) : Copyright (c) 1999-2026 Igor Pavlov : 2026-11-06"
vcase accept "7-Zip [64] 25.01 : Copyright (c) 1999-2025 Igor Pavlov : 2025-08-03"
vcase accept "7-Zip 100.02 (x64) : Copyright"
vcase unknown "this is not a banner"
vcase unknown "p7zip Version 16.02"
mkpath "$WORK/deps/v" 7z; printf '#!/bin/sh\nexit 0\n' > "$WORK/deps/v/7z"; chmod +x "$WORK/deps/v/7z"; deprun "$WORK/deps/v" -y -t first -d "$WORK/no-such-dir"
eq "a 7z that prints nothing: exit 1" 1 "$RC"; out_has "  version not determined" "^Error: Could not determine 7z version; 7zip 23\\.01 or newer is required\\.$"
mkpath "$WORK/deps/v" 7z; printf '#!/bin/sh\necho "7-Zip 22.01 (x64)" >&2\nexit 7\n' > "$WORK/deps/v/7z"; chmod +x "$WORK/deps/v/7z"; deprun "$WORK/deps/v" -y -t first -d "$WORK/no-such-dir"
out_has "a 7z that exits non-zero after printing its banner is still read" "^Error: 7z version 22\\.01 detected"

echo "-- when the check runs"
mkpath "$WORK/deps/m" rhash; deprun "$WORK/deps/m" -y -t first -d "$WORK/no-such-dir"
out_has "a missing command beats a missing target directory (no file system check came first)" "^  - rhash$"; out_lacks "  the directory is not even looked at" "Target directory"
deprun "$P" -y -t first -d "$WORK/no-such-dir"; out_has "with all commands present the directory error appears" "Target directory \".*no-such-dir\" does not exist"
deprun "$WORK/deps/m" --creator-note x -d "$d"; out_has "an option contract error (pure Bash) is reported before the dependency check" "Option '--creator-note' requires non-interactive mode"; out_lacks "  and the missing command is not mentioned" "required commands"
deprun "$WORK/deps/m" -y -t first -d "$d" --creator-note-file "$WORK/nonexistent.txt"
out_has "a Creator's Note file is examined after the dependency check (it needs stat and tr)" "^  - rhash$"; out_lacks "  so its error is not shown yet" "Creator's Note file"
mkdir -p "$WORK/deps/empty"
for a in --help -h --version -v --ram-usage-guide --_complete-flags; do
  deprun "$WORK/deps/empty" $a; if [ "$RC" = 0 ] && ! strip < "$OUT" | grep -a -q 'required commands'; then ok "$a needs none of the commands (empty PATH): exit 0"; else bad "$a needs none of the commands (empty PATH): exit 0" "rc=$RC"; fi
done

echo "-- the Bash version check (the block is run with a pretend version)"
blk=$(awk '/^dep_errors=\(\)$/{p=1} p{print} p&&/^fi$/{exit}' "$SCRIPT")
if [ -n "$blk" ] && printf '%s\n' "$blk" | grep -q BASH_VERSINFO; then
  b2=${blk//BASH_VERSINFO/BV}; b2=${b2//BASH_VERSION/BVS}
  bv() { "$BASH_BIN" -c 'BV=('"$1"'); BVS='"$2"'; '"$b2"'; printf "%s\n" "${dep_errors[@]}"' 2>&1; }
  for v in "4 4 0:4.4.0" "5 0 0:5.0.0" "5 1 16:5.1.16"; do
    got=$(bv "${v%%:*}" "${v##*:}"); eq "Bash ${v##*:} is refused" "Bash ${v##*:} detected; Bash 5.2 or newer is required." "$got"
  done
  for v in "5 2 0:5.2.0" "5 2 37:5.2.37" "5 3 9:5.3.9" "6 0 0:6.0.0"; do
    got=$(bv "${v%%:*}" "${v##*:}"); eq "Bash ${v##*:} is accepted" "" "$got"
  done
else skip "the Bash version check" "the check block was not found in the expected form"; fi
