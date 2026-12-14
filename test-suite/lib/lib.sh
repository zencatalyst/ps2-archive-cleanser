# shellcheck shell=bash
# shellcheck disable=SC2034  # variables here are used by the suites that source this file
# Shared helpers, sourced by every tests/NN_*.sh file (not meant to be run directly).
set -u
: "${SCRIPT:?}" "${WORK:?}" "${FIX:?}" "${RESULTS:?}" "${ROOT:?}"
FULL=${FULL:-0}
SHIMS=$ROOT/shims
SUITE_NAME=${SUITE_NAME:-suite}
BASH_BIN=$(command -v bash)
# Flags that make a run fast and non-interactive (the guards are overridden because test hosts are often small)
FAST=(-y -t first --force-with-risks --no-redump-verification --no-output-archives-test)

_emit() { printf '%s\t%s\t%s\n' "$1" "$SUITE_NAME" "$2" >> "$RESULTS"; }
ok()    { _emit PASS "$1"; printf '  ok     %s\n' "$1"; }
bad()   { _emit FAIL "$1"; printf '  FAIL   %s\n' "$1"; [ -n "${2:-}" ] && printf '         %s\n' "$2"; return 0; }
skip()  { _emit SKIP "$1"; printf '  skip   %s (%s)\n' "$1" "$2"; }
# known_issue <desc> <cmd...>: documents a known weakness. XFAIL = still present (fine), XPASS = it has been fixed.
known_issue() {
  local d=$1; shift
  if "$@" >/dev/null 2>&1; then _emit XPASS "$d"; printf '  XPASS  %s  (known issue appears fixed)\n' "$d"
  else _emit XFAIL "$d"; printf '  xfail  %s  (known issue)\n' "$d"; fi
}
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
eq()    { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$2], got [$3]"; fi; }
le()    { if [ "$3" -le "$2" ] 2>/dev/null; then ok "$1"; else bad "$1" "expected <= $2, got [$3]"; fi; }
strip() { sed -e 's/\x1b\[[0-9;]*[A-Za-z]//g' | tr '\r' '\n'; }
# out_has <desc> <ERE>: pattern present in the last run's output ; out_lacks: absent
out_has()   { if strip < "$OUT" | grep -aqE -- "$2"; then ok "$1"; else bad "$1" "pattern not found: $2 | $(strip < "$OUT" | tail -n 3 | tr '\n' '|' | cut -c1-200)"; fi; }
out_lacks() { if strip < "$OUT" | grep -aqE -- "$2"; then bad "$1" "unexpected pattern: $2"; else ok "$1"; fi; }
yes_if() { if "$@"; then echo yes; else echo no; fi; }
has()    { [[ $1 == *"$2"* ]]; }
progress_lines() { tr '\r' '\n' < "$1" | sed 's/\x1b\[K//' | grep -a 'Progress:'; }

