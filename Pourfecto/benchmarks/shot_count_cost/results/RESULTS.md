# Results

Data: `shot_count_results.csv` (169 rows, all solves OPTIMAL, no compile errors) and `compiler_survey.csv`. Times are from a shared machine and are indicative only.

## 1. Hidden cost on Nimbus

Per instance, `min_cost_flow` on Gurobi. All five objectives give identical schedules on every Nimbus instance except where noted in section 2.

| Instance | Scheduler routes | Scheduler aspirations | Shots at 1000 uL | Shots at 979.94 uL | Compiled aspirates | Compiled dispenses |
| --- | --- | --- | --- | --- | --- | --- |
| nc600 | 8 | 2 | 9 | 9 | 6 | 9 |
| nc1000 | 8 | 2 | 10 | 13 | 9 | 13 |
| nc1500 | 8 | 2 | 15 | 16 | 12 | 16 |
| nc2000 | 8 | 2 | 16 | 22 | 17 | 22 |
| nc3000 | 8 | 2 | 25 | 28 | 24 | 28 |
| np900 | 24 | 1 | 24 | 24 | 24 | 24 |
| np1500 | 24 | 1 | 48 | 48 | 48 | 48 |
| np2000 | 24 | 1 | 48 | 72 | 49 | 72 |

- The scheduler count stays constant as volume grows. The compiled dispense count grows from 9 to 28 (conical) and from 24 to 72 (plate).
- Compiled dispenses equal the count at the compiler's effective capacity of 979.94 uL in every case. Counting at the piston limit of 1000 uL underestimates: a 1000 uL target is one shot by the piston limit and two shots in the compiler (nc1000: 10 vs 13; np2000: 48 vs 72).
- Compiled aspirates are close to the compiled dispenses, so the scheduler's aspiration count (1 to 2) does not describe the physical aspirations either.

## 2. Probe comparison

Manual instances (Gurobi, shots by the piston limit, summed over mn150, mn400, mn800, mn1500):

| Objective | `enforce_minimum_shot=false` | `enforce_minimum_shot=true` |
| --- | --- | --- |
| min_cost_flow | 84 | 115 |
| min_active_flow | 73 | 68 |
| min_aspirations | 73 | 54 |
| probe_weighted | 41 | 41 |
| probe_int_shots | 41 | 41 |

- With two pipette sizes the current objectives use 1.8 to 2.8 times the minimum shot count (mn1500: 40 vs 15 for `min_cost_flow` vs either probe).
- `probe_weighted` matched `probe_int_shots` on every manual instance on Gurobi and SCIP.
- On Nimbus there is one pipette size, so shot count is fixed by volume and every objective gives the same schedule. The two exceptions are solver tie-breaks: SCIP `probe_int_shots` on the plate instances used 93 routes against 72, and `min_active_flow` used 6 aspirations on plates against 3.
- The probes count shots at the piston limit, so on Nimbus they would need the 979.94 uL limit to match the compiler.

## 3. Tractability

| Solver | Largest scheduling solve | Largest planning solve | Notes |
| --- | --- | --- | --- |
| Gurobi | 0.52 s (`min_active_flow`, conical) | 0.04 s | Probes under 0.06 s |
| SCIP | 0.86 s (`min_active_flow`, conical) | 0.04 s | Probes under 0.03 s |
| HiGHS | under 0.03 s | 10 to 30 s (time limit) | Planning QP is the bottleneck |

- Both probes stay tractable on Gurobi and SCIP at these sizes. `probe_int_shots` adds one integer variable per route and was not slower than the current indicator objectives.
- HiGHS solved the scheduling LP and MILP stages quickly, but its planning QP hit the time limit on every run and returned plans that did not meet the targets (`plan_error` 0.5 to 1.0). HiGHS results are therefore not valid comparisons. The limit is caused by the planning model, not by the probes.
- Instances have 8 to 24 transfers. Scaling to larger designs was not tested.

## 4. Other instruments

`compiler_survey.csv`: a volume of 2.5 times the pipette limit was requested per configuration.

- Nimbus: split into 3 shots, maximum shot 979.9 uL.
- All generic instruments tested (`single_channel`, `p1000`, the registered `p200`, `p20` and `p2`, a true 200 uL head, `p1000_8_*`, `p100_8_*`, `p10_8_*`, `eight_channel_*`, `plate_master`): one `transfer_table.csv` row carrying the full volume. The compiler does not split, so a volume above the pipette limit is passed to the instrument unsplit.
- Not tested: `nimbus_four_channel`, `cobra`, `mantis`, `tempest` (no tried target held more than one shot). The source code shows NimbusFourChannel splits like Nimbus, but this was not exercised.
- The registered `p200`, `p20` and `p2` configurations use the p1000 head, so their limit is 1000 uL.

## Conclusions

1. On Nimbus the scheduler sees 8 to 24 operations while the compiler writes 9 to 72 dispenses. The gap is volume dependent and not visible to any current objective.
2. Shot count only changes the schedule where the scheduler can choose between pipettes (manual configurations). There a shot-count objective cuts shots by 40 to 65 percent compared with `min_cost_flow` in these instances.
3. A volume-weighted LP (`probe_weighted`) reproduced the integer shot-count result on every manual instance and stays an LP, so it works on HiGHS apart from the planning QP.
4. Any shot-count objective on Nimbus should use the compiler limit (979.94 uL), not the piston limit.

## Unverified

- Timings are from a shared machine.
- Instances are small; larger designs are untested.
- HiGHS plans were time-limited and wrong.
- `probe_weighted` weights use `V*` from planning. `stale_V` in the CSV shows `V*` often differs from the final `V`; it matched here but this is not guaranteed.
- NimbusFourChannel, Cobra, Mantis and Tempest compiler behaviour was not exercised.
- Compiled counts are parsed from output files, which was checked only for the formats above.
