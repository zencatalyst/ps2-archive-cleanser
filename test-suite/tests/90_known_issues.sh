#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# Known weaknesses are listed here with known_issue <description> <command...>: reported as XFAIL while present and
# as XPASS once fixed; neither counts as a failure. When one starts passing, move it into a normal suite.
# (The maintainer chose not to show a final 100% progress value, so that is not tracked here.)
#
# Fixed and now covered by normal tests: the empty PS2-Games directories and the deferred moves (62_duplicates.sh,
# 63_gamesdir.sh), unusable TMPDIR and failing mktemp (76_diagnostics.sh), and the different rounding of the archive list and the
# totals on exactly half-way sizes (78_discovery.sh, "one rounding rule").
echo "-- (no known issues at the moment)"
