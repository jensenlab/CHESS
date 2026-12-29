# Results: location queries at scale

Run on 2026-11-17 and 2026-11-18 (Apple silicon laptop, Julia 1.12.4, single thread, SQLite, branch base `248eb16`). Raw data:
[results/location_queries.csv](results/location_queries.csv), [results/databases.csv](results/databases.csv) and the
`EXPLAIN QUERY PLAN` output in `results/plans_<N>_<T>.txt`. Times are the minimum of up to 5 warm calls in seconds (a shape
that took over 5 s was repeated 3 times, over 30 s once, over 60 s only cold). Cold (first call on a fresh connection, operating
system file cache not dropped) is within about 1.5 times warm for every shape under 1 s. Every row reported as `ok` was
checked against the state the fixture predicts.

Scales are labware with 96 wells each: 100, 1,000, 10,000 and 50,000 (4.85 million locations, a 1.3 GB database). T is the
number of churn rounds (renames, moves, activity changes, barcode detach and attach). Ledger rows are about 1.9 N for T = 0, 4.0 N
for T = 2 and 8.1 N for T = 6 (50,000 labware: 96 thousand, 199 thousand and 405 thousand rows). `find_locations` is
shown with the route it took: filter-first when the filters name at most `max(10, 2e-4 x ledger rows)` locations, otherwise the
one-pass SQL state query ("global").

## `find_locations`, warm seconds

| Call | 1,000, T0 | 10,000, T0 | 50,000, T2 | 50,000, T6 | route |
|---|---:|---:|---:|---:|---|
| `kind` + `name` (current name) | 0.0009 | 0.0006 | 0.0013 | 0.0008 | filter-first |
| `barcode`, `kind` + `barcode` | 0.0009 | 0.0006 | 0.0012 | 0.0009 | filter-first |
| `name` only | 0.0009 | 0.0008 | 0.0010 | 0.0008 | filter-first |
| `kind` + `name`, as of `sequence_id` or `time` | 0.001 | 0.0006 | 0.0012 | 0.0008 | filter-first |
| `kind` + `name`, `ignorecase` | 0.0024 | 0.017 | 0.20 | 0.29 | one-pass |
| `kind`, limit 50 or 200 | 0.0016 | 0.010 | 0.15 | 0.27 | one-pass |
| `kind`, limit 50, offset N/2 | 0.0018 | 0.013 | 0.17 | 0.29 |  one-pass |
| `kind` + `active=false`, limit 50 | 0.0016 | 0.011 | 0.14 | 0.21 | one-pass |
| `kind` + `parent=shelf`, limit 50 | 0.0022 | 0.016 | 0.20 | 0.31 | one-pass |
| `kind=Well400`, limit 50 | 0.0035 | 0.028 | 0.27 | 0.36 | one-pass |
| `kind` (all 50,000 labware, no limit) | 0.0038 | 0.024 | 0.26 | 0.33 | one-pass |
| no filter, limit 50 | 0.0016 | 0.010 | 0.15 | 0.27 | one-pass |
| as of `sequence_id` or `time`, `kind`, limit 50 | 0.0015 | 0.008 | 0.08 | 0.16 | one-pass |
| `parent=shelf` (no `kind`) | 0.015 | 0.14 | 1.39 | 1.46 | one-pass |
| `parent=labware` (its 96 wells, no `kind`) | 0.016 | 0.14 | 1.40 | 1.45 | one-pass |

Filter-first calls stay at about 1 ms at every scale and ledger depth. At 50,000 labware, T0 the one-pass `kind`, limit 50 call
took 0.054 s (ledger 96 thousand rows), against 0.15 s at T2 and 0.27 s at T6.

Forcing the one-pass query for a call that took filter-first (`_find_locations_global`), warm seconds:

| Call | 1,000, T0 | 10,000, T0 | 50,000, T2 | 50,000, T6 |
|---|---:|---:|---:|---:|
| `kind` + `name` | 0.002 | 0.016 | 0.20 | 0.29 |
| `name` only | 0.013 | 0.13 | 1.29 | 1.38 |
| `barcode` | 0.001 | 0.010 | 0.15 | 0.28 |

## `descendants`, warm seconds

| Call | 1,000, T0 | 10,000, T0 | 50,000, T2 | 50,000, T6 |
|---|---:|---:|---:|---:|
| well (nothing below) | 0.0002 | 0.0001 | 0.0002 | 0.0002 |
| labware (its 96 wells) | 0.038 | 0.032 | 0.034 | 0.035 |
| shelf, `max_depth=1` (about 50 labware) | 0.017 | 0.016 | 0.045 | 0.066 |
| shelf, `max_depth=1`, as of `sequence_id` or `time` | 0.013 to 0.018 | 0.012 to 0.017 | 0.025 to 0.034 | 0.049 to 0.069 |
| room, `max_depth=2` (about 50 shelves and 500 labware) | 0.18 | 0.16 | 0.40 | 0.59 |
| shelf, labware and wells (about 4,800 wells) | 1.7 | 1.4 | 2.3 | 1.8 |
| room, everything below (about 48,000 wells) | 18.0 | 15.4 | 14.3 | 19.1 |

