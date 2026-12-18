#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
# The progress percentage is parsed from 7-Zip's -bsp1 output, which also contains the file name.
# A '%' in a game's file name must not be mistaken for the progress, and a leading-zero number must not abort the run.

echo "-- the script's percentage parser, fed with realistic 7-Zip output shapes"
# Current scripts have a parse_7z_percent() helper; older ones had the pipeline inline (twice). Both are supported here.
fn="$WORK/p7.txt"; awk '/^parse_7z_percent\(\) \{/{p=1} p{print} p&&/^}/{exit}' "$SCRIPT" > "$fn"
mapfile -t plines < <(grep -E 'parsed_pct=\$\(tail -c' "$SCRIPT")
if [ -s "$fn" ]; then
  ok "the progress parser is one shared helper, parse_7z_percent() (extraction and compression use the same code)"
  eq "no inline copies of the parsing pipeline are left" 1 "${#plines[@]}"   # the single copy lives inside the helper
  parse_file() { "$BASH_BIN" -c ". '$fn'; parse_7z_percent '$1'"; }
else
  eq "the script has two inline progress parsers (Step 3 extraction and Step 8 compression)" 2 "${#plines[@]}"
  parse_file() { local line="${plines[0]}"; line=${line//\"\$compress_log\"/\"\$1\"}; line=${line//\"\$extract_log\"/\"\$1\"}; ( eval "$line"; printf '%s' "$((10#${parsed_pct:-0}))" ); }
fi
parse() { printf "$@" > "$WORK/plog"; parse_file "$WORK/plog"; }
eq "redraw line, name with '50%'"         62 "$(parse '\b\b\b  62%% 1 + Game 50%% Edition (USA).iso\b\b\b')"
eq "percent-only update"                  75 "$(parse '\r 75%%\r')"
eq "extraction style, name with '08%'"    3  "$(parse '  3%% - Game 08%% (USA).iso')"
eq "no progress token at all (name only)" 0  "$(parse 'Game 50%% Edition (USA).iso')"
eq "empty log"                            0  "$(parse '')"
eq "latest of several updates wins"       41 "$(parse '\b\b 12%% 1 + a.iso\b\b\b  41%% 1 + a.iso')"
eq "leading-zero token (08%) is read as 8, no octal error" 8 "$(parse '  08%% 1 + a.iso')"
eq "100%"                                 100 "$(parse '\r100%%\r')"
if [ -s "$fn" ]; then
  eq "a value above 100% is capped at 100" 100 "$(parse '\r105%%\r')"
  eq "a missing log file gives 0" 0 "$(parse_file "$WORK/does-not-exist")"
fi

echo "-- real 7-Zip output for a name containing '77%': the parsed value must keep moving"
w="$WORK/pp"; rm -rf "$w"; mkdir -p "$w"; head -c 40000000 /dev/urandom > "$w/Game 77% Edition (USA).iso"
( cd "$w" && 7z a -t7z -m0=LZMA2 -mmt=1 -mx5 -bb0 -bse0 -bsp1 -snl x.7z "Game 77% Edition (USA).iso" > log.txt 2>&1 ) &
bgpid=$!; vals=""
for _ in $(seq 1 40); do
  sleep 0.2; kill -0 $bgpid 2>/dev/null || break
  v=$(parse_file "$w/log.txt"); [ "$v" != 0 ] && vals="$vals $v"
done
wait $bgpid
distinct=$(printf '%s\n' $vals | sort -un | wc -l)
if [ "$distinct" -ge 2 ]; then ok "progress rises while 7z runs (samples:${vals:0:60})"; else bad "progress rises while 7z runs" "frozen? samples:$vals"; fi
check "the name's '77' is not what gets reported" bash -c '[ "$(printf "%s\n" $1 | sort -un | tr "\n" " ")" != "77 " ]' x "$vals"
rm -rf "$w"

echo "-- Step 3 extraction loop, with simulated 7z x progress output (a shim prints it and waits 3 s)"
extract_case() { # id, printf text, description, expected last value, forbidden value
  local d; d=$(newdir "px$1" "$FIX"/iso/*.7z)
  PATH="$SHIMS/7z-slowx:$PATH" SHIM_X_TEXT="$2" SHIM_X_SLEEP=3 TMO=60 run_cleanser "${FAST[@]}" -d "$d"
  eq "$3: run completes" 0 "$RC"
  out_lacks "$3: no printf/octal error" "octal|invalid number"
  samples=$(progress_lines "$OUT" | grep -av 'Pass' | sed -E 's/.*Progress: *([0-9]+)%.*/\1/' | tr '\n' ' ')
  eq "$3: the real token ($4) is displayed" yes "$(case " $samples" in *" $4 "*) echo yes;; *) echo no;; esac)"
  [ -n "$5" ] && eq "$3: the number in the file name ($5) is not displayed" no "$(case " $samples" in *" $5 "*) echo yes;; *) echo no;; esac)"
}
extract_case 1 '  3% - Game 08% (USA).iso' "name with 08%" 3 8
extract_case 2 '\r  75%\r' "percent-only update" 75 ""
extract_case 3 '\b\b\b\b  42% 1 - Game 50% Edition (USA).iso\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b                  \b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b\b' "backspace redraw, name with 50%" 42 50
extract_case 4 '  007% 1 - x.iso' "leading-zero progress token 007%" 7 ""

if need_full "real 120 MiB games whose names contain '50%' and '08%'"; then
  echo "-- (full) real compression pass for names containing a percent sign"
  px="$WORK/px"; rm -rf "$px"; mkdir -p "$px/src" "$px/run"
  ( cd "$px/src" && 7z x -y -bso0 -bsp0 "$FIX/big/Big Game (USA).7z" >/dev/null )
  for n in "Game 50% Edition (USA)" "Game 08% (USA)"; do
    ( cd "$px/src" && cp "Big Game (USA).iso" "$n.iso" && 7z a -t7z -mx0 -bso0 -bsp0 "$px/run/$n.7z" "$n.iso" >/dev/null && rm "$n.iso" )
  done
  TMO=280 run_cleanser "${FAST[@]}" -d "$px/run"
  eq "both games are processed" 0 "$RC"
  out_lacks "no octal / arithmetic errors" "octal|syntax error|unbound variable"
  for n in "Game 50% Edition (USA)" "Game 08% (USA)"; do
    strip < "$OUT" | awk -v g="$n" '/Processing:/{cur=(index($0,g)>0)} cur' | grep -a 'Pass' | sed -E 's/.*Progress: *([0-9]+)%.*/\1/' > "$WORK/pcts.txt"
    eq "[$n] game-pass progress never decreases" 0 "$(awk 'NR>1 && $1<p {b++} {p=$1} END{print b+0}' "$WORK/pcts.txt")"
    eq "[$n] game-pass progress passes 90%" yes "$(awk '{if ($1>m) m=$1} END{print (m>=90) ? "yes" : "no"}' "$WORK/pcts.txt")"
    eq "[$n] progress is not frozen (more than 5 distinct values)" yes "$(sort -un "$WORK/pcts.txt" | awk 'END{print (NR>5) ? "yes" : "no"}')"
  done
  rm -rf "$px"
fi
