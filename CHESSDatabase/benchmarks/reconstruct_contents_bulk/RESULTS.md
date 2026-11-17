# Results: bulk `reconstruct_contents`, with and without encumbrances

Run on 2026-11-16 (Apple silicon laptop, Julia 1.12.4, single thread, SQLite, branch base `aa725ec`). Raw data:
[results/bulk_contents.csv](results/bulk_contents.csv). Single run per cell (minimum of up to 3 calls); expect a few
percent noise.

## Wall time (s) and allocations (MiB)

Flag off / flag on, for each N and E. Ratio is on / off.

| N | E | off, s | on, s | ratio | off, MiB | on, MiB |
|---:|---:|---:|---:|---:|---:|---:|
| 10 | 0 | 0.147 | 0.163 | 1.1 | 109 | 101 |
| 100 | 0 | 0.293 | 0.419 | 1.4 | 222 | 205 |
| 1000 | 0 | 0.429 | 1.686 | 3.9 | 270 | 259 |
| 10000 | 0 | 1.70 | 13.90 | 8.2 | 794 | 784 |
| 10 | 100 | 0.159 | 0.173 | 1.1 | 109 | 102 |
| 100 | 100 | 0.303 | 0.445 | 1.5 | 222 | 208 |
| 1000 | 100 | 0.439 | 1.805 | 4.1 | 270 | 262 |
| 10000 | 100 | 1.93 | 15.24 | 7.9 | 794 | 786 |
| 10 | 1000 | 0.166 | 0.195 | 1.2 | 109 | 108 |
| 100 | 1000 | 0.345 | 0.510 | 1.5 | 222 | 221 |
| 1000 | 1000 | 0.484 | 2.273 | 4.7 | 270 | 281 |
| 10000 | 1000 | 2.28 | 16.71 | 7.3 | 794 | 806 |
| 10 | 10000 | 0.155 | 0.247 | 1.6 | 109 | 173 |
| 100 | 10000 | 0.322 | 0.595 | 1.8 | 222 | 355 |
| 1000 | 10000 | 0.447 | 2.022 | 4.5 | 270 | 477 |
| 10000 | 10000 | 1.97 | 14.97 | 7.6 | 794 | 1002 |

(All 10128 ledger rows throughout. Planner path: `:local` for N = 10 and 100, `:global` for N = 1000 and 10000.)

## What the numbers say

- Without encumbrances the vector method scales roughly linearly and gently: 0.15 s at N=10, 1.7-2.3 s at N=10000
  (about 0.2 ms per well at the top). The number of planned transfers in the database does not matter (1.70 -> 1.97 s).
- With `encumbrances=true` the cost is about 1.5 ms per requested well from N=1000 up, so 1.7 s becomes 14-17 s at
  N=10000, a ratio of 7-8. The ratio is already 3.9 at N=1000 with **no encumbrances in the database at all** (E=0). The
  flag costs the same whether there is one planned transfer or ten thousand; E moves it by about 10%
  (13.9 -> 15.0-16.7 s), within what repeated runs of the same cell varied here.
- Allocation is about the same in both modes (+25% at E=10000); the extra time is database round trips, not memory.
- Encumbered results were correct in the sanity check (2 uL + 3 uL per planned transfer for well 1).

## Where the time goes at N=10000, E=10000

From [results/breakdown.txt](results/breakdown.txt) (stages timed on their own, then the whole call):

| stage | off | on |
|---|---:|---:|
| `get_transfer_ancestors`, one query for all wells | 0.03 s | 0.07 s |
| `get_content_observations`, `get_sterility_observations` | 0.08 s | 0.06 s |
| `_fetch_content_cache`, one call per requested well | 0.54 s | **14.8 s** |
| whole call | 1.79 s | 16.2 s |
| remainder (replay, bootstrap, bookkeeping) | 1.1 s | 1.3 s |

The bulk transfer closure is cheap in both modes (the bulk path of `bulk.jl` works as intended). The whole
difference is the loop at the top of `_reconstruct_contents_index` that calls `_fetch_content_cache` once per
requested well. With the flag on, each call goes through the encumbered cache query (`get_content_caches` with
`encumbrances=true`, [local_queries.jl](../../src/reconstruction/local_queries.jl)) and a second query for the
`IsSterile` flag from `EncumberedCachedContents`, about 1.5 ms per well against about 0.05 ms with the flag off. The
profile ([results/profile.txt](results/profile.txt)) shows the same: SQLite statement preparation and `DataFrame`
construction under `_fetch_content_cache`/`query_db` dominate. Even with the flag off, 30% of the call is this
per-well loop, so it is the one place where batching would help in both modes.

## Recommendation

Whether a library change is needed depends on the request sizes that matter:

