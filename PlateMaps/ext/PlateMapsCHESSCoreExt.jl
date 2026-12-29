module PlateMapsCHESSCoreExt

using PlateMaps, CHESSCore

"""
    wells_from_product(product::CHESSCore.LabwareProduct) -> BitMatrix

Derive an active-well `BitMatrix` from the well grid of a labware product -- geometry only (not the
well's contents, capacity or stocks), so a caller with a product registered (e.g. via
`CHESSLibrary`) does not have to hand-build `trues(R,C)`. A product without wells throws an
`ArgumentError`.
"""
function PlateMaps.wells_from_product(product::CHESSCore.LabwareProduct)
    sh = CHESSCore.shape(product)
    prod(sh) == 0 && throw(ArgumentError("labware product $(product.name) has no wells"))
    return trues(sh...)
end

end # module PlateMapsCHESSCoreExt
