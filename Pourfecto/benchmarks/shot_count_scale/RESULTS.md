# Results

Data: `results/scale_results_Gurobi.csv` (every cell, skipped cells included with their reason), `results/summary_all.csv` and `results/log_Gurobi.txt`. Only Gurobi is reported; SCIP and HiGHS were run and dropped (SCIP's planning QP took 70 to 136 s at 200 vessels and failed at 1000 wells, HiGHS's planning QP hit its time limit at 8 targets). Apple M-series laptop, 8 cores, 16 GB, Julia 1.12.4, shared with other running sessions, so times are indicative. One run per cell.

"Time" below is the total of a cold run: model build, planning QP, then the objective. Build and planning are the same for every objective, so the objective's own share is given separately.

## 1. Gurobi

All 35 cells finished OPTIMAL and none came near the 300 s limit.

Total seconds per cell (build + plan + objective):

| Objective | 8 targets | 50 | 200 | 96 wells | 384 | 1000 | 4000 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| min_cost_flow | 17.4 (JIT) | 1.7 | 7.3 | 14.7 (JIT) | 11.2 | 28.3 | 99.5 |
| min_active_flow | 1.4 | 1.9 | 7.8 | 10.9 | 13.6 | 28.6 | 119.8 |
| min_aspirations | 0.9 | 1.8 | 12.2 | 10.8 | 12.2 | 27.4 | 138.3 |
| probe_weighted | 0.5 | 1.8 | 7.2 | 10.3 | 9.8 | 23.0 | 91.6 |
| probe_int_shots | 0.4 | 2.3 | 8.9 | 10.2 | 9.8 | 24.0 | 107.5 |

The first cell of each family includes compilation time of the benchmark code (17 s at 8 targets, 15 s at 96 wells); ignore those two.

The objective's own time, at the largest sizes (200 vessels / 4000 wells):

| Objective | 200 vessels | 4000 wells |
| --- | --- | --- |
| min_cost_flow | 0.02 s | 4.1 s |
| min_active_flow | 0.44 s | 24.4 s |
| min_aspirations | 5.0 s | 28.4 s |
| probe_weighted | 0.02 s | 1.7 s |
| probe_int_shots | 1.1 s | 3.3 s |

- The total passes 60 s only at 4000 wells, for every objective including the baseline. Build time is 74 to 83 s of that and is the same for all objectives. Build time grows about linearly with wells (7 s at 384, 20 s at 1000, 75 s at 4000; 0.9 million variables, 88,704 valid routes).
- The objective's own solve never passes 60 s on Gurobi. The two existing MILP objectives are the slowest (24 to 28 s at 4000 wells). `probe_int_shots` costs 3.3 s there (1.6 s above `probe_weighted`) and is well below `min_active_flow`.
- Planning time on Gurobi is 6 to 14 s at 4000 wells.

## 2. Shot counts, probes, and compile counts

- `probe_weighted` against `probe_int_shots` at scale (Gurobi, shots at the piston limit of 1000 uL): lv50 198 against 197, lv200 811 against 800 (probe_int_shots equals the minimum, 800 = one shot per route for every route up to 1000 uL). The LP is 1.4 percent above the integer minimum at 200 vessels and matched exactly at 8 targets. On Tempest every shot is far below the limit, so both equal the route count (2016, 8064, 21000, 84000).
- Counted at the compiler limit (979.94 uL), the integer probe is worse than the LP: lv200 1134 shots against 1110, because `probe_int_shots` minimises shots at 1000 uL and so ignores the 979.94 uL reserve. The compiler writes 1147 dispenses for it against 1113 for `probe_weighted`. The probes would need the compiler limit as `kappa` on Nimbus (plan 6 conclusion 4); they were left unchanged here.
- Scheduler against compiled operations (Gurobi, `min_cost_flow`): lv8 16 routes, 3 aspirations, 44 compiled dispenses and 34 aspirates; lv50 102 routes and 278 dispenses; lv200 411 routes, 17 aspirations, 1110 dispenses and 822 aspirates. The scheduler count stays near the number of targets times two, the compiled count is about 2.7 times higher at these volumes.
- Compile time: 0.4 to 17 s at up to 200 vessels (the 16 s values at lv8 are JIT), 1.6 to 4.3 s at 96 and 384 wells.
- Tempest: compile writes one `.dl.txt` matrix per reagent pass, not an action list. At 96 and 384 wells the number of non-zero entries equals the scheduler's route count (2016 and 8064), and there are 4 passes for 21 sources, so there is no hidden cost on this instrument at these doses.
- On Nimbus, different objectives gave different compiled counts at lv50 (205 to 238 aspirates, 278 to 334 dispenses), by solver tie-breaks as in plan 6.

## Conclusions

1. On Gurobi both probes are cheap: the objective itself takes 0.02 s (LP) and 1.1 s (integer) at 200 large vessels, and 1.7 s and 3.3 s at 4000 wells. This is below `min_active_flow` and `min_aspirations`, which take 24 to 28 s at 4000 wells.
2. At 4000 wells a whole Pourfecto run takes 92 to 138 s on Gurobi, and 74 to 83 s of that is model building, which no objective changes. No objective by itself reaches 60 s on Gurobi in these runs.
3. Counting shots at the compiler limit matters at these volumes: a 1000 uL target is one shot at the piston limit and two in the compiler.

## Unverified

- One run per cell on a shared machine; no repeats, so variance is unknown.
- Gurobi used default settings and one thread count (all cores); no tuning.
- `sched_s` includes the extra `optimize!` the runner performs after the probe and MILP objectives, so a time-limited MILP objective appears as about 600 s. The 300 s limit applies per `optimize!` call; planning makes several calls (SCIP planning at 1000 wells took 480 s).
- The large-vessel family uses interchangeable 50 mL conical sources (up to 12 A and 6 B at 200 targets) and one volume (2000 uL). Other volumes and source types were not run. Nimbus deck capacity was not checked; the scheduler accepted the labware counts.
- Compilation was only attempted up to 384 wells and 200 vessels, and the Tempest compiled counts come from parsing `.dl.txt` matrices, checked only at 96 and 384 wells. Tempest is a bottle-to-plate dispenser with all shots far below its limit, so it does not test shot-count behaviour.
- The probes use the piston limit; on Nimbus the compiler limit is lower.
