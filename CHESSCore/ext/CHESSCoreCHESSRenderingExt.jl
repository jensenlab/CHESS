"""
    CHESSCoreCHESSRenderingExt

Draws a [`CHESSCore.Labware`](@ref) as a `CHESSRendering` scene: a grid of wells with row letters and column
numbers, optionally coloured by each well's stock quantity. Loads only when `CHESSRendering` is also `using`'d;
`CHESSCore`'s base package has no dependency on it.

Downstream packages that decorate a labware picture (`Pourfecto`'s well highlighting, for example) build on
`labware_scene` here rather than redefining it.
"""
module CHESSCoreCHESSRenderingExt

using CHESSCore, CHESSRendering, Unitful

function CHESSCore.well_grid(l::Labware; kwargs...)
    R, C = shape(l)
    return CHESSRendering.WellGrid(R, C; name = name(l), kwargs...)
end

function CHESSCore.labware_scene(l::Labware; well_heatmap::Bool = false, grid = CHESSCore.well_grid(l), kwargs...)
    if well_heatmap
        quants = map(s -> s isa Empty ? 0.0 : Float64(ustrip(uconvert(u"µL", quantity(s)))), stock.(CHESSCore.wells(l)))
        return CHESSRendering.grid_scene(grid; values = quants, bar_title = "Volume (µL)", kwargs...)
    end
    return CHESSRendering.grid_scene(grid; kwargs...)
end

end # module CHESSCoreCHESSRenderingExt
