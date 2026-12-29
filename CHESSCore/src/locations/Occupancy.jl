"""
    occupancy(x::Labware)

The fraction of the open slots of `x` that is occupied, an exact `Rational`: the cells covered in each
[`CellGrid`](@ref) slot, the occupants in each [`Stack`](@ref) and single-position slot, over the total cells
(see [`occupancy(::AbstractVector{Slot},::AbstractDict)`](@ref)). Fused wells do not count, so a plate has
occupancy `0//1`. A tube in the 32-cell block of a ProFlex gives `1//32`.

`occupancy` is a report. A [`GenericLocation`](@ref) has no capacity limit and no occupancy.
"""
function occupancy(x::Labware)
    taken = Dict{String,Any}()
    for s in slots(x)
        s.fused && continue
        cells, n = _taken(x,s)
        taken[s.name] = s.form isa CellGrid ? cells : n
    end
    occupancy(slots(x),taken)
end

occupancy(::Well) = 1//1
