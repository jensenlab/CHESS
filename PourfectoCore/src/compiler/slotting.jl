
# slotting functions find a layout for labware on a robot with a particular configuration


"""
    SlottingDict = Dict{Labware,Tuple{DeckPosition,Int}}

Alias for a mapping from each piece of labware to the `(DeckPosition, slot)` it has been assigned to
on an instrument's deck. Produced by [`slotting_greedy`](@ref)/[`packing_greedy`](@ref), and consumed
by [`write_instrument_files`](@ref).
"""
SlottingDict = Dict{Labware,Tuple{DeckPosition,Int}}

"""
    slottingdict_to_df(slotting::SlottingDict) -> DataFrame

Convert a `SlottingDict` describing labware placement into a `DataFrame`.

The input dictionary is expected to map each labware object `s` to a 2-tuple of the form `(deck_position, slot)`, where:

- `deck_position` is an object whose human-readable identifier is given by
  `name(deck_position)`.
- `slot` is a `String` or `Integer` identifying the slot within that deck
  position.

# Arguments
- `slotting::SlottingDict`: Dictionary of labware placement info.

# Returns
- `DataFrame`: A table with columns `Position`, `Slot`, `LabwareID`, and `Name`.
"""
function slottingdict_to_df(slotting::SlottingDict)
    # Pourfecto builds labware via CHESSCore.build_location, which is never committed to a database
    # (see CHESSCore/src/locations/build_location.jl) -- its location_id is always `nothing`, not an
    # Integer, so this must tolerate that rather than assume a committed-location workflow. `missing`
    # (not `nothing`) is used here since that's the sentinel DataFrames/CSV.jl actually knows how to
    # write out (as an empty cell) -- CSV.write errors on a raw `nothing` value.
    labware_ids = Union{Integer,Missing}[]
    labware_names = String[]
    deck_position = String[]
    slot = Union{String,Integer}[]

    for s in keys(slotting)
        push!(labware_ids,something(location_id(s),missing))
        push!(labware_names,CHESSCore.name(s))
        push!(deck_position,slotting[s][1].name)
        push!(slot,slotting[s][2])
    end 
    
    return DataFrame(Position=deck_position,Slot=slot,LabwareID=labware_ids,Name=labware_names)
end 




"""
    slot_well(position::DeckPosition, slot::Int) -> String

Translate a bare linear slot index (as produced by the `Int`-typed [`slotting_greedy`](@ref)/`SlottingDict`
machinery) into an unambiguous well name (`"A1"`, `"B3"`, ...) using `position`'s `(rows,cols)` grid shape.
A bare integer has no row-major or column-major meaning on a real deck, so instrument files that name a
tube position write this string. It uses the `CartesianIndices`/[`cartesian_to_well`](@ref) convention
applied to plate wells elsewhere, so a rack slot `i` and a plate well `i` are numbered consistently.
"""
slot_well(position::DeckPosition,slot::Int) = cartesian_to_well(CartesianIndices(slots(position))[slot])

"""
    waste_location(config::Configuration) -> Union{Nothing,Tuple{String,String}}

The `(deck position name, well)` of the `config`'s reserved waste fixture, where blowouts are discarded, or
`nothing` if it has none. This is the default `waste_target` of the Nimbus batching functions. See [`Reserved`](@ref).
"""
function waste_location(config::Configuration)
    i = findfirst(r -> r.waste,reserved(config))
    isnothing(i) && return nothing
    r = reserved(config)[i]
    (r.position.name,slot_well(r.position,r.slot))
end

"""
    deck_position(config::Configuration, name::AbstractString) -> DeckPosition

The position of `config`'s deck called `name`.
"""
function deck_position(config::Configuration,name::AbstractString)
    i = findfirst(p -> p.name == name,vec(deck(config)))
    isnothing(i) && throw(ArgumentError("the deck of $(CHESSCore.name(config)) has no position \"$name\"; positions: $(join([p.name for p in deck(config)],", "))"))
    vec(deck(config))[i]
end

