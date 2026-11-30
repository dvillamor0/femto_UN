#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Resumen de resultados: lee las lineas RESULT|nivel|n|nombre|PASS/FAIL|checks|fallos|ns de results/<perfil>/*.log
RES=${1:-results/standard}
OUT=$RES/summary.txt
{
  echo "Resumen de pruebas ($RES)"
  printf "%-18s %6s %6s %6s\n" nivel total pass fail
  for f in "$RES"/*.log; do
    [ -f "$f" ] || continue
    lvl=$(basename "$f" .log)
    grep -h '^RESULT' "$f" | awk -F'|' -v l="$lvl" '{t++; if ($5=="PASS") p++; else {fl++; bad=bad "\n    FAIL " $3 " " $4}} END {printf "%-18s %6d %6d %6d%s\n", l, t, p, fl, bad}'
  done
} | tee "$OUT"
