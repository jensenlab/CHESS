# Bulk `reconstruct_contents` with and without `encumbrances=true`

Measures the vector method `reconstruct_contents(location_ids; encumbrances=...)`
([reconstruct_contents.jl](../../src/reconstruction/reconstruct_contents.jl), bulk planning in
[bulk.jl](../../src/reconstruction/bulk.jl)) for N requested wells, N = 10, 100, 1000, 10000, with the flag off and on,
against ledgers with 0, 100, 1000 and 10000 planned (encumbered) transfers. Measurement only: no library code is changed.
Numbers and conclusion are in [RESULTS.md](RESULTS.md).

## Fixture

One ledger is built once: 20 reagent bottles and 10000 target wells (105 `WP96` plates), each target well receiving one
recorded transfer (2 uL) from a bottle chosen round robin (10127 ledger rows). Planned transfers (3 uL, bottle -> target
well, one protocol) are then added in blocks, and after each block every (N, mode) cell is timed, so the columns share
one growing ledger. The N requested wells are the first N target wells. The E planned transfers land round robin on the
first min(E, 1000) target wells. Planned operations are rows of the `Encumbered*` tables, not ledger rows, so the ledger
size stays the same across E.

Each cell is the minimum of 3 calls (one call if the first takes over 20 s); the first call also absorbs compilation.
`well1_volume_uL` in the CSV checks the result: 2 uL recorded, plus 3 uL per planned transfer when the flag is on.

## Running it

```bash
julia --project=CHESSDatabase CHESSDatabase/benchmarks/reconstruct_contents_bulk/run.jl [results_dir]
```

About 10 minutes. Optional environment: `BENCH_NS`, `BENCH_ES` (comma-separated lists), `BENCH_REPS`, `BENCH_CAP`
(see the header of [run.jl](run.jl)). Output in `results/`:

- `bulk_contents.csv`: one row per cell (wall time, allocations, GC time, planner path, sanity volume)
- `breakdown.txt`: the stages of one call timed on their own, at the largest N and E, both modes
- `profile.txt`: sampling profile of the same call, both modes
