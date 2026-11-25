"""
    CHESSCoreCHESSRenderingExt

Adds the canonical base plot for [`CHESSCore.Labware`](@ref) -- a grid, gridlines, lettered rows, and
a title, built on `CHESSRendering`'s shared primitives -- and an overlay for visualizing each well's
stock quantity. Loads only when both `CHESSRendering` and `Plots` are also `using`'d; `CHESSCore`'s
base package has no hard dependency on either.

Downstream packages with their own `Labware`-decorating needs (e.g. `Pourfecto`'s non-wellplate
marker shapes, well-highlighting) build on `plot(l::Labware)` here rather than redefining it.
"""
module CHESSCoreCHESSRenderingExt

using CHESSCore, CHESSRendering, Plots, Unitful

function Plots.plot(l::Labware; kwargs...)
    R, C = shape(l)
    return CHESSRendering.plot_grid(trues(R,C); title=name(l), kwargs...)
end

function CHESSCore.plot_well_heatmap!(plt, l::Labware; kwargs...)
    stocks = stock.(CHESSCore.wells(l))
    quants = map(s -> s isa Empty ? 0 : ustrip(uconvert(u"µL",quantity(s))), stocks)
    CHESSRendering.plot_heatmap!(plt, quants; kwargs...)
    return plt
end

end # module CHESSCoreCHESSRenderingExt
