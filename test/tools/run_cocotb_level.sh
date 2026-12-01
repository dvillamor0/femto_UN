#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Corre cada prueba cocotb de un nivel en su propia simulacion (COCOTB_TEST_FILTER) y guarda su .fst, .xml y .log
#   uso: run_cocotb_level.sh <nivel> <modulo_python> <dir_res> <jobs> [filtro_prueba]
# El entorno (SIM_BUILD, TOPLEVEL, VERILOG_SOURCES, COMPILE_ARGS, PYTHONPATH) lo pone el Makefile.
LEVEL=$1; PYFILE=$2; OUT=$3; JOBS=${4:-1}; ONLY=$5
mkdir -p "$OUT/$LEVEL"; rm -f "$OUT/$LEVEL"/*
grep -oE '^async def test_[A-Za-z0-9_]+' "$PYFILE" | awk '{print $3}' > "$OUT/$LEVEL/.list"
[ -n "$ONLY" ] && grep -E "$ONLY" "$OUT/$LEVEL/.list" > "$OUT/$LEVEL/.l2" && mv "$OUT/$LEVEL/.l2" "$OUT/$LEVEL/.list"
export LEVEL OUT
n=0; : > "$OUT/$LEVEL/.numbered"
while read -r t; do n=$((n+1)); printf '%02d %s\n' "$n" "$t" >> "$OUT/$LEVEL/.numbered"; done < "$OUT/$LEVEL/.list"
xargs -P "$JOBS" -L1 sh -c 'f="$0_$1"; \
  COCOTB_TEST_FILTER="[.]$1\$" COCOTB_RESULTS_FILE="$OUT/$LEVEL/$f.xml" COCOTB_PLUSARGS="+FST=$OUT/$LEVEL/$f.fst" \
  $MAKE_SIM > "$OUT/$LEVEL/$f.log" 2>&1' < "$OUT/$LEVEL/.numbered"
cat "$OUT/$LEVEL"/*.log > "$OUT/$LEVEL.log" 2>/dev/null
python3 "$(dirname "$0")/report_cocotb.py" "$OUT" "$LEVEL"
