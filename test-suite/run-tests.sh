#!/usr/bin/env bash
# Regression test suite runner for ps2_archive_cleanser.sh
set -u
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SCRIPT="${PS2_CLEANSER:-}"; FULL=0; KEEP=0; EXPECT_SHA3=""; SUITES=(); WORKDIR_OPT=""; TZ_OPT=""
usage() { cat <<USAGE
Usage: ./run-tests.sh [--script /path/to/ps2_archive_cleanser.sh] [options] [suite ...]

Options:
  --script PATH   script under test (or set PS2_CLEANSER); default: ../ps2_archive_cleanser.sh (repository layout)
  --full          also run the slow tests (120 MiB games, 8 GiB ISO cap, all thread counts)
  --sha3 HEX      expected SHA3-512 of the script (for example from the release notes)
  --keep          keep the temporary work directory
  --workdir DIR   where to create the work directory; must be on a real disk, not tmpfs/ramfs (default: the first
                  of $TMPDIR, /var/tmp, ~/.cache that is disk-backed; /tmp is a tmpfs on Fedora)
  --tz ZONE       run everything in this time zone (e.g. Asia/Kolkata); by default the host time zone is used
  --list          list the available suites and exit
  -h, --help      this help
Suites (default: all): $(cd "$ROOT/tests" && ls *.sh | sed 's/^[0-9]*_//; s/\.sh$//' | tr '\n' ' ')
USAGE
}
while [ $# -gt 0 ]; do
  case $1 in
    --script) SCRIPT=${2:?}; shift 2;;
    --full) FULL=1; shift;;
    --sha3) EXPECT_SHA3=${2:?}; shift 2;;
    --keep) KEEP=1; shift;;
    --workdir) WORKDIR_OPT=${2:?}; shift 2;;
    --tz) TZ_OPT=${2:?}; shift 2;;
    --list) (cd "$ROOT/tests" && ls *.sh | sed 's/^[0-9]*_//; s/\.sh$//'); exit 0;;
    -h|--help) usage; exit 0;;
    -*) echo "Unknown option: $1" >&2; usage >&2; exit 2;;
    *) SUITES+=("$1"); shift;;
  esac
done
[ -n "$SCRIPT" ] || SCRIPT="$ROOT/../ps2_archive_cleanser.sh"
[ -r "$SCRIPT" ] || { echo "Error: script not found or not readable: $SCRIPT (use --script PATH or set PS2_CLEANSER)" >&2; usage >&2; exit 2; }
SCRIPT=$(cd "$(dirname "$SCRIPT")" && pwd)/$(basename "$SCRIPT")

