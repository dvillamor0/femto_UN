#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Ejecuta cada prueba de un nivel en su propia simulacion y guarda su .fst y su .log
#   uso: run_level.sh <sim.vvp> <dir_resultados_nivel> <jobs> [numero_de_prueba]
VVPBIN=${VVP:-vvp}
SIM=$1; OUT=$2; JOBS=${3:-1}; ONLY=$4
mkdir -p "$OUT"; rm -f "$OUT"/*.log "$OUT"/*.fst
$VVPBIN "$SIM" +LIST | awk '/^[0-9]+ /{print $1 ":" $2}' > "$OUT/.list"
[ -n "$ONLY" ] && awk -F: -v t="$ONLY" '$1==t' "$OUT/.list" > "$OUT/.list2" && mv "$OUT/.list2" "$OUT/.list"
export SIM OUT VVPBIN
xargs -P "$JOBS" -I{} sh -c 'n=${1%%:*}; nm=${1#*:}; f=$(printf "%02d" "$n")_$nm; \
   $VVPBIN "$SIM" -fst +T=$n +FST="$OUT/$f.fst" > "$OUT/$f.log" 2>&1' _ {} < "$OUT/.list"
cat "$OUT"/*.log > "$OUT.log"
grep -h '^RESULT' "$OUT.log" | awk -F'|' '{printf "%-5s %-16s %2s %-46s (%s checks)\n", $5, $2, $3, $4, $6}'
! grep -q '^RESULT.*|FAIL|' "$OUT.log"
