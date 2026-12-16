# Encumbrances

```@meta
DocTestSetup = :(using CHESS)
```

An encumbrance is a non-binding reservation of a future operation. It records that a transfer,
movement, or attribute change is planned without writing it to the history tables described in
[Database Architecture](db-architecture.md).

## Protocols

A **Protocol** is a named, experiment-scoped group of encumbrances. The examples use a new database
with a lab holding a bench and two plates, and one experiment:

```jldoctest encumbrances
julia> path = joinpath(mktempdir(), "lab.db");

julia> create_db(path);

julia> connect_SQLite(path)

julia> lab = generate_location("Lab");

julia> bench = generate_location("Bench");

julia> plate1 = generate_location(loc"WP96", "Plate 1");

julia> plate2 = generate_location(loc"WP96", "Plate 2");

julia> for x in (bench, plate1, plate2); upload(move_into!, lab, x); end

julia> exp_id = upload_experiment("demo experiment", "docs")
1

julia> p_id = upload_protocol(exp_id, "move plates to bench")
1
```

The pair `(ExperimentID, Name)` is unique, so a protocol has a stable identity within its
experiment. Each protocol also has an enforcement flag that is stamped with a ledger entry, so
enforcement can be switched on and off over time.

## Encumbering an operation

An encumbrance has no type of its own. It is an integer `Encumbrances.ID` that ties a `ProtocolID`
to one row in an operation-specific table: `EncumberedTransfers`, `EncumberedDiscards`, `EncumberedMovements`,
`EncumberedEnvironments`, `EncumberedLocks`, `EncumberedActivity`, `EncumberedObservations`, or `EncumberedReads`.

`encumber` takes `protocol_id, fun, args...`. It runs the `CHESSCore` operation immediately in
memory and then records the reservation in the matching table. The operation is not deferred or
simulated:

```jldoctest encumbrances
julia> enc_move1 = encumber(p_id, move_into!, bench, plate1)
1

julia> print(parent(plate1))  # moved in memory already
Bench

julia> print(parent(reconstruct_location(CHESSCore.location_id(plate1))))  # not in the database
Lab
```

Non-binding refers to the database only: nothing is written to `Movements`, `Transfers`,
`EnvironmentAttributes`, or the other history tables. The in-memory objects change immediately, and
nothing reverses that change automatically. A movement encumbrance that passes a trailing `true`
to lock the location does lock it in memory:

```jldoctest encumbrances
julia> enc_move2 = encumber(p_id, move_into!, bench, plate2, true)
2

julia> is_locked(plate2)
true

julia> unlock!(plate2);  # reversing the in-memory lock is manual
```

## Encumbering an observation

`encumber(protocol_id, observe!, well, component, amount)` plans that `well` holds `component` at
exactly `amount`, the way `encumber(protocol_id, transfer!, ...)` plans a transfer. The observation is
applied to `well` in memory, an encumbrance is recorded, and the row goes to `EncumberedObservations`
(`EncumbranceID`, `LocationID`, `ComponentID`, `Quantity`, `Unit`). A database made before the table
existed gains it when it is connected to. Two uses are a planned addition that no transfer accounts
for (water added to a well) and a container that is ordered but not received, which is a location
created now with a planned observation that it holds the reagent. The lot is not part of an
observation.

Reconstruction with `encumbrances=true` applies the observation in encumbrance order together with
the planned transfers, after every recorded ledger entry (see
[Completing an encumbrance](@ref) for planned operations that have been performed):

- the well reads back at the observed amount; every other component is unchanged;
- a planned transfer out of the well, made by a later encumbrance, draws from the observed state. It
  succeeds when the amount is there and raises `UnfilledDrawError` when it is not, for example when
  the protocol holding the observation is no longer enforced;
- `ProtocolEnforcement` turns the observation on and off like any other encumbrance, as of the
  sequence point being reconstructed.

A planned observation of a component the well already holds sets the amount, so it can raise or lower
it. Reading the well back gives the amount only. Lineage is not part of the read-back:
`trace_contents` follows the ledger and does not see planned observations. When the observation is
later recorded with `observe`, an increase over a component that came from lots is a real observed
increase and is credited to the existing lots in proportion (CHESS request 16), not to untraced
material.

### Planned facets

`encumber(protocol_id, observe!, loc, facet, value)` plans a facet that `observe!` supports, so a plan
can assert that a well is expected to be sterile at a point in a protocol (an autoclave step, a
sterile transfer).

- `:sterile` (a `Well` only) is recorded in `EncumberedObservations` with `Facet = 'sterile'`, `Value`
  `1` or `0` and no component. Reconstruction with `encumbrances=true` replays it in encumbrance order
  after the recorded ledger entries, so later planned transfers carry the flag (an aseptic transfer
  keeps it, a non-aseptic one clears it). `get_encumbered_sterility_observations` reads these rows;
  `get_sterility_observations(...; encumbrances=true)` appends them to the recorded ones.
- `:locked` and `:active` are recorded as the planned lock or activation they equal
  (`EncumberedLocks`, `EncumberedActivity`), which reconstruction already replays. They have no row in
  `EncumberedObservations`, and `get_encumbrance_status` names them `Lock` and `Activity`, not
  `Observation`. A `Well` has no lock; lock its labware.

`get_encumbered_observations` returns component rows only, so existing readers are unchanged.
A database made before facets existed gains the nullable `Facet` and `Value` columns of
`EncumberedObservations` when it is connected to, the way the `Aseptic` column was added. Existing rows
are component rows (`Facet` null) and need no rewrite.

