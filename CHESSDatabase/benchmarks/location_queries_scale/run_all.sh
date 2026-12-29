#!/bin/bash
# Runs the whole matrix, one process and one database per (labware, churn rounds) cell, smallest first so that a shape that
# was already too slow at a smaller scale is skipped at the larger ones. From the CHESS repo root:
#   BENCH_DIR=/path/with/10GB/free bash CHESSDatabase/benchmarks/location_queries_scale/run_all.sh
# Containment shapes run only at T=0 (the table does not depend on the ledger).
set -e
SCALES=${BENCH_SCALES:-"100 1000 10000 50000"}
DEPTHS=${BENCH_DEPTHS:-"0 2 6"}
for n in $SCALES; do
  for t in $DEPTHS; do
    julia --project=CHESSDatabase CHESSDatabase/benchmarks/location_queries_scale/run.jl "$n" "$t" 2>&1 \
      | grep -v "^┌ Warning: This database has\|^└ @ CHESSDatabase" | tee -a "${BENCH_LOG:-/dev/null}"
  done
done
