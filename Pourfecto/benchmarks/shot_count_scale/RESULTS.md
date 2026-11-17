# Results

Data: `results/scale_results_<solver>.csv` (every cell, skipped cells included with their reason), `results/scale_results_SCIP_tempest.csv` (SCIP, 1000 and 4000 wells, rerun after a crash), `results/summary_tables.md` and `results/summary_all.csv`. Apple M-series laptop, 8 cores, 16 GB, Julia 1.12.4, shared with other running sessions, so times are indicative. One run per cell.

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

## 2. SCIP

Total seconds per cell. `*` means the objective hit its time limit (the number is then about 600 s for a MILP objective, two solves of 300 s each).

| Objective | 8 targets | 50 | 200 | 96 wells | 384 | 1000 | 4000 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| min_cost_flow | 18.5 | 2.4 | 136.5 | 12.6 | 60.8 | planning failed | skipped |
| min_active_flow | 2.9 | 2.6 | 139.8 | 18.8 | 72.2 | skipped | 964.1* |
| min_aspirations | 1.0 | 3.5 | 742.8* | 18.6 | 72.2 | skipped | 1202.2* |
| probe_weighted | 0.8 | 2.1 | 78.5 | 9.8 | 68.7 | skipped | 204.9 |
| probe_int_shots | 0.6 | 2.3 | 687.2* | 9.8 | 79.4 | skipped | 178.0 |

- SCIP's planning QP dominates: 70 to 136 s at 200 vessels (versus 0.07 s on Gurobi), 54 to 69 s at 384 wells (0.4 s on Gurobi).
- Planning at 1000 wells found no feasible solution in 300 s (the three planning attempts took 480 s), so the objectives at 1000 wells were skipped. At 4000 wells planning did finish (95 to 114 s). This is inconsistent: planning succeeded on the larger instance and failed on the smaller one. The cause was not investigated.
- Time-limited cells: `min_aspirations` and `probe_int_shots` at 200 vessels (gaps 0.76 and 0.024), and `min_active_flow` and `min_aspirations` at 4000 wells (no bound reported, gap 1e20). `probe_int_shots` at 4000 wells finished in 17.6 s and `probe_weighted` in 15.5 s, so the probes were solved where the existing indicator objectives were not.
- `min_cost_flow` at 4000 wells was skipped by the rule that a failure at 1000 blocks larger sizes, although planning might have succeeded there.
- The size at which an objective alone passes 60 s on SCIP: `min_aspirations` and `probe_int_shots` by 200 vessels, `min_active_flow` and `min_aspirations` by 4000 wells.

## 3. HiGHS (reported separately, not compared)

Limit 60 s per solve, and no warm-up. The planning QP hit the limit at 8 targets (lv8, 120 to 533 s of planning in total) and at 384 wells, so its plans do not meet the targets (lv8 shows 28 shots against 44 from the other solvers; tm384 has 7680 to 8063 routes against 8064). At 96 wells planning finished (51 to 57 s). The objective stages themselves were fast (0.08 to 1.8 s) whenever they ran. `min_active_flow` and `min_aspirations` were skipped because HiGHS has no indicator constraints. All larger sizes were skipped after lv8 and tm384 hit the limit. Nothing here says whether the probes scale on HiGHS; only that planning is the limit.

## 4. Shot counts, probes, and compile counts

- `probe_weighted` against `probe_int_shots` at scale (Gurobi, shots at the piston limit of 1000 uL): lv50 198 against 197, lv200 811 against 800 (probe_int_shots equals the minimum, 800 = one shot per route for every route up to 1000 uL). The LP is 1.4 percent above the integer minimum at 200 vessels and matched exactly at 8 targets. On Tempest every shot is far below the limit, so both equal the route count (2016, 8064, 21000, 84000). SCIP gave the same pattern (lv50 199 against 197).
- Counted at the compiler limit (979.94 uL), the integer probe is worse than the LP: lv200 1134 shots against 1110, because `probe_int_shots` minimises shots at 1000 uL and so ignores the 979.94 uL reserve. The compiler writes 1147 dispenses for it against 1113 for `probe_weighted`. The probes would need the compiler limit as `kappa` on Nimbus (plan 6 conclusion 4); they were left unchanged here.
- Scheduler against compiled operations (Gurobi, `min_cost_flow`): lv8 16 routes, 3 aspirations, 44 compiled dispenses and 34 aspirates; lv50 102 routes and 278 dispenses; lv200 411 routes, 17 aspirations, 1110 dispenses and 822 aspirates. The scheduler count stays near the number of targets times two, the compiled count is about 2.7 times higher at these volumes.
- Compile time: 0.4 to 17 s at up to 200 vessels (the 16 s values at lv8 are JIT), 1.6 to 4.3 s at 96 and 384 wells.
- Tempest: compile writes one `.dl.txt` matrix per reagent pass, not an action list. At 96 and 384 wells the number of non-zero entries equals the scheduler's route count (2016 and 8064), and there are 4 passes for 21 sources, so there is no hidden cost on this instrument at these doses.
- On Nimbus, different objectives gave different compiled counts at lv50 (205 to 238 aspirates, 278 to 334 dispenses), by solver tie-breaks as in plan 6.

## Conclusions

1. On Gurobi both probes are cheap: the objective itself takes 0.02 s (LP) and 1.1 s (integer) at 200 large vessels, and 1.7 s and 3.3 s at 4000 wells. This is below `min_active_flow` and `min_aspirations`, which take 24 to 28 s at 4000 wells.
2. At 4000 wells a whole Pourfecto run takes 92 to 138 s on Gurobi, and 74 to 83 s of that is model building, which no objective changes. No objective by itself reaches 60 s on Gurobi in these runs.
3. On SCIP the integer probe is not safe at 200 vessels (time limit, gap 2.4 percent), although it solved at 4000 wells; the LP probe solved everywhere it ran. The existing indicator objectives time out on SCIP at the same sizes or larger. So an LP form meets a speed budget on both solvers, an integer form does so on Gurobi only in these runs.
4. HiGHS cannot be used at any tested size because of its planning QP, independent of the objective.
5. Counting shots at the compiler limit matters at these volumes: a 1000 uL target is one shot at the piston limit and two in the compiler.

## Unverified

- One run per cell on a shared machine; no repeats, so variance is unknown. SCIP planning times in particular varied between cells of the same instance (lv200: 70 to 136 s).
- SCIP planning at 1000 wells failed and at 4000 wells succeeded; not explained. SCIP results at 1000 and 4000 wells for `min_cost_flow`, and 1000 wells for all other objectives, are missing.
- Gurobi and SCIP both used default settings and one thread count (all cores); no tuning.
- HiGHS used a 60 s limit instead of 300 s.
- `sched_s` includes the extra `optimize!` the runner performs after the probe and MILP objectives, so a time-limited MILP objective appears as about 600 s. The 300 s limit applies per `optimize!` call; planning makes several calls (SCIP planning at 1000 wells took 480 s).
- The large-vessel family uses interchangeable 50 mL conical sources (up to 12 A and 6 B at 200 targets) and one volume (2000 uL). Other volumes and source types were not run. Nimbus deck capacity was not checked; the scheduler accepted the labware counts.
- Compilation was only attempted up to 384 wells and 200 vessels, and the Tempest compiled counts come from parsing `.dl.txt` matrices, checked only at 96 and 384 wells. Tempest is a bottle-to-plate dispenser with all shots far below its limit, so it does not test shot-count behaviour.
- The probes use the piston limit; on Nimbus the compiler limit is lower.
- The skip rule hides cells that might have finished, as listed in the tables.