`encumber` changes the object it is given in memory. Caching that object afterwards (`cache(well)`)
stores the planned state as if it were recorded; cache a freshly reconstructed copy instead.

## Encumbering a read

`encumber(protocol_id, plan_read!, location, kind)` plans a read of `kind` (a read kind such as
`Absorbance`) on `location`. A read has no value in advance, so the row in `EncumberedReads`
(`EncumbranceID`, `LocationID`, `ReadType`, `Unit`) holds only the location, the read type and a unit,
which defaults to the kind's own unit; `encumber(protocol_id, plan_read!, location, kind, unit)` sets
it. `plan_read!` is a marker operation and changes nothing in memory. A planned read is an ordinary
encumbrance: it appears in `get_encumbrance_status` as a `"Read"` and in `get_protocol_status`.

Completion is by order, with no stored link. The k-th real read of that read type on that location
completes the k-th planned read of the same type and location, planned reads taken in encumbrance
order and real reads in ledger order. A real read completes at most one planned read, even across
protocols. Planned reads without a real read yet stay unfinished, and reads of another type or on
another location do not count.

- `get_encumbrance_status`, `get_encumbrance_completion` and `get_protocol_status` report the
  matched planned reads as complete, computed as of the sequence ID and time asked for.
- `planned_read_matches(encumbrance_ids)` returns the encumbrance to ledger entry matches.
- `complete_planned_reads!(protocol_id)` writes those matches to `EncumbranceCompletion` and returns
  how many it wrote.

A real read whose ledger entry is voided (`void!`) or replaced does not count as a read, so it
leaves the planned read unfinished and the next real read takes its place. A completion that was
already written counts only while its read is not void: voiding the read reopens the planned read,
and the next real read completes it.

## Completing an encumbrance

Performing the real operation later does not mark the encumbrance complete. A separate call links
the two. Here the real move is uploaded from a reconstruction, because `plate1` in memory has
already been moved:

```jldoctest encumbrances
julia> move_id = upload(move_into!, bench, reconstruct_location(CHESSCore.location_id(plate1)));

julia> CHESSDatabase.upload_encumbrance_completion(enc_move1, move_id)
```

Nothing ties the real operation to the encumbrance automatically. An encumbrance can be marked
complete without the operation having been performed, and the operation can be performed without
completing the encumbrance. Encumbrances record intent, and the caller links them to the ledger.

A completed encumbrance is not replayed. Reconstruction with `encumbrances=true` takes the operation
from the ledger instead of from the plan:

- One completion lifts the whole encumbrance. A transfer planned at 80 µL and performed at 40 µL
  leaves a planned state with 40 µL moved. Making up the difference is a new, unplanned operation.
- The completion counts from the sequence ID of the completing entry. A reconstruction at an earlier
  sequence ID still applies the planned operation.
- Voiding the completing entry reopens the encumbrance, and the planned operation applies again.
- A performed operation that has not been linked to its encumbrance is counted twice, once from the
  ledger and once from the plan. The extra draw can raise `UnfilledDrawError`.
- A snapshot stored with [`encumber_cache`](@ref) under a pending encumbrance holds the state at the
  time it was stored. It does not change when an earlier encumbrance is completed.

## Status queries

```jldoctest encumbrances
julia> CHESSDatabase.get_all_encumbrances(p_id)
2-element Vector{Int64}:
 1
 2

julia> CHESSDatabase.get_encumbrance_status(p_id)
2×4 DataFrame
 Row │ EncumbranceID  Operation  LedgerID  IsComplete
     │ Int64          String     Integer?  Bool?
─────┼────────────────────────────────────────────────
   1 │             1  Movement          6        true
   2 │             2  Movement    missing       false
```

- `get_all_encumbrances(protocol_id)` lists every encumbrance ID in a protocol.
- `get_encumbrance_completion(encumbrance_ids)` reports whether each is linked to a ledger entry that is not void; voiding the entry reopens the encumbrance.
- `get_all_protocols` and `get_protocol_status` summarize at the protocol level, giving the number
  of completed encumbrances against the total.

[`get_last_protocol_id`](@ref) returns the ID of the most recently created protocol of an
experiment, and [`get_last_encumbrance_id`](@ref) returns the ID of the most recently created
encumbrance of a protocol:

```jldoctest encumbrances
julia> get_last_protocol_id(exp_id)
1

julia> get_last_encumbrance_id(p_id)
2
```

## Caching encumbered state

[`encumber_cache`](@ref) stores a snapshot of the state of a location under an encumbrance. It is the
encumbrance counterpart of `cache` (see [Caching & Repair](caching-repair.md)) and is used by
reconstructions that include planned operations. It takes the encumbrance ID and the location:

```jldoctest encumbrances
julia> encumber_cache(enc_move2, plate2)
```

[Instrument Interfaces](instrument-interfaces.md) describes how the capability check and the
recording of the instrument are divided between the two packages.

## Migration: the `EncumberedReads` table

Planned reads add one table, `EncumberedReads`. The change is additive and needs no migration step.
`create_db` makes the table in a new database. `connect_SQLite` creates it in an existing database
that has `Encumbrances` but not `EncumberedReads` (`CREATE TABLE IF NOT EXISTS`, as for
`EncumberedObservations`), with indexes on `EncumbranceID` and `LocationID` from `create_indexes!`.
A read-only connection to an older database does not create it and lists `EncumberedReads` in the
missing-schema warning; the planned-read queries return nothing there. No existing table or column
changes, and existing encumbrances are untouched.
