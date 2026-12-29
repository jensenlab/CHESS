#!/bin/bash
# The sweep as it was run for RESULTS.md: Gurobi only. The budget is in hours.
# SCIP and HiGHS were also run and their results dropped (see RESULTS.md); run_benchmark.jl still accepts them.
cd "$(dirname "$0")/../../.." || exit 1
R=Pourfecto/benchmarks/shot_count_scale
julia --project=Pourfecto $R/run_benchmark.jl Gurobi 3 > $R/results/log_Gurobi.txt 2>&1
