# Recording and replaying where a labware sits: the slot of its parent, the anchor cell, the rotation and the
# stack end (a `Placement`), and what a location row records about its type: the product by name and content hash,
# the capacity of a well as a value, and the configuration of an instrument.

# the columns `Slot, AnchorRow, AnchorCol, Rotation, StackEnd` of a move of `child`: all `missing` when `child`
# sits in no slot (a well, a location in a `GenericLocation`, or one in no parent)
function _placement_values(child::Location)
    s=CHESSCore.slot(child)
    p=CHESSCore.placement(child)
    (isnothing(s) || isnothing(p)) && return (missing,missing,missing,missing,missing)
    return (s,p.anchor[1],p.anchor[2],p.rotation,string(p.stack_end))
end

# the slot and `Placement` a movement row records, or `nothing, nothing` when it records none
function _placement_from_row(row)
    ismissing(row.Slot) && return nothing,nothing
    return String(row.Slot),CHESSCore.Placement((Int(row.AnchorRow),Int(row.AnchorCol)),Int(row.Rotation),Symbol(row.StackEnd))
end

# Put `child` where a recorded movement row says, without checking the placement again: the move was
# checked when it was made, and the product data it was checked against may have been revised since. With
# `in_order` the child goes last, for rows that are already listed in the order of the stack.
function _replay_move!(parent::Union{Location,Nothing},child::Location,row;in_order=false)
    old=CHESSCore.parent(child)
    isnothing(old) || CHESSCore.remove!(old,child)
    CHESSCore._clear_placement!(child)
    if isnothing(parent)
        child.parent=nothing
        return nothing
    end
    slot,placement=_placement_from_row(row)
    if parent isa Labware && !isnothing(slot)
        i=findfirst(s->s.name == slot,CHESSCore.slots(parent))
        s=isnothing(i) ? nothing : CHESSCore.slots(parent)[i]
        first_in_slot=findfirst(c->c isa Labware && CHESSCore.slot(c) == slot,parent.children)
        if s isa CHESSCore.Slot && s.form isa CHESSCore.Stack && !in_order && placement.stack_end == :bottom && !isnothing(first_in_slot)
            insert!(parent.children,first_in_slot,child) # the bottom of a stack comes first
        else
            push!(parent.children,child)
        end
        child.parent=parent
        child.slot=slot
        child.placement=placement
        CHESSCore.invalidate_environment!(child)
    else
        CHESSCore.add_to!(parent,child) # a parent that holds no slots; a labware parent with no recorded slot takes the first that fits
    end
    return nothing
end

_hash_cache=IdDict{Any,String}()
# the content hash of a registry entry, remembered because reconstruction asks for it once per location
_entry_hash(e::RegistryEntry)=get!(()->String(CHESSCore.content_hash(e)),_hash_cache,e)

# the columns `Type, TypeHash, Capacity, CapacityUnit, ConfigurationName, ConfigurationHash` that describe `k`: a
# product, the capacity of a well, or a location
function _location_row(k::RegistryEntry;configuration=nothing)
    cfg=isnothing(configuration) ? (missing,missing) : (String(configuration.name),_entry_hash(configuration))
    return (location_type_name(k),_entry_hash(k),missing,missing,cfg...)
end
_location_row(k::Unitful.Volume;configuration=nothing) =
    (location_type_name(k),missing,Float64(ustrip(u"µL",k)),"µL",missing,missing)
_location_row(k::Labware;configuration=nothing) = _location_row(CHESSCore.product(k);configuration=CHESSCore.configuration(k))
_location_row(k::Well;configuration=nothing) = _location_row(wellcapacity(k))
_location_row(k::GenericLocation;configuration=nothing) = (location_type_name(k),missing,missing,missing,missing,missing)

const _changed_entries_warned=Set{Tuple{String,String}}()

# warn, once per entry and recorded hash, when `entry` no longer has the content hash recorded with a location
function _check_recorded_hash(entry::RegistryEntry,recorded)
    ismissing(recorded) && return nothing
    current=_entry_hash(entry)
    current == recorded && return nothing
    key=(String(entry.name),String(recorded))
    key in _changed_entries_warned && return nothing
    push!(_changed_entries_warned,key)
    @warn "The registry entry \"$(entry.name)\" has changed since a location was recorded with it" recorded_hash=recorded current_hash=current
    return nothing
end

# the bare location a `Locations` row describes
function _location_from_row(r,id::Integer,nm::AbstractString)
    type_name=String(r.Type)
    loc=location_from_type_name(type_name,id,nm)
    loc isa Labware || return loc
    _check_recorded_hash(CHESSCore.product(loc),r.TypeHash)
    ismissing(r.ConfigurationName) && return loc
    cfg=try
        lookup_entry(InstrumentConfiguration,String(r.ConfigurationName))
    catch e
        e isa UnknownEntryError || rethrow()
        return loc # a configuration the registry no longer has
    end
    _check_recorded_hash(cfg,r.ConfigurationHash)
    return Labware(id,String(nm),CHESSCore.product(loc);configuration=cfg)
end
