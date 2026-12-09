# Shot count scale benchmark

Fixes the speed budget for a shot-count cost objective before its form is chosen. Plan 6 (`../shot_count_cost`) measured 8 to 24 transfers. This benchmark times the current scheduling objectives and the two plan 6 probe objectives at plate scale (96 to 4,000 wells) and with up to 200 large vessels.

## Files

| File | Purpose |
| --- | --- |
| `generate_instances.jl` | Tempest plate instances and the large-vessel Nimbus instances |
| `run_benchmark.jl` | Sweeps one solver over every instance and objective, writes `results/scale_results_<solver>.csv` |
| `run_all.sh` | The sweep as it was run (Gurobi) |
| `summarise.jl` | Reads the CSVs, writes `results/summary_*.csv` and the tables used in `RESULTS.md` |
| `results/` | CSV data and run logs |
| `RESULTS.md` | Findings |

The probe objectives, `schedule_counts` and the node helpers come from `../shot_count_cost/shot_model.jl` unchanged. The large-vessel generator reuses `conical50`, `TARGET_MULTIPLIERS` and the reagents of `../shot_count_cost/generate_instances.jl`. The Tempest generator uses the reagents, doses and bottles of `../combinatorial_media_scaling/generate_problem.jl`.

## Instances

- `tm<N>` (Tempest, 20 reagents plus water from 1 L bottles): `N` filled wells in `ceil(N/384)` WP384 plates, each well 80 uL with a unique 0.1 to 1.0 uL dose of every reagent. N = 96, 384, 1000, 4000. The unfilled wells of the last plate stay empty. Each shot is far below the pipette limit, so shot count equals route count here; this family measures speed only.
- `lv<N>` (Nimbus, 50 mL conical targets): plan 6's `nimbus_conical_instance` with N targets instead of four. Target `i` gets `m_i * 2000` uL of reagent A and half of that of B, `m_i` cycling through 0.5, 1, 1.5, 2. Every A volume is at least 1000 uL, above the compiler limit of 979.94 uL. B volumes are 500 to 1000 uL, so some B shots stay below the limit. N = 8, 50, 200. The sources are as many 50 mL conicals of each reagent as the total volume needs at 90 percent fill, so the scheduler also chooses among interchangeable sources.

## Objectives and solvers

`min_cost_flow` (baseline), `min_active_flow`, `min_aspirations`, and the plan 6 probes `probe_weighted` (LP, weights from the planning solution) and `probe_int_shots` (MILP, integer shots per route at the piston limit). Each objective is run alone, as `pourfecto(objective=[o])` does, with a cold build and a cold planning solve, so the time per objective includes building the model and planning.

Solver: Gurobi, 300 s limit per `optimize!` call. The limit applies to each `optimize!` call, and planning and the MILP objectives make several, so `plan_s` and `sched_s` can exceed it. A time limit is a result: status, gap and the plan status are recorded. The runner also accepts SCIP and HiGHS, but their results are not kept: SCIP's planning QP took 70 to 136 s at 200 vessels and failed at 1000 wells, and HiGHS's planning QP hit its time limit at 8 targets (plan 6).

## Phases timed

- `build_s`: `build_scheduling_model` (planning model plus flow nodes and routing constraints).
- `plan_s`: `solve_planning_model` (QP, two to four solves; each has the 300 s limit).
- `sched_s`: the objective's own solve or solves, including adding its variables and constraints.

## Skipped cells

The sweep is capped. Every skipped cell is still written to the CSV with a reason in `status`:

- a cell (family, objective, solver) that did not finish OPTIMAL at size n is skipped at every larger size;
- when planning produced no solution for an instance, its remaining objectives are skipped;
- when the per-solver budget is spent, everything left is skipped.

Compilation (`PourfectoCore.compile`) is attempted up to 384 Tempest wells and 200 large vessels.

## Running

```bash
julia --project=Pourfecto -e 'using Pkg; Pkg.instantiate()'
julia --project=Pourfecto Pourfecto/benchmarks/shot_count_scale/run_benchmark.jl Gurobi 3 smoke   # quick check
bash Pourfecto/benchmarks/shot_count_scale/run_all.sh                                             # full sweep, run in the background (Gurobi only)
julia --project=Pourfecto Pourfecto/benchmarks/shot_count_scale/summarise.jl
```
