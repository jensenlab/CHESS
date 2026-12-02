"""
    well_grid(l::Labware; kwargs...) -> CHESSRendering.WellGrid

The well geometry of `l` for drawing: its rows and columns, named after the labware. Keyword arguments are
passed to `CHESSRendering.WellGrid` (pitch, well size and shape, footprint). Until a product records its
dimensions this is the generic SBS-style grid.

Extension point: the implementation lives in `CHESSCoreCHESSRenderingExt`, loaded automatically once
`CHESSRendering` is also `using`'d. `CHESSCore` itself has no `CHESSRendering` dependency.
"""
function well_grid end

"""
    labware_scene(l::Labware; well_heatmap = false, grid = well_grid(l), kwargs...) -> CHESSRendering.Scene

A picture of `l`: its wells in a grid with row letters and column numbers. With `well_heatmap = true` each well
is coloured by its stock quantity in µL (`Empty` wells count as zero) and a colour bar is added. Other keyword
arguments (`labels`, `states`, `halos`, `fills`, `theme`, ...) go to `CHESSRendering.grid_scene`.

Extension point: see [`well_grid`](@ref).
"""
function labware_scene end
