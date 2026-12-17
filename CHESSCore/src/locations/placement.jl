# Products as the kind of a Labware: lookup, derived structure, capability, and placement into open slots.

const _Product = Union{LabwareProduct,InstrumentProduct}

"""
    lookup_product(name)

The [`LabwareProduct`](@ref) or [`InstrumentProduct`](@ref) registered under `name`. Throws
[`UnknownEntryError`](@ref) when neither registry has it.
"""
function lookup_product(name::AbstractString)
    haskey(registry(LabwareProduct).entries,String(name)) && return lookup_entry(LabwareProduct,name)
    haskey(registry(InstrumentProduct).entries,String(name)) && return lookup_entry(InstrumentProduct,name)
    lookup_entry(LabwareProduct,name) # raises the registry's UnknownEntryError, listing the registered names
end

"""
    @loc_str(name)

String macro for the product registered under `name`: `loc"WP96"` is the [`LabwareProduct`](@ref) (or
[`InstrumentProduct`](@ref)) named `WP96`, looked up when the expression runs. It is a pure lookup: nothing
is built. Build an item with [`build_location`](@ref), e.g. `build_location(loc"WP96","Plate 1")`.
"""
macro loc_str(name)
    :(CHESSCore.lookup_product($(String(name))))
end

slots(p::_Product) = p.slots
"""
    slots(x::Labware)

The slot list of the product `x` was built from.
"""
slots(x::Labware) = slots(product(x))

# The fused slots of a labware hold its wells, in the order the wells are built and stored: column by column
# (A1, B1, ...) where they form a grid. Those of an instrument hold its fixed heads, and build no wells.
_fused_slots(p::LabwareProduct) = _well_layout_full(p)[4]
_fused_slots(::InstrumentProduct) = Slot[]
_open_slots(p::_Product) = Slot[s for s in p.slots if !s.fused]

# (rows, cols, index matrix, ordered slots): the grid the fused slots of a product form, derived from their
# centres, and those slots in column-major order, so that `M == LinearIndices(M)`. Slots that do not form a full
# grid are laid out as one row, in the order the product declares them.
const _layout_cache = IdDict{Any,Tuple{Int,Int,Matrix{Int},Vector{Slot}}}()
function _well_layout_full(p::_Product)
    get!(_layout_cache,p) do
        fs = p isa LabwareProduct ? Slot[s for s in p.slots if s.fused] : Slot[]
        n = length(fs)
        n == 0 && return (0,0,zeros(Int,0,0),fs)
        row = (1,n,reshape(collect(1:n),1,n),fs)
        # a fused slot with an unknown centre cannot be placed in a grid
        any(s -> ismissing(s.centre),fs) && return row
        xs = sort!(unique(round.(Int,[1000*s.centre[1] for s in fs])))
        ys = sort!(unique(round.(Int,[1000*s.centre[2] for s in fs])))
        length(xs)*length(ys) == n || return row
        M = zeros(Int,length(ys),length(xs))
        for (i,s) in enumerate(fs)
            M[searchsortedfirst(ys,round(Int,1000*s.centre[2])),searchsortedfirst(xs,round(Int,1000*s.centre[1]))] = i
        end
        all(>(0),M) || return row
        (length(ys),length(xs),reshape(collect(1:n),length(ys),length(xs)),fs[vec(M)])
    end
end
_well_layout(p::_Product) = _well_layout_full(p)[3]
shape(p::_Product) = (l = _well_layout_full(p); (l[1],l[2]))
shape(x::Labware) = shape(product(x))

vendor(x::Labware) = product(x).vendor
catalog(x::Labware) = product(x).catalog_number

"""
    wellcapacity(p::LabwareProduct)

The stated capacity of the wells of `p` as a volume, or `missing` when the product has no well
specification.
"""
wellcapacity(p::LabwareProduct) = ismissing(p.well) ? missing : p.well.capacity

# Capability: an instrument Labware reads its configuration's heads, else its product's fixed heads.
heads(::LabwareProduct) = HeadProduct[]
actuatable_attributes(::LabwareProduct) = Set{Symbol}()
performable_operations(::LabwareProduct) = Set{Function}()
readable_types(::LabwareProduct) = Set{Symbol}()
is_capable(::LabwareProduct) = false
_capable(x::Labware) = isnothing(x.configuration) ? x.product : x.configuration
is_capable(x::Labware) = is_capable(_capable(x))
actuatable_attributes(x::Labware) = actuatable_attributes(_capable(x))
performable_operations(x::Labware) = performable_operations(_capable(x))
readable_types(x::Labware) = readable_types(_capable(x))

