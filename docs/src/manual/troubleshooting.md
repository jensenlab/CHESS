# Troubleshooting

The errors CHESS raises most often, what triggers each one, and where to read about the concept
behind it.

## Locations and movement

### `LockedLocationError`

Thrown by [`move_into!`](@ref) when the location being moved is [`is_locked`](@ref). Locked
locations cannot be moved from their current parent, though their own children can still be moved.
See [Movement & Occupancy](@extref CHESSCore :doc:`manual/movement`) for the full set of move-refusal reasons.

### `AlreadyLocatedInError`

Thrown by [`move_into!`](@ref) when the location being moved is already inside the target parent.
See [Movement & Occupancy](@extref CHESSCore :doc:`manual/movement`).

### `PlacementError`

Thrown by [`move_into!`](@ref) when the parent is a `Labware` and the move cannot be placed: the
parent has no open slot, no open slot takes the child, or the named slot or placement does not fit.
The message lists the reason for each slot tried. See [Movement & Occupancy](@extref CHESSCore :doc:`manual/movement`).

### `FixedMembershipError`

Thrown when trying to add or remove a slot from a `Labware`'s fixed internal structure, or move a
`Well` independently of its `Labware` -- both are permanently fixed at construction. See
[Locations](@extref CHESSCore :doc:`manual/core-concepts`) for the generic-vs-fixed distinction between `GenericLocation` and
`Labware`/`Well`, and [Movement & Occupancy](@extref CHESSCore :doc:`manual/movement`) for how it applies to `move_into!`.

### `ChildNotFoundError` and `AmbiguousChildNameError`

Thrown when looking up a child by name, as in `plate["Z9"]`, finds no child with that name, or
finds more than one:

```
Child Not Found Error: no child of Plate 1 named Z9
```

Check the names with [`children`](@ref). Give siblings distinct names to avoid the ambiguous
case.

## Stocks and wells

### `WellCapacityError`

Thrown by [`deposit!`](@ref) and [`transfer!`](@ref) when the result would exceed the well's
capacity:

```
Well Capacity Error: 1000 mL is greater than the well's capacity (400 μL)
```

Capacity is fixed by the labware product the well was built from; see
[Wells: Depositing & Transferring Material](@extref CHESSCore :doc:`manual/wells`).

### `UnfilledDrawError`

Thrown by the reconstruction functions with `encumbrances=true` when a replayed transfer or
discard draws more from a well than it holds at that point, usually because the protocol that
fills an intermediate well is no longer enforced while a protocol that draws from it still is:

```
Unfilled Draw Error: the planned transfer (encumbrance 16) draws 100.0 mL from well 1295 into well 1297, but that well holds 0.0 mL at that point (short by 100.0 mL). Whatever fills well 1295 is not part of this reconstruction, for example a protocol that is no longer enforced.
```

The error carries `ledger_id`, `encumbrance_id` (`0` for a recorded transfer), `source`, `destination`
(`missing` for a discard), `quantity` and `available`. Enforce the protocol that fills the well
again, or lift the protocol that draws from it.

### `MixingError`

Thrown by `Stock` subtraction (`-`) when the result would leave a reagent at a negative quantity.
See [Stocks](@extref CHESSCore :doc:`manual/stocks`) for `Stock` arithmetic.

## Registered names

### "could not be found in lab modules"

A string-macro lookup such as `loc"..."`, `rgt"..."`, or `org"..."` found no constant with that name:

```
ArgumentError: Symbol Nonexistent could not be found in lab modules Module[CHESSCore, CHESSLibrary]
```

The error suggests close matches when there are any. Lookups only search CHESS and registered lab
modules, so a constant registered in your own session is used through its binding (`DemoPlate`),
not `loc"DemoPlate"`. A lab module must be registered with `CHESSCore.register_lab` and loaded in
the module where the lookup runs. See [Registering Lab Constants](@extref CHESSCore :doc:`manual/registering-lab-constants`).