"""
    slotting_greedy(labware::Vector{<:Labware}, config::Configuration; pinned::SlottingDict=SlottingDict()) -> SlottingDict

Greedily assign each piece of `labware` to an open, admissible deck slot on `config`'s deck. Labware
sharing a name (e.g. the same physical plate used as both a source and a target) is slotted once and
shares that slot. Errors if any labware can't be placed on `config`'s deck at all
(see [`can_place`](@ref)); labware that can be placed but for which no slot remains open is returned
in the `not_placed` local (not currently surfaced -- see [`packing_greedy`](@ref), which calls this
repeatedly to produce one or more slotting solutions covering everything).

The [`reserved`](@ref) fixtures of `config` (installed hardware such as a waste conical) occupy their slots
in every result, and no other labware is placed there. `pinned` adds further fixed `labware => (position,slot)`
assignments, which are removed from consideration the same way. Pinned and reserved labware is skipped by
the ordinary placement loop.
"""
function slotting_greedy(labware::Vector{<:Labware},config::Configuration;pinned::SlottingDict=SlottingDict())
    pinned = merge(SlottingDict(r.labware => (r.position,r.slot) for r in reserved(config)),pinned)
    for lw in labware
        CHESSCore.name(lw) in CHESSCore.name.(collect(keys(pinned))) && continue
        can_place(lw,config) || error("labware type $(typeof(lw)) cannot be placed on a $(CHESSCore.name(config)) deck")
    end
    slotting = SlottingDict()
    open_slots = Set{Tuple{DeckPosition,Int}}()

    for position in deck(config)
        n_slots = prod(slots(position))
        for i in 1:n_slots
            push!(open_slots,(position,i))
        end
    end

    for (lw,s) in pinned
        slotting[lw] = s
        delete!(open_slots,s)
    end

    pinned_names = CHESSCore.name.(collect(keys(pinned)))
    labware_to_place = Labware[] # only place labware with unique names. Some sources can also be targets, so we need to avoid double counting them
    duplicate_labware = Labware[]
    for lw in labware
        CHESSCore.name(lw) in pinned_names && continue # already pinned above
        if !in(CHESSCore.name(lw), CHESSCore.name.(labware_to_place))
            push!(labware_to_place,lw)
        else
            push!(duplicate_labware,lw)
        end
    end


    not_placed=Labware[]
    for lw in labware_to_place
        placed=false
        for s in open_slots
            if can_place(lw,s[1],config)
                slotting[lw]= s
                delete!(open_slots,s)
                placed=true
                break
            end
        end

        if !placed
            push!(not_placed,lw)
        end
    end

    placed_labware = collect(keys(slotting))
    for lw in duplicate_labware
       idx =findfirst(x->CHESSCore.name(lw) == CHESSCore.name(x),placed_labware)
        slotting[lw] = slotting[placed_labware[idx]] # slot the duplicate labware back into the same spot
    end


    return slotting
end



"""
    packing_greedy(pairings::Vector{Tuple{Labware,Labware}}, config::Configuration; kwargs...) -> Vector{SlottingDict}

Produce one or more [`SlottingDict`](@ref) layouts covering every `(source,target)` pairing that must
be co-slotted, by repeatedly calling [`slotting_greedy`](@ref) on the full remaining labware set and
peeling off however many pairings that solution satisfies, until every pairing is covered. Each
returned `SlottingDict` becomes one compiled protocol (see [`compile`](@ref)).

This is the default `packing_method` for [`compile`](@ref) and the extension point instruments should
override only when they have unusual slotting constraints -- e.g. `Cobra` overrides this to always
produce one protocol per pairing (it only has two deck slots and deliberately wants a fresh protocol
whenever the labware pairing changes), rather than greedily co-packing as many pairings as possible
into each protocol the way this generic implementation does.
"""
function packing_greedy(pairings::Vector{Tuple{Labware,Labware}},config::Configuration;kwargs...)

    slotting_dicts=SlottingDict[]
    remaining= pairings
    all_labware=union(remaining...)
    while length(remaining) > 0 
        slotting=slotting_greedy(all_labware,config)
        pairings_remaining = filter(x-> any(map(y->!in(y,keys(slotting)),x)),remaining)
        if pairings_remaining == remaining 
            error("unsolvable packing arrangement, $(pairings_remaining)")
        end 
        push!(slotting_dicts,slotting)
        remaining = pairings_remaining
        if length(remaining)==0 
            break 
        end 
        all_labware = union(remaining...)
    end
    return slotting_dicts
end

"""
    place_labware(slotting::SlottingDict, design::DataFrame, sources, targets, config::Configuration) -> SlottingDict

Placement step of compiling, run once per protocol after packing. Packing
([`packing_greedy`](@ref)) decides which labware share a deck load, i.e. the bounds of each protocol;
placement decides where that labware sits within the protocol, now that its transfer `design` is
known. The default returns `slotting` unchanged. Instruments whose execution cost depends on where
labware sits override it (see `NimbusFourChannel`, which places source tubes to match its channel
order). An override must keep the same set of labware and return a valid slotting for `config`.
"""
place_labware(slotting::SlottingDict,design::DataFrame,sources::Vector{<:Labware},targets::Vector{<:Labware},config::Configuration) = slotting



