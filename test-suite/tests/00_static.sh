#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
echo "-- static checks"
check "script file is readable and non-empty" test -s "$SCRIPT"
check "bash -n (syntax) passes" bash -n "$SCRIPT"
if [ -n "${EXPECT_SHA3:-}" ]; then
  got=$(rhash --sha3-512 --simple "$SCRIPT" | cut -d' ' -f1)
  eq "SHA3-512 matches the expected hash" "$EXPECT_SHA3" "$got"
else
  skip "SHA3-512 matches the expected hash" "pass --sha3 <hex> to enable"
fi
if command -v shellcheck >/dev/null; then
  if sc=$(shellcheck -f gcc "$SCRIPT" 2>&1); then ok "ShellCheck is clean"; else bad "ShellCheck is clean" "$(printf '%s\n' "$sc" | head -4 | cut -c1-170 | tr '\n' '|')"; fi
else
  skip "ShellCheck is clean" "shellcheck is not installed"
fi
versions=$(grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+-[0-9]{4}-[0-9]{2}-[0-9]{2}' "$SCRIPT")
eq "version string appears in exactly 4 places" 4 "$(printf '%s\n' "$versions" | wc -l)"
eq "all version strings are identical" 1 "$(printf '%s\n' "$versions" | sort -u | wc -l)"
ver=$(printf '%s\n' "$versions" | head -1)
run_cleanser -v;  eq "-v exits 0" 0 "$RC";  out_has "-v prints the version ($ver)" "$ver"
eq "no 'GB' unit anywhere (GiB only)" 0 "$(grep -c 'GB' "$SCRIPT")"
width() { python3 -c 'import sys; print(max(len(l.rstrip("\n")) for l in sys.stdin))'; }
le "--help max width <= 80 columns" 80 "$("$BASH_BIN" "$SCRIPT" --help | width)"
le "--ram-usage-guide max width <= 77 columns" 77 "$("$BASH_BIN" "$SCRIPT" --ram-usage-guide | width)"
le "--ram-usage-guide table width <= 76 columns" 76 "$("$BASH_BIN" "$SCRIPT" --ram-usage-guide | grep '^[|+]' | width)"
eq "no 'single-file' wording (a game archive holds several files; the word is 'single-volume')" 0 "$(grep -c 'single-file' "$SCRIPT")"
eq "no markdown link syntax in the script (URLs are plain text)" 0 "$(grep -cE '\]\(https?://|\[https?://' "$SCRIPT")"
eq "SPDX license identifier on line 2 of the script" "# SPDX-License-Identifier: GPL-2.0-or-later" "$(sed -n 2p "$SCRIPT")"
COMPF="$(dirname "$SCRIPT")/completions/ps2_archive_cleanser.sh"
if [ -r "$COMPF" ]; then
  check "completion script: bash -n" "$BASH_BIN" -n "$COMPF"
  eq "completion script: SPDX license identifier on line 2" "# SPDX-License-Identifier: GPL-2.0-or-later" "$(sed -n 2p "$COMPF")"
  if command -v shellcheck >/dev/null 2>&1; then check "completion script: ShellCheck is clean" shellcheck "$COMPF"; else skip "completion script: ShellCheck is clean" "shellcheck is not installed"; fi
else skip "completion script checks" "no completions/ps2_archive_cleanser.sh next to the script"; fi
