# Shot count cost benchmark

Measures how much of the physical operation count is invisible to the scheduler's objectives, and whether two probe objectives that count shots stay tractable.

A volume above one pipette's capacity is performed as several shots. The scheduler variable `Q[a,d]` is one operation (head placement `a` to well `d`) regardless of how many shots the volume needs. The compiler splits oversized volumes afterwards (Nimbus and NimbusFourChannel only). The difference between the scheduler count and the compiled count is the hidden cost.

## Files

| File | Purpose |
| --- | --- |
| `generate_instances.jl` | Instance families and volume sweeps |
| `shot_model.jl` | Shot-count helpers, the two probe objectives, a timed copy of `PourfectoCore.scheduler` |
| `run_benchmark.jl` | Runs instances x objectives x solvers, compiles each schedule, writes `results/shot_count_results.csv` |
| `compiler_survey.jl` | Per configuration, checks whether the compiler splits a volume above the pipette limit; writes `results/compiler_survey.csv` |
| `results/RESULTS.md` | Findings |

## Instances

- `nc<V>` (Nimbus, conical tubes): two sources, four Conical50 targets receiving 0.5, 1, 1.5 and 2 times V of reagent A and half of that of B. V in 600, 1000, 1500, 2000, 3000 uL.
- `np<V>` (Nimbus, plate): two interchangeable sources of A into 24 wells of a DeepWP96. V in 900, 1500, 2000 uL.
- `mn<V>` (manual single channel): configurations `p1000` and a true 200 uL head (`BENCH_P200`). V in 150, 400, 800, 1500 uL. Run with `enforce_minimum_shot` false and true.

The registered `p200`, `p20` and `p2` configurations use the p1000 head, so the benchmark defines its own 200 uL configuration.

## Objectives

Current: `min_cost_flow`, `min_active_flow`, `min_aspirations`.

Probes, registered at runtime and not part of the library:

- `probe_weighted`: LP, minimise `sum(W .* Q)` with `W = ceil(V*/kappa)/V*` per source-target pair, where `V*` is the planning solution.
- `probe_int_shots`: MILP with integer `n[a,d]`, `kappa * n >= Q`, minimise `sum n`.

`kappa` is the pipette maximum shot. For the compiler-side count on Nimbus, 20.06 uL is subtracted (aspirate buffer, dead volume buffer and rounding), giving 979.94.

## Running

```bash
julia --project=Pourfecto Pourfecto/benchmarks/shot_count_cost/run_benchmark.jl
julia --project=Pourfecto Pourfecto/benchmarks/shot_count_cost/run_benchmark.jl smoke
julia --project=Pourfecto Pourfecto/benchmarks/shot_count_cost/compiler_survey.jl
```

The full run takes about 5 minutes, mostly HiGHS planning solves that hit their time limit. Gurobi and SCIP run every instance; HiGHS runs `nc2000`, `np1500` and `mn800` only, and skips objectives with indicator constraints and `enforce_minimum_shot=true`.

## Caveats

- Compile counts come from the generated CSV files (Aspirate, Dispense, Blowout rows, or `transfer_table.csv` rows for generic instruments).
- The probe's `probe_n` variable is removed from the solution before compiling because the Pourcast JSON writer cannot serialise its sparse container.
- Timings were taken on a shared machine.
