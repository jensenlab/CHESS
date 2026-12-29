# What a slot sees of a product, and the generated compatibility matrix.

const _ProductWithSlots = Union{LabwareProduct,HeadProduct}

# The grid of a product's own wells: the rows and columns of its fused slot centres and their pitch. A
# product without fused slots, or with fused slots that do not form a regular grid, is one cell.
function _own_grid(p::LabwareProduct)
    fused = [s for s in p.slots if s.fused]
    isempty(fused) && return 1, 1, missing, missing
    any(s -> ismissing(s.centre),fused) && return 1, 1, missing, missing
    xs = sort!(unique(round.(first.(getfield.(fused,:centre));digits=4)))
    ys = sort!(unique(round.(last.(getfield.(fused,:centre));digits=4)))
    length(xs)*length(ys) == length(fused) || return 1, 1, missing, missing
    length(ys), length(xs), length(xs) > 1 ? round(xs[2]-xs[1];digits=4) : missing, length(ys) > 1 ? round(ys[2]-ys[1];digits=4) : missing
end
_own_grid(::HeadProduct) = (1,1,missing,missing)

"""
    Occupant(product)

What a slot sees of a [`LabwareProduct`](@ref) or [`HeadProduct`](@ref): its body shape, the interfaces it
presents, and the grid of its fused slots (rows, columns and well pitch, derived from the slot centres; a
product with no regular grid of fused slots is one cell).
"""
function Occupant(p::_ProductWithSlots)
    rows, cols, px, py = _own_grid(p)
    Occupant(p.body,p.interfaces,rows,cols,px,py)
end

"""
    CompatibilityRow(slot, product, holds, clears, verdict, rotations, reasons)

One line of a [`CompatibilityMatrix`](@ref): whether `product` is accepted by `slot`. `holds` is the
declared interface rule and `clears` the geometric rule (`missing` when the geometry is unknown).
`verdict` is `:accepted`, `:accepted_unknown_geometry`, `:fails_geometry` or `:not_held`; `rotations` lists
the slot rotations at which the product is allowed and `reasons` the reasons it is not.
"""
struct CompatibilityRow
    slot::String
    product::String
    holds::Bool
    clears::Union{Bool,Missing}
    verdict::Symbol
    rotations::Vector{Int}
    reasons::Vector{String}
end

"""
    CompatibilityMatrix(owner, rows)

The generated compatibility of the slots of `owner` (a product or configuration) against candidate
products. Printing it gives one table per slot. Use `matrix.rows` for the rows.
"""
struct CompatibilityMatrix
    owner::String
    rows::Vector{CompatibilityRow}
end

_slots_of(p::Union{LabwareProduct,InstrumentProduct}) = p.slots
_slots_of(c::InstrumentConfiguration) = c.instrument.slots

"""
    compatibility_matrix(owner; candidates=all labware and head products, include_unheld=false)

Check every open slot of `owner` (a [`LabwareProduct`](@ref), [`InstrumentProduct`](@ref) or
[`InstrumentConfiguration`](@ref)) against each candidate product, using [`fit`](@ref) at every rotation the
slot allows with the cell-grid anchor at the first cell. Products the slot does not hold are left out
unless `include_unheld` is true; the rest are classified as `:accepted`, `:accepted_unknown_geometry` or
`:fails_geometry` (a product the slot holds that does not clear it).
"""
function compatibility_matrix(owner;candidates = [entries(LabwareProduct);entries(HeadProduct)],include_unheld::Bool=false)
    rows = CompatibilityRow[]
    for slot in _slots_of(owner)
        slot.fused && continue
        for p in candidates
            o = Occupant(p)
            h = holds(slot,o)
            h || include_unheld || continue
            results = [(r,fit(slot,o,Placement(rotation=r))) for r in slot.rotations]
            ok = [(r,f) for (r,f) in results if f.allowed]
            clears = any(((_,f),) -> f.clears === true,results) ? true : any(((_,f),) -> ismissing(f.clears),results) ? missing : false
            verdict = isempty(ok) ? (h ? :fails_geometry : :not_held) :
                all(((_,f),) -> f.clears === true,ok) ? :accepted : :accepted_unknown_geometry
            reasons = isempty(ok) ? unique(reduce(vcat,[f.reasons for (_,f) in results])) : String[]
            rotations = [r for (r,_) in ok]
            push!(rows,CompatibilityRow(slot.name,p.name,h,clears,verdict,rotations,reasons))
        end
    end
    CompatibilityMatrix(owner.name,rows)
end

function Base.show(io::IO,::MIME"text/plain",m::CompatibilityMatrix)
    println(io,"Compatibility of ",m.owner)
    isempty(m.rows) && return print(io,"  (no open slot has a candidate product)")
    for slot in unique(r.slot for r in m.rows)
        println(io)
        println(io,"Slot ",slot)
        for r in filter(r -> r.slot == slot,m.rows)
            print(io,"  ",rpad(r.product,28),rpad(replace(string(r.verdict),'_' => ' '),28))
            r.verdict in (:accepted,:accepted_unknown_geometry) && print(io,"rotations ",join(r.rotations,", "))
            isempty(r.reasons) || print(io,join(r.reasons,"; "))
            println(io)
        end
    end
end
Base.show(io::IO,m::CompatibilityMatrix) = print(io,"CompatibilityMatrix(",m.owner,", ",length(m.rows)," rows)")

"""
    print_compatibility(io=stdout, owner; kwargs...)

Print the [`compatibility_matrix`](@ref) of `owner`.
"""
print_compatibility(io::IO,owner;kwargs...) = show(io,MIME("text/plain"),compatibility_matrix(owner;kwargs...))
print_compatibility(owner;kwargs...) = (print_compatibility(stdout,owner;kwargs...); println())