# run_cleanser <args...>: runs the script, stdin from $STDIN (default /dev/null); output -> $OUT, exit status -> $RC
run_cleanser() {
  OUT="$WORK/out.$RANDOM$RANDOM"
  timeout "${TMO:-280}" "$BASH_BIN" "$SCRIPT" "$@" < "${STDIN:-/dev/null}" > "$OUT" 2>&1
  RC=$?
}
# newdir <name> [files...]: fresh working directory under $WORK/run (prints its path)
newdir() { local d="$WORK/run/$1"; shift; rm -rf "$d"; mkdir -p "$d"; [ $# -gt 0 ] && cp -- "$@" "$d"/; printf '%s' "$d"; }
snapall()   { find "$1" -printf '%p %y %s %T@\n' | sort; }
snapctime() { find "$1" -printf '%p %y %s %T@ %C@\n' | sort; }   # includes ctime: detects any write, even a metadata change
snapfiles() { find "$1" -type f -printf '%P %s %T@\n' | sort; }
leftovers() { find "$1" \( -name 'temporary-*' -o -name '*.tmp' -o -name '*.tmp[0-9]*' \) -print; }
live_procs() { ps -eo stat,comm | grep -E ' (7z|7zz|rhash|bchunk)$' | grep -v '^Z' || true; }
# near <a> <b> [tolerance]: |a-b| <= tolerance
near() { awk -v a="$1" -v b="$2" -v t="${3:-0.0101}" 'BEGIN{d=a-b; if(d<0)d=-d; exit !(d<=t)}'; }

# ---- fake /proc/meminfo (needs root, or a user namespace that allows bind-mounting over /proc) ----
FAKE_OK=0
if [ -n "${UNSHARE_OPTS:-}" ]; then FAKE_OK=1; fi
# with_meminfo_file <file> <cmd...>
with_meminfo_file() {
  local f=$1; shift
  # shellcheck disable=SC2086
  unshare $UNSHARE_OPTS "$BASH_BIN" -c 'mount --bind "$1" /proc/meminfo && shift && exec "$@"' x "$f" "$@"
}
# with_meminfo <total_kB> <available_kB> <cmd...>
with_meminfo() {
  local t=$1 a=$2; shift 2; local f="$WORK/meminfo.$RANDOM$RANDOM"
  awk -v t="$t" -v a="$a" '/^MemTotal:/{printf "MemTotal:       %d kB\n", t; next} /^MemAvailable:/{printf "MemAvailable:   %d kB\n", a; next} {print}' /proc/meminfo > "$f"
  with_meminfo_file "$f" "$@"
}
# run_cleanser_meminfo <total_kB> <available_kB> <args...>: like run_cleanser, with a faked /proc/meminfo
run_cleanser_meminfo() {
  local t=$1 a=$2; shift 2; OUT="$WORK/out.$RANDOM$RANDOM"
  with_meminfo "$t" "$a" timeout "${TMO:-60}" "$BASH_BIN" "$SCRIPT" "$@" < "${STDIN:-/dev/null}" > "$OUT" 2>&1
  RC=$?
}
need_fake_meminfo() { if [ "$FAKE_OK" = 1 ]; then return 0; fi; skip "$1" "cannot bind-mount a fake /proc/meminfo here (try running as root)"; return 1; }
need_full() { if [ "$FULL" = 1 ]; then return 0; fi; skip "$1" "slow test, enable with --full"; return 1; }
need_disk() { if [ "${WORK_ON_RAM:-0}" = 1 ]; then skip "$1" "the work directory is on a RAM-backed filesystem (use --workdir on a real disk)"; return 1; fi; return 0; }
# out_has_disk: like out_has, for checks that only make sense when the target is on a real disk
out_has_disk() { if [ "${WORK_ON_RAM:-0}" = 1 ]; then skip "$1" "RAM-backed work directory"; else out_has "$@"; fi; }
need_shm()  { if [ -n "${SHM:-}" ] && [ -d "$SHM" ]; then return 0; fi; skip "$1" "/dev/shm is not available"; return 1; }

# mkdat <file> <crc32> <sha1>: a one-game Redump-style DAT for "Test Game (USA)"
mkdat() {
  local sz; sz=$(stat -c %s "$FIX/ref/Test Game (USA).iso")
  cat > "$1" <<DAT
<?xml version="1.0"?>
<!DOCTYPE datafile PUBLIC "-//Logiqx//DTD ROM Management Datafile//EN" "http://www.logiqx.com/Dats/datafile.dtd">
<datafile>
	<header>
		<name>Sony - PlayStation 2</name>
		<description>Sony - PlayStation 2 - Datfile (1) (2026-11-01 00-00-00)</description>
		<version>2026-11-01 00-00-00</version>
	</header>
	<game name="Test Game (USA)">
		<description>Test Game (USA)</description>
		<rom name="Test Game (USA).iso" size="$sz" crc="$2" md5="d41d8cd98f00b204e9800998ecf8427e" sha1="$3"/>
	</game>
</datafile>
DAT
}