### "is defined differently by"

A name has two differing definitions, from two libraries or from a library and the session:

```
Duplicate Entry Error: attribute_kinds entry "Turbidity" is defined differently by MyLab and by Main. ...
```

Use the registered definition, or pick a new name. Identical definitions load without an error.
`add_species!` and `add_reagent!` also throw it when a name is registered again with a differing definition. See
[Registering Lab Constants](@extref CHESSCore :doc:`manual/registering-lab-constants`).

## Databases

### "use connect_SQLite to connect to a database"

A `CHESSDatabase` function ran before any database was connected. Call
[`connect_SQLite`](@ref) with the database path first, or [`create_db`](@ref) and then
`connect_SQLite` for a new database. See [Database Architecture](@extref CHESSDatabase :doc:`manual/db-architecture`).

### `UncommittedLocationError`

Thrown by [`upload`](@ref) when a location involved has never been committed to the database:

```
Uncommitted Location Error: Room A has no location_id and has not been committed. See commit_location!.
```

Build the location with [`generate_location`](@ref), or commit an in-memory one with
[`commit_location!`](@ref) and use the location it returns. Nothing is written to the database
when this error is thrown. See [Committing & Uploading](@extref CHESSDatabase :doc:`manual/committing-uploading`).

### "does not exist yet -- use append_ledger or insert_ledger"

`update(...; replace=s)` or [`replace_ledger`](@ref) was given a sequence ID past the end of the
ledger. Only an existing entry can be replaced; append a new one instead, or use `insert=s` to add
one in the middle. See [The Ledger](@extref CHESSDatabase :doc:`manual/ledger`).

### "the new operation is not the same type of operation as the previous one"

[`update`](@ref) with `replace` must replace an operation with the same kind of operation, such as a
transfer with a transfer. To record a different kind of operation at that point, use `insert`. The
database is unchanged.

### Errors from `update` that name a well or stock

After amending history, `update` replays everything that happened afterward to check that the
history is still possible. If the correction makes a later step impossible, such as a transfer out
of a well that would now be empty, the replay throws the same error that step would throw on its
own (for example `WellCapacityError` or `MixingError`), and the database is left unchanged. See
[Caching & Repair](@extref CHESSDatabase :doc:`manual/caching-repair`).

!!! warning "Allocating the ledger row yourself"
    `update` also accepts `ledger_id=replace_ledger(s)` or `ledger_id=insert_ledger(s)`. Those
    functions write their ledger row when they are called, before `update` starts, so that row is
    not rolled back if `update` fails. The slot is left with a newer, empty revision, and
    reconstructions no longer see the operation that was there. Use `replace=s` or `insert=s`
    instead.

## Installation and environment

### Julia version

CHESS needs Julia 1.12.4 or later, the version that its packages declare in their `[compat]` entries.
Check with `versioninfo()`.

### `Pkg.add("CHESS")` cannot find a package

Pkg reports either `CHESS (not found in project, manifest or registry)` or `cannot find name
corresponding to UUID ... in a registry`. The first means that the Jensen Lab registry is not installed,
the second that the General registry is missing. `Pkg.Registry.status()` lists the installed registries.
Add the missing one as described under [Installation](../index.md#Installation) and run `Pkg.add` again.

### "does not have X in its dependencies" after pulling changes

A package gained a dependency since your local environment was last resolved. Manifest files are
not committed, so resolve again in the environment you are using, for example:

```julia
using Pkg
Pkg.activate("docs")   # or "Pourfecto/docs", "PlateMaps/docs", ...
Pkg.resolve()
```

### Solver licenses

Pourfecto's default optimizer, and the step of `PlateMaps` that splits blocks over plates, use Gurobi,
which needs a license (free for academic use). Pourfecto can use a free solver through its `optimizer`
keyword; see the [Pourfecto documentation](@extref Pourfecto :doc:`index`). `PlateMaps` can use one
through `PlateMaps.set_optimizer!`.
