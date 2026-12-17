"""
    mutable struct Labware <: Location

The concrete [`Location`](@ref) subtype for an item built from a product: a plate, tube, rack, bottle, tip
box or instrument. `product` is the [`LabwareProduct`](@ref) or [`InstrumentProduct`](@ref) it was built from,
shared with every other item of that product. The product's fused slots hold [`Well`](@ref)s, built at
creation and never changed; its open slots start empty and take movable occupants (other `Labware`), which
[`move_into!`](@ref) places with [`fit`](@ref). An occupant records the `slot` it sits in and its
[`Placement`](@ref).

`configuration` is the [`InstrumentConfiguration`](@ref) an instrument runs, or `nothing`; it supplies the
mounted heads that [`is_capable`](@ref) reads.
"""
mutable struct Labware <: Location
    const location_id::Union{Integer,Nothing}
    name::String
    const product::RegistryEntry
    parent::Union{Location,Nothing}
    children::Vector{Location}
    attributes::AttributeDict
    reads::Vector{Read}
    is_locked::Bool
    is_active::Bool
    lot::Union{Lot,Nothing}
    const configuration::Union{RegistryEntry,Nothing}
    slot::Union{String,Nothing}
    placement::Union{Placement,Nothing}
end

function Labware(location_id::Union{Integer,Nothing},name::String,product::RegistryEntry;
        parent::Union{Location,Nothing}=nothing,children::Vector{<:Location}=Location[],
        attributes::AttributeDict=AttributeDict(),reads::Vector{Read}=Read[],is_locked::Bool=false,is_active::Bool=true,
        lot::Union{Lot,Nothing}=nothing,configuration::Union{RegistryEntry,Nothing}=nothing,
        slot::Union{AbstractString,Nothing}=nothing,placement::Union{Placement,Nothing}=nothing)
    return Labware(location_id,name,product,parent,Location[children...],attributes,reads,is_locked,is_active,lot,configuration,
        isnothing(slot) ? nothing : String(slot),placement)
end

"""
    lot(x::Location)

The [`Lot`](@ref) that a [`Labware`](@ref) was received as, or `nothing` when none was recorded. Only
labware carries a lot; every other location returns `nothing`. Record one with [`observe!`](@ref).
"""
lot(x::Labware) = x.lot
lot(::Location) = nothing

"""
    product(x::Labware)

The product `x` was built from: a [`LabwareProduct`](@ref) or an [`InstrumentProduct`](@ref).
"""
product(x::Labware) = x.product

"""
    configuration(x::Labware)

The [`InstrumentConfiguration`](@ref) an instrument runs, or `nothing`.
"""
configuration(x::Labware) = x.configuration

"""
    children(x::Labware)

For a labware that holds only wells (a plate, tube, bottle or reservoir), the wells as a `Matrix` of the shape
of its well grid, column-major: `children(plate)[2]` and `children(plate)[2,1]` are B1, `children(plate)[1,2]`
is A2. For a labware with open slots (a rack, box or deck), the occupants as a `Vector`, in the order they
were placed.
"""
function AbstractTrees.children(x::Labware)
    ch = x.children
    rows, cols = shape(x)
    length(ch) == rows*cols > 0 && all(c -> c isa Well,ch) || return ch
    reshape(ch,rows,cols)
end

"""
    slot(x::Location)

The name of the slot `x` is placed in, or `nothing` when it sits in no slot (a well, or a labware in a
[`GenericLocation`](@ref) or at the root). See [`placement`](@ref).
"""
slot(x::Labware) = x.slot
slot(::Location) = nothing

"""
    placement(x::Location)

The [`Placement`](@ref) (anchor cell, rotation, stack end) of `x` in its slot, or `nothing` when it is in no
slot.
"""
placement(x::Labware) = x.placement
placement(::Location) = nothing

"""
    wells(x::Labware)

The wells of `x` as a `Matrix` of the shape of its well grid (see [`shape`](@ref)), column-major like
[`children`](@ref).
"""
function wells(x::Labware)
    sh = shape(x)
    ws = Location[c for c in children(x) if c isa Well]
    length(ws) == prod(sh) || throw(ArgumentError("the wells of $(name(x)) do not form a grid"))
    layout = _well_layout(product(x))
    Matrix{Location}(ws[layout])
end

# Ergonomic array-like indexing over the well grid. Deliberately no Base.setindex! (wells are fixed) and no
# AbstractArray subtyping (would pull in push!/resize!/broadcasting semantics that don't apply).
Base.getindex(lw::Labware, i::Integer, j::Integer) = wells(lw)[i,j]
Base.getindex(lw::Labware, i::Int) = wells(lw)[i]
Base.size(lw::Labware) = shape(lw)
Base.length(lw::Labware) = prod(shape(lw))
# stocks/add_stock! (Labware+Stock convenience helpers) live in interop/dataframe_interface.jl --
# Stock isn't defined yet at this point in CHESSCore's include order (stocks/Stocks.jl loads later).
Base.eachindex(lw::Labware) = eachindex(wells(lw))
Base.iterate(lw::Labware, state...) = iterate(wells(lw), state...)
