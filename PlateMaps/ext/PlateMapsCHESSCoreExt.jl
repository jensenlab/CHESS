module PlateMapsCHESSCoreExt

using PlateMaps, CHESSCore

"""
    wells_from_product(product::CHESSCore.LabwareProduct) -> BitMatrix

Derive an active-well `BitMatrix` from the well grid of a labware product -- geometry only (not the
well's contents, capacity or stocks), so a caller with a product registered (e.g. via
`CHESSLabConstants`) does not have to hand-build `trues(R,C)`. A product without wells throws an
`ArgumentError`.
"""
function PlateMaps.wells_from_product(product::CHESSCore.LabwareProduct)
    sh = CHESSCore.shape(product)
    prod(sh) == 0 && throw(ArgumentError("labware product $(product.name) has no wells"))
    return trues(sh...)
end

"""
    schedule_platemap(product::CHESSCore.LabwareProduct, edges, fixed_nodes; kwargs...) -> Vector{PlateMap}

Schedule directly on a labware product, deriving `wells` via [`wells_from_product`](@ref) instead of
requiring the caller to hand-build a `BitMatrix`.
Equivalent to `schedule_platemap(wells_from_product(product), edges, fixed_nodes; kwargs...)`.
`edges`/`fixed_nodes` are left untyped, same as the core method, so this composes with the `RunMaps`
extension automatically when both are loaded: `schedule_platemap(product, rm::RunMap, placeable_roles;
kwargs...)` dispatches here for `wells`-derivation, then the inner call re-dispatches to
`PlateMapsRunMapsExt`'s more specific `(::BitMatrix, ::RunMap, placeable_roles)` method. Inherits the core
method's multi-plate behavior for free: returns one `PlateMap` per plate needed (never a bare `PlateMap`).
"""
function PlateMaps.schedule_platemap(product::CHESSCore.LabwareProduct,edges,fixed_nodes;kwargs...)
    return PlateMaps.schedule_platemap(PlateMaps.wells_from_product(product),edges,fixed_nodes;kwargs...)
end

end # module PlateMapsCHESSCoreExt