- At up to a few hundred wells per call (a plate or two) the flag costs 0.02-0.3 s extra; no change is needed.
- At thousands of wells per call (N=1000: 1.7-2.3 s, N=10000: 14-17 s) the flag makes the call 4-8 times slower, and the
  cause is a single, local one: the per-well encumbered cache lookup. A change would be small and contained:
  fetch the content caches (and their sterile flags) for all requested wells in one or a few queries, the way
  `get_transfer_ancestors` already does for the closure. That would also speed up the flag-off path (0.5 s of 1.8 s).
  Expected result: the flag-on call close to the flag-off call (about 2 s at N=10000), but this is an estimate from the
  breakdown, not measured.
- If availability checks stay at a few hundred wells per call, I would not change the library; if they are issued for
  thousands of wells at once, I would make the batched cache lookup. Ben decides.

## Not verified

- One machine, one run per cell; no variance across runs beyond the minimum of up to 3 calls inside a cell.
- One fixture shape: every requested well has exactly one recorded transfer, a flat bottle -> well layout, one
  protocol, and encumbrances only transfers (no planned moves, environment, locks or activity). Deeper transfer chains
  or many protocols were not tried; the recorded ledger is only 10128 rows, so the bulk-path threshold behaviour at
  larger ledgers is covered by the `ledger_scale` benchmark, not this one.
- Planned transfers all land on the first 1000 wells, so for N >= 1000 the encumbered share of requested wells falls as
  N grows; a spread over all 10000 wells was not run.
- The "about 2 s after batching" figure is an estimate; no library change was tried.
- Per-stage times in `breakdown.txt` come from separate, single runs, so they do not add up exactly to the whole call.

## After batching the cache fetch

Run on 2026-11-17 on the same machine, Julia 1.12.4, single thread, with the grid cut to E = 0 and E = 1000 (BENCH_ES=0,1000),
minimum of up to 3 calls per cell. The harness is the one above (commit a67d959, cherry-picked onto this branch). Before: the
code of `main` at 9dcad41 (per-well `_fetch_content_cache` loop); after: `_fetch_content_caches` in
[reconstruct_contents.jl](../../src/reconstruction/reconstruct_contents.jl). Both ran back to back, with other sessions
active on the machine, so expect noise of 10-20%. Raw data: [before](results/bulk_contents_before_batching.csv),
[after](results/bulk_contents_after_batching.csv), [breakdown](results/breakdown_after_batching.txt).

Wall time, seconds (flag off / flag on):

| N | E | before off | before on | after off | after on |
|---:|---:|---:|---:|---:|---:|
| 10 | 0 | 0.150 | 0.168 | 0.143 | 0.151 |
| 100 | 0 | 0.310 | 0.437 | 0.298 | 0.286 |
| 1000 | 0 | 0.436 | 1.737 | 0.369 | 0.381 |
| 10000 | 0 | 1.816 | 14.440 | 1.183 | 1.204 |
| 10 | 1000 | 0.148 | 0.199 | 0.142 | 0.158 |
| 100 | 1000 | 0.306 | 0.462 | 0.291 | 0.303 |
| 1000 | 1000 | 0.458 | 1.766 | 0.355 | 0.397 |
| 10000 | 1000 | 1.892 | 14.694 | 1.209 | 1.152 |

At N = 10000 the flag-on call went from 14.4-14.7 s to 1.15-1.20 s (about 12x), within 5% of the flag-off call, which itself
went from 1.8-1.9 s to 1.2 s. Allocation at N = 10000 fell from 794 to 695 MiB (flag off) and from 784-806 to 675-697 MiB
(flag on).

Stage timing at N = 10000, E = 1000 ([breakdown](results/breakdown_after_batching.txt), single runs, flag off / flag on):

| stage | before off | before on | after off | after on |
|---|---:|---:|---:|---:|
| fetching the content caches of all 10000 wells | 0.54-0.95 s | 13-16 s | 0.050 s | 0.064 s |

The "after" figures time `_fetch_content_caches` once for all wells. The breakdown also still times the unchanged
one-well `_fetch_content_cache` in a loop (0.53 s off, 13.0 s on); it is no longer called by the bulk path.

How the batched query is built: a first batched version that kept the whole-ledger query of the one-well encumbered path
and only added `LocationID IN (...)` took 14 s for the same request, as long as the loop it replaced, because that query
builds `ledger_subset` over the whole ledger and joins the caches to it. The final version reads the recorded caches key
first through the index with the visibility predicate of visibility.jl (the same rule as `ledger_subset`) and reads the
planned caches of the enforced protocols in a separate query, so the enforcement entries are read once per chunk of wells.

### Not verified (after batching)

- One machine, one run per cell, other sessions running; differences under about 15% between cells are noise.
- Same fixture as above: every requested well has one cache (the one written when it was created) and one recorded
  transfer. Wells with long cache histories, many planned caches per well, and a ledger much larger than 10128 rows were
  not benchmarked. The chunk size of the planned query (5000 wells per statement) was exercised in tests with a chunk of 7,
  not at 5000+ wells.
- E = 100 and E = 10000 were not re-run; E had little effect before.