All of these took the filter-first route. The one-pass recursive query (`_descendants_global`) for the same calls, as warm
seconds: shelf `max_depth=1` 0.6 (1,000), 6.1 (10,000), 58 (50,000, T6, cold only 71 at T2); labware 1.5, 14.5, and over
100 s cold at 50,000; well 0.02, 0.18, 1.35 to 1.8. The one-pass shelf-with-wells and room-wide shapes took 67 to 76 s cold at 1,000
labware and were not run at larger scales; room `max_depth=2` took 62 s cold at 10,000 and 486 s cold at 50,000 (T2).

## `reconstruct_locations` (a loop of `reconstruct_location`)

| Call | 1,000 | 10,000 | 50,000, T2 | 50,000, T6 |
|---|---:|---:|---:|---:|
| 1 labware | 0.024 | 0.021 | 0.022 | 0.027 |
| 50 labware | 1.19 | 1.03 | 1.11 | 1.30 |
| 200 labware | 5.0 | 4.2 | 4.4 | 5.1 |
| 50 shelves (T0, T2, T6 at 10,000: 0.58, 1.36, 2.21) | 0.27 | 0.58 | 1.45 | 2.64 |

The cost is about 20 ms per labware, independent of scale and ledger depth (about 230 MiB allocated for 50 labware). Shelves
grow with ledger depth. For comparison the same 50 labware through `find_locations(parent=shelf, limit=50)` take 0.004 s (100
labware), 0.15 s (10,000) and 1.1 to 1.6 s (50,000).

## `Containment`

| Call | 1,000 | 10,000 | 50,000 (T0) |
|---|---:|---:|---:|
| `well_container`, 1,000 single calls | 0.0089 | 0.0097 | 0.016 |
| `well_containers`, 96 ids | 0.00013 | 0.00018 | 0.00020 |
| `well_containers`, 1,000 ids | 0.0006 | 0.0007 | 0.0007 |
| `well_containers`, 10,000 ids | 0.0052 | 0.0052 | 0.0054 |
| `container_wells`, 200 single calls | 0.0081 | 0.0086 | 0.0088 |
| `rebuild_containment!`, nothing to add | 0.020 | 0.21 | 1.05 |
| `rebuild_containment!`, refilling 2 labware (192 rows) | 0.023 | 0.21 | 1.05 |
| `rebuild_containment!`, refilling 20 labware (1,920 rows) | 0.072 | 0.26 | 1.10 |
| `rebuild_containment!`, empty table | 90.6 (96,000 rows, one cold run) | not run | not run |

The empty-table rebuild took 1.4 s for 9,600 rows (100 labware) and 90.6 s for 96,000 rows (1,000 labware): about 10 times the
rows cost 63 times the time. The harness runs it only up to 1,000 labware.

## State query pieces (`SELECT count(*)` of each CTE), warm seconds

| Piece | 10,000, T0 | 10,000, T6 | 50,000, T2 | 50,000, T6 |
|---|---:|---:|---:|---:|
| `ledger_subset` | 0.0022 | 0.0087 | 0.022 | 0.049 |
| `last_move` | 0.0073 | 0.025 | 0.076 | 0.166 |
| `last_activity` | 0.0035 | 0.019 | 0.046 | 0.121 |
| `last_name` | 0.0022 | 0.018 | 0.039 | 0.108 |
| ledger pieces, sum | 0.015 | 0.071 | 0.18 | 0.44 |
| `Locations` LEFT JOIN `Containment`, no ledger | 0.39 | 0.39 | 2.08 | 2.25 |
| complete state, all rows | 0.50 | 0.58 | 3.29 | 3.89 |

`get_last_sequence_id()` takes 0.00008 to 0.0001 s at every size.

## What the numbers say

**Decision 101 (the state CTE scans the resolved ledger on every call): confirmed.** The plans show `ledger_subset`
(the `Max(ID)` per `SequenceID` over the whole ledger) and the `last_move`, `last_activity` and `last_name` pieces each
scanning their whole ledger table, whatever the filter. The filter-first route avoids this and costs 1 ms. For the calls that fall
to the one-pass route the cost depends on what the filter lets SQLite skip:

- **Dominated by the ledger scan:** every `kind`-filtered or unfiltered page, whatever the limit or offset (the `kind` filter reaches
  an index on `Locations` and the page stops early). Time follows ledger rows and not the number of locations: 0.010 s at 19,000
  ledger rows (10,000 labware), 0.054 s at 96,000, 0.15 s at 199,000, 0.27 s at 405,000, about 0.65 ms per thousand ledger rows. The
  ledger pieces on their own sum to 0.44 s at 405,000 rows, which bounds it. The as-of forms are about half as expensive because
  `ledger_subset` drops later rows.
