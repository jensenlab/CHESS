# Locations

```@meta
DocTestSetup = :(using CHESS)
```

## How CHESS records a lab

CHESS stores the primitive *operations* that change the lab (movements, environmental changes,
transfers, and reads) as a permanent, ordered history called the *ledger*, described in
[The Ledger](@extref CHESSDatabase :doc:`manual/ledger`). The state of the lab at any past or present time is reconstructed by
replaying that history through a lab engine, which is `CHESSCore`. This page describes the most
fundamental object in that engine, the **location**.

## What a location is

Every physical thing in a lab is modeled as a *location*: a room, a bench, an incubator, a
microwell plate, a single well inside that plate, a liquid-handling robot. Anything that occupies
space in the lab is a location.

## Location hierarchy

Locations are nested. A well is inside a plate, a plate inside an incubator, and an incubator
inside a room. This nesting forms a hierarchy: every location has at most one parent, and most can
have multiple children.

```mermaid
graph TD
    Lab[Lab] --> Room[Room]
    Room --> Incubator[Incubator]
    Room --> Bench[Bench]
    Incubator --> Plate["Plate (WP96)"]
    Plate --> WellA1[Well A1]
    Plate --> WellA2[Well A2]
    Plate --> WellDots[...]
```

A location's stored relationships are one level deep. Nothing records that a well is in a room,
only that the well is in its plate, the plate is in its incubator, and the incubator is in the
room. Finding the room from the well means following that chain one step at a time. As a result, a
location moves whenever its parent moves: if the incubator is wheeled into a different room, every
plate and well inside it moves with it, with nothing extra to record.

## The three location types

Locations come in three structural types.

- **[`GenericLocation`](@ref)**: a container with mutable, unordered membership. Children can be
  added and removed freely, subject to the rules in [Movement & Occupancy](movement.md). Examples
  are labs, rooms, benches and shelves.
- **[`Labware`](@ref)**: a fixed set of slots, built once from its product and never
  restructured afterward. Adding or removing a slot throws `FixedMembershipError`. The labware as a
  whole can still be moved; only its internal slots are fixed. Examples are microwell plates,
  bottles, tube racks, and the instruments with slots, such as the incubators and freezers of
  `CHESSLibrary`.
- **[`Well`](@ref)**: a terminal leaf that never has children. A well is permanently fused to its
  labware and cannot be relocated on its own. A well is also the only place material is stored;
  see [Stocks & Chemistry](stocks.md). Labware and generic locations never hold reagents.

Some locations are also **capability-bearing**: they can act on other locations by moving them,
reading them, or changing their environment. An autoclave and a liquid-handling robot are
examples. Capability comes from the heads of an instrument [product](#Products): a location is
capability-bearing when it has heads (`is_capable`). A capability-bearing location is still a
`GenericLocation` or a `Labware`, whichever its shape calls for. See
[Reads & Instrument Measurements](reads.md) for instrument reads.

## Products

A 96-well plate and a 384-well plate are both `Labware`, with different numbers of wells in
different arrangements. A *product* stores the data that distinguishes them. Every labware and
instrument is built from one product, and its type does not change with the product. A registered
product is a named, immutable value shared by every location built from it:

- a [`LabwareProduct`](@ref) describes a plate, tube, bottle or rack: its body shape, its slots,
  the capacity of its wells, the holding interfaces it presents and the vendor and catalog number;
- an [`InstrumentProduct`](@ref) describes an instrument the same way, with the heads fixed in its
  slots;
- a [`HeadProduct`](@ref) describes a controller and the operations, attributes and reads it
  performs.

Products are registered from data files, so a new plate model or instrument is added without code.
CHESS already includes the common ones through `CHESSLibrary`. The [`@loc_str`](@ref) string
macro recalls a product by name:

```jldoctest core_concepts
julia> loc"WP96"
LabwareProduct("WP96")

julia> shape(build_location(loc"WP96"))
(8, 12)
```

A product lists its slots. A *fused* slot holds a well that is part of the
labware for good, so a 96-well plate has 96 fused slots, one per well. An *open* slot takes other
labware, such as the plate positions of an instrument or the bores of a tube rack. A location has no
slot of its own: slots belong to the product, and a location records which slot of its parent it
sits in.

A well gets its capacity from the product that builds it. A [`GenericLocation`](@ref) has no
product and no capacity limit.

!!! note
    A string such as `loc"WP96"` is the only way to name a product from lab code. Registering a
    product binds no constant in the calling module, so a lab can register hundreds of products
    without adding names to the namespace of code that loads it. See
    [Registering Lab Constants](registering-lab-constants.md).

## Creating and inspecting a location

[`build_location(product, name)`](@ref) creates a location of any type. For a `GenericLocation` it
builds one node. For a `Labware` it builds a well in every fused slot in the same call, so a
half-built plate cannot exist.

A `Location` prints as its name inside collections and string interpolation. The REPL shows a
detailed report: product, lock and active state, parent, a summary of children, attributes, and
reads.

```jldoctest core_concepts
julia> plate = build_location(loc"WP96", "Plate 1")
Plate 1 [WP96]
  id: N/A   locked: false   active: true
  parent: (root)

Labware: shape (8, 12), vendor generic, catalog n/a

Children: 96 total, 0.0% of open slots occupied
  Well: 96
```

!!! note 
    `id: N/A` means the location has not been committed to a database. See
    [Committing & Uploading](@extref CHESSDatabase :doc:`manual/committing-uploading`).

[Movement & Occupancy](movement.md) describes how a location is moved between parents and the
rules that govern moves.