"""
    Occupant(x::Labware)

What the slots see of `x`: its product's [`Occupant`](@ref). An instrument cannot be an occupant.
"""
Occupant(x::Labware) = Occupant(product(x))
Occupant(p::InstrumentProduct) = throw(ArgumentError("instrument \"$(p.name)\" cannot be placed in a slot"))

# The cells of `slot` taken by the children placed there, and how many there are.
function _taken(parent::Labware,s::Slot)
    cells = Set{Tuple{Int,Int}}()
    n = 0
    for c in children(parent)
        c isa Labware && c.slot == s.name || continue
        n += 1
        s.form isa CellGrid && union!(cells,cells_covered(s,Occupant(c),c.placement))
    end
    cells, n
end

# The open slot named `slot`.
function _named_slot(parent::Labware,slot)
    open = _open_slots(product(parent))
    i = findfirst(s -> s.name == String(slot) && !s.fused,product(parent).slots)
    isnothing(i) && throw(ArgumentError("$(name(parent)) has no open slot \"$slot\"; open slots: $(join(first([s.name for s in open],20),", "))"))
    product(parent).slots[i]
end

"""
    can_move_into(parent::Labware,child::Location; slot=nothing, placement=Placement())

Whether `child` may be placed in the open slot `slot` of `parent` at `placement`: the same checks as
[`fit`](@ref) (`holds`, allowed rotation, `clears`, free cells and matching pitch in a cell grid, capacity and
end of a stack). When `slot` is left out, the first open slot, in the product's slot order, that allows the
placement is used. Throws [`PlacementError`](@ref) with the reasons when the placement is not allowed, and an
`ArgumentError` for a `slot` that is not an open slot of `parent`.
"""
function can_move_into(parent::Labware,child::Location;slot=nothing,placement::Placement=Placement())
    is_locked(child) && throw(LockedLocationError(child))
    AbstractTrees.ischild(child,parent) && throw(AlreadyLocatedInError())
    child isa Labware || throw(PlacementError(parent,child,["$(name(child)) is not labware, so no slot holds it"]))
    isnothing(slot) || return _check_slot(parent,child,_named_slot(parent,slot),placement)
    open = _open_slots(product(parent))
    isempty(open) && throw(PlacementError(parent,child,["$(name(parent)) has no open slots"]))
    reasons = String[]
    for s in open
        try
            return _check_slot(parent,child,s,placement)
        catch e
            e isa PlacementError || rethrow()
            length(reasons) < 3 && append!(reasons,e.reasons)
        end
    end
    throw(PlacementError(parent,child,vcat(["no open slot of $(name(parent)) takes $(name(child))"],reasons)))
end

# `s` when `child` may be placed in it at `placement`, a `PlacementError` otherwise.
function _check_slot(parent::Labware,child::Labware,s::Slot,placement::Placement)
    occupied, n = _taken(parent,s)
    s.form isa Single && n >= 1 &&
        throw(PlacementError(parent,child,["slot \"$(s.name)\" already holds an occupant"]))
    f = try
        fit(s,Occupant(child),placement;occupied,count=n)
    catch e
        e isa ArgumentError || rethrow()
        throw(PlacementError(parent,child,[e.msg]))
    end
    f.allowed || throw(PlacementError(parent,child,f.reasons))
    return s
end

function add_to!(parent::Labware,child::Location;slot=nothing,placement::Placement=Placement())
    s = can_move_into(parent,child;slot,placement)
    if s.form isa Stack && placement.stack_end == :bottom
        i = findfirst(c -> c isa Labware && c.slot == s.name,parent.children)
        isnothing(i) ? push!(parent.children,child) : insert!(parent.children,i,child)
    else
        push!(parent.children,child)
    end
    child.parent = parent
    child.slot = s.name
    child.placement = placement
    invalidate_environment!(child)
    return nothing
end

# Taking an occupant out of a stack is possible only at an end the stack is reached at.
function _check_release(parent::Labware,child::Location)
    child isa Labware && !isnothing(child.slot) || return nothing
    i = findfirst(s -> s.name == child.slot,product(parent).slots)
    isnothing(i) && return nothing
    s = product(parent).slots[i]
    s.form isa Stack || return nothing
    order = Location[c for c in children(parent) if c isa Labware && c.slot == s.name]
    stack_end = child === last(order) && :top in s.form.ends ? :top :
                child === first(order) && :bottom in s.form.ends ? :bottom : nothing
    isnothing(stack_end) &&
        throw(FixedMembershipError(parent,"$(name(child)) is not at a reachable end of stack \"$(s.name)\"; a stack is reached at $(join(s.form.ends,", ")) only"))
    return nothing
end
_check_release(::Union{Location,Nothing},::Location) = nothing

# Forget the slot and placement of `x`, as when it leaves a labware.
function _clear_placement!(x::Location)
    if x isa Labware
        x.slot = nothing
        x.placement = nothing
    end
    return nothing
end
