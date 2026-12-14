#!/usr/bin/env bash
. "$ROOT/lib/lib.sh"
echo "-- --ram-usage-guide: every table cell against an independent formula (7z peak, free-RAM floor, usable RAM)"
GiB=1048576
z() { local c=$(( $1 / 2 )); local o=$(( c + c / 8 + 1 )); echo $(( c * 5248512 + o * 524800 )); }
declare -A ENV=( [default]=$((3*GiB)) [128m]=131072 [512m]=524288 [1g]=$GiB [3g]=$((3*GiB)) [8g]=$((8*GiB)) [1024g]=$((1024*GiB)) )
for ek in default 128m 512m 1g 3g 8g 1024g; do
  ev=${ENV[$ek]}
  if [ "$ek" = default ]; then env -i PATH= "$BASH_BIN" "$SCRIPT" --ram-usage-guide > "$WORK/g.txt" 2>/dev/null; else env -i PATH= "$BASH_BIN" "$SCRIPT" --ram-usage-guide --env-ram-usage "$ek" > "$WORK/g.txt" 2>/dev/null; fi
  rows=0; badcells=0
  while IFS= read -r l; do
    if [[ $l =~ ^\|[[:space:]]*([0-9]+)(\ \(def\))?[[:space:]]*\|[[:space:]]*([0-9.]+)[[:space:]]*\|[[:space:]]*([0-9.]+)\ /[[:space:]]*([0-9.]+)\ /[[:space:]]*([0-9.]+)[[:space:]]*\|[[:space:]]*([0-9.]+)\ /[[:space:]]*([0-9.]+)\ /[[:space:]]*([0-9.]+)[[:space:]]*\| ]]; then
      rows=$((rows+1)); T=${BASH_REMATCH[1]}; zz=$(z "$T")
      got=("${BASH_REMATCH[@]:3}")
      read -ra want < <(awk -v z="$zz" -v e="$ev" -v G="$GiB" 'BEGIN{printf "%.4f %.4f %.4f %.4f %.4f %.4f %.4f", z/G, (z-G)/G, (z+8*G-G)/G, (z+16*G-G)/G, (z+e)/G, (z+8*G+e)/G, (z+24*G+e)/G}')
      for i in 0 1 2 3 4 5 6; do near "${got[$i]}" "${want[$i]}" || badcells=$((badcells+1)); done
    fi
  done < "$WORK/g.txt"
  if [ "$rows" = 15 ] && [ "$badcells" = 0 ]; then ok "guide table (--env-ram-usage $ek): 15 rows x 7 cells match"; else bad "guide table (--env-ram-usage $ek)" "rows=$rows wrong_cells=$badcells"; fi
done
