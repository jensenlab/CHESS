# Movement & Occupancy

```@meta
DocTestSetup = :(using CHESSCore, Unitful; import Main.ExampleLab)
DocTestFilters = [r"└ @ CHESSCore .*"]
```

This page describes how [locations](core-concepts.md) move within a hierarchy.

A room or bench is a [`GenericLocation`](@ref): it takes any location and has no capacity
limit. A plate, rack or instrument, including an incubator or a freezer, is a
[`Labware`](@ref) built from a product, and it takes only what its open slots hold (see [Placement into open slots](#Placement-into-open-slots)).

## `move_into!`

[`move_into!(parent, child)`](@ref) builds and changes the hierarchy. It reassigns `child`'s parent
to `parent`, removing it from its previous parent.

```jldoctest movement
julia> lab = build_location("Lab");

julia> bench = build_location("Bench");

julia> shelf = build_location("Shelf");

julia> plate = build_location(loc"WP96", "Plate 1");

julia> move_into!(lab, bench)

julia> move_into!(lab, shelf)

julia> move_into!(bench, plate)
```

```mermaid
graph TD
    Lab[Lab] --> Bench[Bench]
    Lab[Lab] --> Shelf[Shelf]
    Bench[Bench] --> Plate[Plate]
```

[`parent(x)`](@ref parent) returns the parent of `x`, or `nothing` if `x` is at the root of its
tree. [`children(x)`](@ref children) returns its children.

```jldoctest movement
julia> children(lab)
2-element Vector{Location}:
 Bench
 Shelf

julia> print(parent(plate))
Bench
```

Over an experiment, a plate might start on a bench, move onto a shelf overnight, and then move
into a plate reader to be measured. Each is the same kind of event: a location moving into a new
parent.

Moving the plate onto the shelf:

```jldoctest movement
julia> move_into!(shelf, plate)
```

The tree changes accordingly.

```mermaid
graph TD
    Lab2[Lab] --> Bench2[Bench]
    Lab2 --> Shelf2[Shelf]
    Shelf2 --> Plate2[Plate]
```

`Bench` no longer has `Plate` as a child and `Shelf` does. `Lab` does not change, because the
`Lab`/`Plate` relationship was never recorded. A move changes exactly one relationship, a
location's parent, and everything nested inside that location moves with it.

The children confirm the change: `bench` has no children, `shelf` has `plate`, and `lab`'s
children are unchanged:

```jldoctest movement
julia> children(bench)
Location[]

julia> children(shelf)
1-element Vector{Location}:
 Plate 1

julia> children(lab)
2-element Vector{Location}:
 Bench
 Shelf
```

## Placement into open slots

Not every move is allowed. `move_into!` calls [`can_move_into(parent, child)`](@ref), which refuses a
move for one of these reasons:

- [`LockedLocationError`](@ref): `child` is [`is_locked`](@ref).
- [`AlreadyLocatedInError`](@ref): `child` is already inside `parent`.
- [`PlacementError`](@ref): `parent` is a `Labware` and no open slot takes `child`. The error lists
  the reasons for each slot tried.
- [`FixedMembershipError`](@ref): `child` is a `Well`, which is permanently fused to its `Labware`
  (see [Locations](core-concepts.md)).

A `GenericLocation` accepts any other child. A `Labware` accepts only labware, and only into one of
the open slots of its product. A slot takes a child when both rules hold:

- **holds**: the slot lists a holding interface that the child's product presents. A bench
  position accepts `SBSFootprint`, and a 96-well plate presents it.
- **clears**: the child's outer shape fits inside the slot's envelope at the chosen rotation, when
  both shapes are known.

A slot also limits how many children it takes: a single slot holds one, a grid of cells holds as many
as fit without overlap, and a stack takes children at either end. [`fit`](@ref CHESSCore.fit) returns the verdict and
the reasons.

```jldoctest movement
julia> deck = build_location(loc"BenchDeck", "Deck");

julia> deck_plate = build_location(loc"WP96", "Plate 2");

julia> move_into!(deck, deck_plate)
┌ Warning: Unknown geometry: the slot has no envelope for slot "benchtop_1"; the declared rule decides
└ @ CHESSCore ...

julia> slot(deck_plate)
"benchtop_1"
```

When `move_into!` is called with no `slot`, the first open slot, in the order of the product, that
takes the child is used. The keywords `slot` and `placement` choose a slot and a
[`Placement`](@ref CHESSCore.Placement) (anchor cell, rotation and stack end) explicitly:

```julia
move_into!(deck, deck_plate; slot = "benchtop_2", placement = CHESSCore.Placement(rotation = 90))
```

The slot and placement are recorded on the child, so a location also knows where it sits:
`slot(deck_plate)` and `placement(deck_plate)` return them, and both are `nothing` for a
location in a `GenericLocation`.

**Occupancy.** [`occupancy`](@ref) is a report derived from the slots: the fraction of the open slots
of a `Labware` that is taken, an exact `Rational`. A cell grid counts the cells covered, and a stack
counts its capacity. Nothing is stored, so there is no rule to register.

```jldoctest movement
julia> occupancy(deck)
1//3
```

The occupancy of a plate, whose slots are all fused wells, is `0//1` however many of its wells
hold material.

**Locking and activity.** [`is_locked`](@ref) says whether a location can be moved out of its
current parent. Children of a locked location can still be moved. [`is_active`](@ref) is a general
on/off flag. `lock!`, `unlock!`, and `toggle_lock!` change the lock, and `activate!`,
`deactivate!`, and `toggle_activity!` change the active flag.

**Names.** `rename!(location, new_name)` changes [`name`](@ref). The new name may equal a sibling's
name, because names need not be unique, but it cannot be empty, and a well cannot be renamed (its name
is its position in its labware). Run through `upload(rename!, location, new_name)` the rename is a ledger
entry: a reconstruction as of an earlier sequence returns the earlier name, and `find_locations` matches
the name in force at the sequence it is asked about. `update(rename!, location, new_name; replace=s)`
amends an earlier rename.

```jldoctest movement
julia> lock!(plate);

julia> move_into!(bench, plate)
ERROR: Locked Location Error with: Plate 1
```

## Checking a move before making it

`can_move_into` never returns false. It returns the slot the child would go into, or throws one of the errors above. To
check a move without performing it, call `can_move_into` and catch the error:

```jldoctest movement
julia> try
           can_move_into(bench, plate)
       catch e
           println("can't move: ", e)
       end
can't move: LockedLocationError(Plate 1)
```

## Detaching a location

`move_into!(nothing, child)` removes a location from the hierarchy, leaving it with no parent:

```jldoctest movement
julia> unlock!(plate);

julia> move_into!(nothing, plate)

julia> parent(plate) === nothing
true
```

## Querying the hierarchy

Four functions answer questions about the hierarchy:

- [`ancestors`](@ref) returns the chain of parents of a location, from the nearest to the farthest.
  The keyword `rev=true` reverses the order.
- [`get_all_within`](@ref) returns every location of a given type inside a location, at any depth.
- [`children_named`](@ref) returns every direct child with a given name as a vector, which can be
  empty. Names are not unique. Indexing a location by name, as in `plate["A1"]`, throws an error if
  no child or more than one child has the name, and `children_named` leaves that case to the caller.
- [`wells`](@ref) returns the wells of a `Labware` as a matrix with the shape of its well grid.

```jldoctest movement
julia> move_into!(bench, plate)

julia> ancestors(plate)
3-element Vector{Location}:
 Plate 1
 Bench
 Lab

julia> ancestors(plate; rev=true)
3-element Vector{Location}:
 Lab
 Bench
 Plate 1

julia> get_all_within(lab, Labware)
1-element Vector{Labware}:
 Plate 1

julia> length(get_all_within(lab, Well))
96

julia> children_named(lab, "Bench")
1-element Vector{Location}:
 Bench

julia> children_named(lab, "Freezer")
Location[]

julia> size(wells(plate))
(8, 12)
```

[Environmental Attributes & Inheritance](attributes.md) describes the environment a location
carries in addition to its place in the hierarchy.

