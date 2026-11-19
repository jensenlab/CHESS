# Sterility

Every [`Well`](@ref) carries a sterility flag, read with `is_sterile`. A new well is not sterile.
The flag is set by observation and carried by [`transfer!`](@ref) and [`discard!`](@ref).

## Observing sterility

```julia
observe!(well, :sterile, true)     # in memory
observe(well, :sterile, true)      # in the ledger
observe(plate, :sterile, true)     # every well of the labware
```

`:sterile` is a facet next to `:locked` and `:active`. Observing a labware sets the flag of every well it
holds; the ledger records one row per well in `ObservedSterility`. Only a well or a labware can be observed
sterile. Use an observation to record a sterile vendor bottle or a well sterilized by filtering or autoclaving;
[`sterilize!`](@ref) is a separate operation and is unchanged.

## `aseptic` transfers and discards

`transfer!` and `discard!` take `aseptic::Bool=true`.

| Operation | Result |
|---|---|
| aseptic transfer from `S` to `D` | `D` is sterile only if `S`, `D` and the transfer were sterile; `S` is unchanged |
| `transfer!(...; aseptic=false)` | `S` and `D` are not sterile |
| `discard!(...; aseptic=false)` | the donor is not sterile |
| `discard!(...)` | the donor is unchanged |

A well holding any organism reads as not sterile whatever its flag, so an aseptic transfer from a culture into a
sterile well leaves the destination not sterile.

```julia
upload(transfer!, sterile_water, bottle, 100u"mL")                    # aseptic: bottle stays sterile
upload(transfer!, powder, bottle, 5u"g"; aseptic=false)               # bottle and powder not sterile
observe(bottle, :sterile, true)                                       # filtered: sterile again
```

`encumber(protocol, transfer!, ...; aseptic=false)` records the flag on the planned transfer. Planned
sterility observations are not supported.

## Reconstruction

[`reconstruct_contents`](@ref) replays sterility observations and the `Aseptic` column of transfers and
discards in ledger order, so the flag is available as of any sequence and time:

```julia
is_sterile(reconstruct_contents(well_id))
is_sterile(reconstruct_contents(well_id, sequence_id))
```

Amendments and voids apply as for other entries: `update(transfer!, ...; replace=seq, aseptic=false)` replaces a
transfer with a non-aseptic one. `observation_discrepancies` reports a `"sterile"` facet where an
observed flag differs from the replayed one. The flag is cached with the contents in `CachedContents.IsSterile`
and is repaired by `repair_content_caches` with the other cached state.

## Existing databases

`connect_SQLite` adds the `ObservedSterility` table and the `Aseptic` and `IsSterile` columns to a database
that lacks them. Existing transfers and discards read as aseptic and every existing well as not sterile.

## Planned sterility

`encumber(protocol, observe!, well, :sterile, true)` plans that a well is sterile at that point of the
protocol (for example after autoclaving). It is replayed with `encumbrances=true` only, in encumbrance
order after the recorded entries. See [Planned facets](encumbrances.md).
