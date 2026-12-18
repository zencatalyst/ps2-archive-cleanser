#!/usr/bin/env bash
# collect-diagnostics.sh - run the test suite and save everything needed to diagnose failures.
#
# Lives next to run-tests.sh (the test-suite directory of the repository). Run:
#     bash collect-diagnostics.sh                                  # quick suite on ../ps2_archive_cleanser.sh
#     bash collect-diagnostics.sh --full                           # also the slow tests
#     bash collect-diagnostics.sh /path/to/ps2_archive_cleanser.sh --full --sha3 <hex>   # another script, verify the hash
# Everything after the optional script path is passed to run-tests.sh (options and suite names).
# It creates ./diag-<timestamp>/ with environment.txt and run.log, and a diag-<timestamp>.tar.gz of that directory.
# Attach the .tar.gz to an issue. environment.txt contains your user id and paths: look at it before sharing.
#
# run.log contains the DETAIL lines of every failure ("expected ..., got ..."), which the final "Failures:" list of
# the runner does not. That detail is what is needed to find the cause.

set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# the first argument is the script path when it looks like one (contains a "/" or ends in .sh); otherwise use the repository's script
case ${1:-} in
  -*|"") script="$here/../ps2_archive_cleanser.sh";;
  */*|*.sh) script=$1; shift;;
  *) script="$here/../ps2_archive_cleanser.sh";;
esac
[ -r "$script" ] || { echo "usage: $0 [/path/to/ps2_archive_cleanser.sh] [run-tests.sh options]   (script not readable: $script)" >&2; exit 2; }
[ -x "$here/run-tests.sh" ] || { echo "run-tests.sh not found next to this script ($here)" >&2; exit 2; }

out="$here/diag-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$out"

{
  echo "== date / user"; date; id; echo "TZ=${TZ:-<unset>} TMPDIR=${TMPDIR:-<unset>}"
  echo; echo "== system"; uname -a; head -4 /etc/os-release 2>/dev/null
  echo; echo "== tool versions"
  echo "bash:    $(bash --version | head -1)"
  echo "awk:     $(awk --version 2>&1 | head -1)"
  echo "sed:     $(sed --version 2>&1 | head -1)"
  echo "coreutils (stat): $(stat --version 2>&1 | head -1)"
  echo "grep:    $(grep --version 2>&1 | head -1)"
  echo "7z:      $(7z 2>&1 | head -2 | tr '\n' ' ')"
  echo "rhash:   $(rhash --version 2>&1 | head -1)"
  echo "bchunk:  $(bchunk 2>&1 | head -1)"
  echo "python3: $(python3 --version 2>&1) pycdlib: $(python3 -c 'import importlib.metadata as m; print(m.version("pycdlib"))' 2>&1 | tail -1)"
  echo "shellcheck: $(shellcheck --version 2>&1 | sed -n 2p)"
  echo "unshare: $(unshare --version 2>&1 | head -1)"
  echo; echo "== file systems (type)"
  for d in /tmp /var/tmp "$HOME" /dev/shm "$here"; do printf '%-28s %s\n' "$d" "$(stat -f -c %T "$d" 2>&1)"; done
  echo; df -h /tmp /var/tmp "$HOME" /dev/shm 2>&1
  echo; echo "== memory / cpu"; free -m; echo "nproc: $(nproc)  nproc --all: $(nproc --all)"
  echo; echo "== namespaces / SELinux (needed for the fake /proc/meminfo tests)"
  echo "unshare -m true  -> $(unshare -m true >/dev/null 2>&1 && echo ok || echo failed)"
  echo "unshare -Urm true -> $(unshare -Urm true >/dev/null 2>&1 && echo ok || echo failed)"
  echo "getenforce: $(getenforce 2>&1)"
  echo; echo "== script under test"; sha3=$(rhash --sha3-512 --simple "$script" 2>/dev/null | cut -c1-128); echo "$script"; wc -lc "$script"; echo "sha3-512: $sha3"
  bash "$script" -v 2>&1 | head -2
} > "$out/environment.txt" 2>&1

echo "Running the suite (this can take several minutes); full output goes to $out/run.log"
"$here/run-tests.sh" --script "$script" "$@" 2>&1 | tee "$out/run.log" | grep -a -E '^(=== |Work directory|Mode:|passed:|Script under test)' 
echo
echo "---- failures with their detail lines ----"
grep -a -A3 -E '^  FAIL ' "$out/run.log" | head -150

tar -czf "$out.tar.gz" -C "$here" "$(basename "$out")" 2>/dev/null && echo && echo "Saved: $out.tar.gz  (attach this file to an issue)"
