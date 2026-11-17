#!/bin/bash
# The sweep as it was run for RESULTS.md: Gurobi, SCIP, HiGHS one after another so timings do not compete for cores.
# Budgets are hours per solver. HiGHS uses a 60 s limit (its planning QP otherwise takes about 15 minutes per cell).
# The reported run had to rerun the SCIP Tempest tail (1000 and 4000 wells) separately after a crash in the failure-row
# schema of an earlier version of run_benchmark.jl, hence the last line; results/scale_results_SCIP_tempest.csv holds it.
cd "$(dirname "$0")/../../.." || exit 1
R=Pourfecto/benchmarks/shot_count_scale
julia --project=Pourfecto $R/run_benchmark.jl Gurobi 3 > $R/results/log_Gurobi.txt 2>&1
julia --project=Pourfecto $R/run_benchmark.jl SCIP 2.5 > $R/results/log_SCIP.txt 2>&1
TIMELIMIT=60 julia --project=Pourfecto $R/run_benchmark.jl HiGHS 1.5 > $R/results/log_HiGHS.txt 2>&1
ONLY=tempest:1000,4000 julia --project=Pourfecto $R/run_benchmark.jl SCIP 1.5 > $R/results/log_SCIP_tempest_tail.txt 2>&1
