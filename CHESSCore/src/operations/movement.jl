

"""
    can_move_into(parent::Location,child::Location)

returns `true` if child can be moved into parent, throw an error if not

there are three errors that prevent movement

1) [`LockedLocationError`](@ref): `child` is locked in its current parent.
2) [`AlreadyLocatedInError`](@ref): `child` is already located in `parent`
3) [`FixedMembershipError`](@ref): `child` is a [`Well`](@ref) -- wells are physically fused to their
   labware and can never be independently relocated (see the `can_move_into(::Location,child::Well)`
   method below).

A [`GenericLocation`](@ref) has no capacity limit and accepts any location. A [`Labware`](@ref) accepts a
child only into an open slot, checked by [`fit`](@ref): see `can_move_into(::Labware,child)`, which throws
[`PlacementError`](@ref).

See also: [`move_into!`](@ref)
"""
function can_move_into(newparent::Location,child::Location)
        if is_locked(child)
                throw(LockedLocationError(child))
        end

        if AbstractTrees.ischild(child,newparent)
                throw(AlreadyLocatedInError())  #the child is already located in parent
        end
        return true
end



"""
    can_move_into(::Location,child::Well)

A [`Well`](@ref) is physically fused to its [`Labware`](@ref) and can never be independently
relocated -- this always throws [`FixedMembershipError`](@ref). Dispatches ahead of the generic
`can_move_into(::Location,::Location)` for any `Well` child.
"""
function can_move_into(::Location,child::Well)
    throw(FixedMembershipError(child,"Wells are physically fused to their Labware and cannot be independently relocated"))
end

"""
    remove!(parent::Labware,child::Location)
    remove!(parent::Well,child::Location)

Wells are fixed at creation, so removing one from a `Labware` throws [`FixedMembershipError`](@ref); the
occupants of its open slots can be removed. Wells never have children.
"""
function remove!(parent::Labware,child::Location)
    child isa Well && throw(FixedMembershipError(parent,"Labware wells are fixed at creation; wells cannot be removed"))
    filter!(x->x !== child,parent.children)
    return nothing
end

function remove!(parent::Well,child::Location)
    throw(FixedMembershipError(parent,"Wells cannot have children"))
end

function remove!(parent::Location,child::Location)
    filter!(x->x !== child,parent.children)
    return nothing
end

"""
    add_to!(parent::Well,child::Location)
    add_to!(parent::Labware,child::Location;slot=nothing,placement=Placement())

`Well`s never have children and throw [`FixedMembershipError`](@ref). A `Labware` takes a child into one of
its open slots, validated by [`fit`](@ref) (see `can_move_into(::Labware,child)`) and records the slot and
placement on the child; wells are fixed at creation.
"""
function add_to!(parent::Well,child::Location)
    throw(FixedMembershipError(parent,"Wells cannot have children"))
end

function add_to!(parent::Location,child::Location)
    check=can_move_into(parent,child)
    push!(parent.children,child)
    child.parent=parent
    _clear_placement!(child)
    invalidate_environment!(child)
    return nothing
end

function add_to!(parent::Nothing,child::Location)
    child.parent=nothing
    _clear_placement!(child)
    invalidate_environment!(child)
    return nothing
end



"""
    move_into!(parent::Location,child::Location,lock::Bool=false;slot=nothing,placement=Placement(),instrument=nothing)

Move `child` into `parent`, if allowed.

When `parent` is a [`Labware`](@ref), `child` goes into its open slot `slot` (when left out, the first open slot
that allows the placement) at `placement` (a [`Placement`](@ref): anchor cell, rotation and stack end), and the move is
allowed only if [`fit`](@ref) allows it, otherwise [`PlacementError`](@ref) is thrown. A
[`GenericLocation`](@ref) takes any child.

if `lock=true`, then also lock the child after the movement. See [`_check_capability`](@ref) for
`instrument`.
"""
function move_into!(parent::Union{Location,Nothing},child::Location,lock::Bool=false;slot=nothing,placement::Placement=Placement(),instrument::Union{Location,Nothing}=nothing)
    _check_capability(instrument,move_into!)
    oldparent=child.parent
    _check_release(oldparent,child)
    if parent isa Labware
        add_to!(parent,child;slot,placement)
    else
        add_to!(parent,child)
    end
    if !isnothing(oldparent)
        remove!(oldparent,child)
    end
    if lock
        lock!(child)
    end
end

"""
    remove_from_parent!(child::Location; instrument=nothing)

Take `child` out of its parent and leave it located nowhere, like [`move_into!`](@ref) with no new
parent. Throws [`LockedLocationError`](@ref) if `child` is locked, [`FixedMembershipError`](@ref) if
`child` is a [`Well`](@ref) (wells are fixed in their labware), and `ArgumentError` if `child` has
no parent. See [`_check_capability`](@ref) for `instrument`.
"""
function remove_from_parent!(child::Location;instrument::Union{Location,Nothing}=nothing)
    _check_capability(instrument,remove_from_parent!)
    oldparent=child.parent
    isnothing(oldparent) && throw(ArgumentError("$(name(child)) has no parent to be removed from"))
    hasproperty(child,:is_locked) && is_locked(child) && throw(LockedLocationError(child))
    _check_release(oldparent,child)
    remove!(oldparent,child)
    child.parent=nothing
    _clear_placement!(child)
    invalidate_environment!(child)
    return nothing
end