missing=()
for c in 7z rhash bchunk python3 timeout awk sed find; do command -v "$c" >/dev/null || missing+=("$c"); done
python3 -c 'import pycdlib' 2>/dev/null || missing+=("python3-pycdlib (pip install pycdlib)")
if [ ${#missing[@]} -gt 0 ]; then echo "Missing requirements: ${missing[*]}" >&2; exit 2; fi
if [ "${BASH_VERSINFO[0]}" -lt 5 ] || { [ "${BASH_VERSINFO[0]}" -eq 5 ] && [ "${BASH_VERSINFO[1]}" -lt 2 ]; }; then echo "Bash 5.2+ is required (the script under test refuses to run on older versions)" >&2; exit 2; fi

# The work directory must be disk-backed: on a tmpfs the script (correctly) treats the target as a ramdisk, which changes
# RAM requirements and summary text that the "disk mode" tests check, and page-cache tests cannot work.
ram_fs() { case "$(stat -f -c %T "$1" 2>/dev/null)" in tmpfs|ramfs) return 0;; esac; return 1; }
WORK_BASE=""
if [ -n "$WORKDIR_OPT" ]; then mkdir -p "$WORKDIR_OPT" 2>/dev/null; WORK_BASE=$WORKDIR_OPT
else
  for c in "${TMPDIR:-/tmp}" /var/tmp "${XDG_CACHE_HOME:-${HOME:-/nonexistent}/.cache}" "${HOME:-/nonexistent}"; do
    if [ -d "$c" ] && [ -w "$c" ] && ! ram_fs "$c"; then WORK_BASE=$c; break; fi
  done
  [ -n "$WORK_BASE" ] || WORK_BASE=${TMPDIR:-/tmp}
fi
WORK_ON_RAM=0; ram_fs "$WORK_BASE" && WORK_ON_RAM=1
WORK=$(mktemp -d "$WORK_BASE/ps2ct.XXXXXX") || exit 2
SHM=""; if [ -d /dev/shm ] && [ -w /dev/shm ]; then SHM=$(mktemp -d /dev/shm/ps2ct.XXXXXX 2>/dev/null || true); fi
cleanup() { [ "$KEEP" = 1 ] && { echo "Work directory kept: $WORK"; return; }; rm -rf "$WORK" "${SHM:-/nonexistent-ps2ct}"; }
trap cleanup EXIT
trap 'exit 130' INT TERM

# Can we fake /proc/meminfo? (needed by the RAM-model tests)
UNSHARE_OPTS=""
probe=$WORK/probe; : > "$probe"
if command -v unshare >/dev/null; then
  for o in "-m" "-Urm"; do
    # shellcheck disable=SC2086
    if unshare $o bash -c 'mount --bind "$1" /proc/meminfo' x "$probe" >/dev/null 2>&1; then UNSHARE_OPTS=$o; break; fi
  done
fi

FIX=$WORK/fixtures
echo "Generating fixtures..."
bigflag=(); [ "$FULL" = 1 ] && bigflag=(--big)
bash "$ROOT/fixtures/make-fixtures.sh" "$FIX" "${bigflag[@]}" >/dev/null || { echo "Fixture generation failed" >&2; exit 2; }

RESULTS=$WORK/results.tsv; : > "$RESULTS"
REAL_7Z=$(command -v 7z)
[ -n "$TZ_OPT" ] && export TZ="$TZ_OPT"
export ROOT SCRIPT WORK FIX RESULTS FULL EXPECT_SHA3 SHM UNSHARE_OPTS REAL_7Z WORK_ON_RAM

echo "Script under test: $SCRIPT"
echo "Work directory: $WORK ($(stat -f -c %T "$WORK" 2>/dev/null))$([ "$WORK_ON_RAM" = 1 ] && echo "  WARNING: RAM-backed, tests that need a disk-backed target are skipped; use --workdir")  | time zone: ${TZ:-host default}"
echo "Mode: $([ "$FULL" = 1 ] && echo full || echo quick) | fake /proc/meminfo: $([ -n "$UNSHARE_OPTS" ] && echo "yes ($UNSHARE_OPTS)" || echo no) | /dev/shm: $([ -n "$SHM" ] && echo yes || echo no)"
cd "$ROOT/tests" || exit 2
for f in *.sh; do
  name=${f#*_}; name=${name%.sh}
  if [ ${#SUITES[@]} -gt 0 ]; then
    hit=0; for s in "${SUITES[@]}"; do [ "$s" = "$name" ] && hit=1; done
    [ "$hit" = 1 ] || continue
  fi
  echo; echo "=== $name ==="
  SUITE_NAME=$name bash "$f"
done

pass=$(grep -c '^PASS' "$RESULTS"); fail=$(grep -c '^FAIL' "$RESULTS"); skipped=$(grep -c '^SKIP' "$RESULTS")
xf=$(grep -c '^XFAIL' "$RESULTS"); xp=$(grep -c '^XPASS' "$RESULTS")
echo; echo "================ SUMMARY ================"
echo "passed: $pass   failed: $fail   skipped: $skipped   known issues (xfail): $xf   fixed known issues (xpass): $xp"
if [ "$fail" -gt 0 ]; then echo; echo "Failures:"; awk -F'\t' '$1=="FAIL"{printf "  [%s] %s\n",$2,$3}' "$RESULTS"; fi
if [ "$xp" -gt 0 ]; then echo; echo "Known issues that now pass (move them into a normal suite):"; awk -F'\t' '$1=="XPASS"{printf "  [%s] %s\n",$2,$3}' "$RESULTS"; fi
[ "$fail" -eq 0 ]
