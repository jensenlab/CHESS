# Location queries at scale

Measures the bulk location queries of [location_queries.jl](../../src/location_queries.jl) and the `Containment` table functions of
[containment.jl](../../src/containment.jl) on a synthetic lab of 100, 1,000, 10,000 and 50,000 labware with 96 wells each, with
three depths of ledger history. Measurement only: no library code is changed. Numbers and conclusions are in
[RESULTS.md](RESULTS.md).

## What is measured

| Group | Calls |
|---|---|
| `find_locations` | `kind`, `name`, `kind`+`name`, `ignorecase`, `barcode`, `parent` (a shelf, a labware, `nothing`), `active`, `limit`/`offset` pages, and the as-of forms (`sequence_id`, `time`, both). Each call that took the filter-first path is also run through the one-pass query alone (`_find_locations_global`). |
| `descendants` | a shelf, a room, a labware and a well, with and without `kinds` and `max_depth`, as of now and as of an earlier `sequence_id` and `time`. Each is also run through the one-pass query (`_descendants_global`), except the two room-wide shapes. |
| `reconstruct_locations` | 50 and 200 labware and 50 shelves (a plain loop of `reconstruct_location`), against `find_locations(parent=shelf, limit=50)` for the same page |
| `containment` | `well_container`, `well_containers` (96, 1,000, 10,000 ids), `container_wells`, `rebuild_containment!` (nothing to add, refilling 2 and 20 labware, and from an empty table up to 1,000 labware) |
| `state CTE pieces` | the pieces of the state CTE of `find_locations` timed on their own, and the part that reads no ledger |

Every shape is timed cold and warm. Cold is the first call on a freshly opened connection (empty SQLite page cache); the
operating system's file cache is not dropped, so cold is not a first read from disk. Warm is the minimum of up to 5 repeated calls
(3 when the first call took over 5 s, 1 over 30 s, none over `BENCH_CAP`). Allocation and GC time are those of the fastest warm call.
Compilation is excluded: every shape runs once on a small database first. The results also record, for each call, which path
`find_locations` took (`filter-first(candidates=n)` or `global`) and a check of the returned rows against the state the fixture
predicts (`ok`).

## Fixture

[generate.jl](generate.jl) builds the database with SQL on the real schema (`create_db`), then adds the CHESS indexes through
`connect_SQLite` and runs `ANALYZE`.

- Ids: R rooms (N/500, at least 2), 10R shelves, then each labware followed by its 96 wells (kind `WP96`, wells `Well400`).
- Caches as `generate_location` writes them: `Containment`, `CachedAncestors`, `CachedChildren`, `CachedDescendants`,
  `CachedLockActivity`, `CachedEnvironments`, `CachedContents` for every location, at ledger slot 1.
- The ledger is one slot per event. Setup places each shelf in a room. Base: every labware not divisible by 10 is placed on a
  shelf (about 50 labware per shelf) and every labware gets a barcode (`BC<k>`); labware divisible by 100 are named
  "Standards plate". Churn round t (T = 0, 2 or 6 rounds): renames, moves, activity changes and barcode detach/attach for
  fixed residues of the labware number (see the header of generate.jl). Ledger rows are about 1.9 N, 4.0 N and 8.1 N for T = 0, 2, 6.
- [validate.jl](validate.jl) builds a small lab (N labware, T rounds) both ways, by this generator and by replaying the same events
  through the real API (`generate_location`, `move_into!`, `rename!`, `assign_barcode!`, `detach_barcode!`, `deactivate!`), compares
  12 tables, and checks `find_locations` against the state the schedule predicts. `run.jl` repeats the second check on every result
  it can (`ok` column).

## Running it

```bash
# one database
julia --project=CHESSDatabase CHESSDatabase/benchmarks/location_queries_scale/run.jl N T
# the whole matrix (smallest first); several hours with 50,000 labware, 1.5 GB of disk per database
BENCH_CAP=60 BENCH_DIR=/path/with/free/space bash CHESSDatabase/benchmarks/location_queries_scale/run_all.sh
# fixture check
julia --project=CHESSDatabase CHESSDatabase/benchmarks/location_queries_scale/validate.jl 205 6
```

Environment variables are listed in the header of [run.jl](run.jl). Output in `results/`:

- `location_queries.csv`: one row per shape and database (scale, depth, ledger rows, group, shape, route, rows, cold and warm
  seconds, repetitions, allocation, GC time, `ok`, `note`)
- `databases.csv`: size of each database, row counts, generation and connect time
- `plans_<N>_<T>.txt`: `EXPLAIN QUERY PLAN` of the one-pass and candidate queries and the `Containment` queries
