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