- **Dominated by the `Locations` and `Containment` scan:** `parent` without `kind`, `name` only with the forced one-pass route, and
  anything that cannot stop early. These cost 0.14 s at 10,000 labware and 0.85 to 1.46 s at 50,000 labware regardless of ledger
  depth (the join without the ledger is 2.1 to 2.3 s for the full table).
- **Dominated by per-candidate cost:** filter-first `descendants` and `reconstruct_locations` (about 1.5 ms per candidate state,
  about 20 ms per reconstructed labware, about 0.3 ms per descendant row).

**Where a list page stops being interactive** (taking 100 ms as the limit): a `kind`, limit 50 to 200 page, with or without the
`active`, `parent=shelf`, `offset` and as-of options, is under 30 ms at 10,000 labware and 0.15 s at 50,000 labware with 4
ledger rows per labware, 0.27 s with 8. So these pages stay interactive up to about 10,000 labware at any ledger depth measured
and up to 20,000 to 30,000 labware at the lightest depth (extrapolating the measured linear trend; 50,000 labware at T0 measured
0.054 s). A page filtered by `parent` without `kind` is 0.14 s at 10,000 labware and 1.4 s at 50,000 labware, so it stops being
interactive at about 10,000 labware. Lookups by `barcode` or by exact `name` stay at 1 ms to 50,000 labware.

Other calls: `descendants` of a shelf with its wells takes 1.4 to 2.3 s and of a room 14 to 19 s at every scale (the cost is the
number of wells below, not the database size); `max_depth=1` of a shelf is 20 to 66 ms. 50 reconstructed labware take 1.0 to 1.3 s at any scale.

## Recommendation

1. **`barcode` and exact `name` lookups need nothing.** They are filter-first and constant. A name that is shared by more than
   `max(10, 2e-4 x ledger rows)` locations, or `ignorecase`, falls to the one-pass route and costs the same as a `kind` page.
2. **A stored per-location current-state table is justified for list pages once the lab passes about 10,000 labware or the
   ledger passes about 100,000 rows.** The state CTE is rebuilt from the ledger on every call; a table (or view cache) holding
   Parent, Name, Active and Barcode per location, refreshed on upload, would make `kind`, `parent` and `active` pages cost an
   index range read instead of a ledger scan, and would remove the 1 s `parent` pages. Only the current state is needed for the
   default list; the as-of forms (`sequence_id`, `time`) would keep the CTE and take 0.04 to 0.16 s at 50,000 labware.
3. **Cheaper first step, no new table:** the `kind` filter already reaches an index on `Locations` and makes `kind` pages stop early; the
   missing piece is that the three ledger CTEs are materialised in full. Restricting them to the page's candidate ids (the page
   is known after the `Locations` index read) would make the ledger cost per page constant and would leave the `parent` shape to the
   indexes on the ledger `Parent` columns (not checked). This needs a library change and was not tried here.
4. **`descendants` of a shelf or room with wells below is slow at any scale because wells are enumerated one level at a time.**
   The inventory should pass `kinds` or `max_depth` (20 to 66 ms for a shelf at depth 1) and avoid listing wells.
   `reconstruct_locations` over 50 labware (1 s) is not a list-page tool; a list page should use `find_locations`, whose
   rows are the cheap state.
5. **`rebuild_containment!` on an empty table must not be used at more than a few hundred labware** (90 s for 1,000);
   the no-op scan costs 1 s at 50,000 labware and should be run on demand only. `well_container(s)` and `container_wells` are
   fine at every size measured.

## Not verified

- **50,000 labware, T0 outliers.** In the 50,000-labware T0 run several forced one-pass `descendants` cells (shelf `max_depth=1`
  1,983 s, as-of shelf `max_depth=1` 50 to 57 s, labware 1,120 s cold, room `kinds=WP96` 547 s) are far above the same cells at T2 and T6
  (for example room `kinds=WP96` 14 s). The cause was not found; the run may have been disturbed by other work on the machine.
  They were not repeated and should not be read as measurements of the library. The T2 and T6 runs at 50,000 are consistent with the smaller scales.
- Each cell is one database and one process; the spread between runs and between databases was not measured. Timings are from one
  laptop with the operating system file cache warm; a cold file cache and a database larger than memory were not tested.
- The fixture has one page-sized parent per shelf (about 50 labware), one name shared by 1% of labware, and a fixed set of churn
  rules. Other shapes (a very deep tree, many renames of one location, many wells with barcodes) were not tested.
- `find_locations` with `parent=nothing` and with `active` at full scale returned rows that were not checked against the fixture
  (the `ok` column is empty for those rows).
- `rebuild_containment!` from an empty table was not run at 10,000 or 50,000 labware; the scaling from 100 to 1,000 labware is
  superlinear and no value is given for larger sizes.
- The extrapolation that `kind` pages stay interactive to 20,000 to 30,000 labware at light ledger depth uses the measured
  linear dependence on ledger rows; it was not measured at those sizes.
- The ranking and recommendation of a stored summary table or restricted CTE were not tested by implementing either.
- The inventory's own request pattern and any HTTP, rendering or Julia-process start-up time are not included.
