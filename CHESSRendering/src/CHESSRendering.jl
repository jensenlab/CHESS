module CHESSRendering

using Plots, ColorBrewer

include("naming.jl")
include("shapes.jl")
include("grid.jl")
include("heatmap.jl")
include("colors.jl")
include("theme.jl")
include("primitives.jl")
include("layout.jl")
include("scene.jl")
include("colormap.jl")
include("wellgrid.jl")
include("compose.jl")

export letter_code, wellnames, rectangle, circle, square, slas_rectangle,
       plot_grid, plot_grid!, place_shape!, plot_heatmap!, role_palette,
       Theme, LIGHT, DARK, scene_theme, Prim, Box, Disc, Segment, Label, text_width, fit_text, bounds, to_svg,
       Slot, SlotLayout, SBS_FOOTPRINT, SBS_SLOT, find_slot, sbs_slot, grid_slots, ring_slots, pile_slots, auto_slots,
       Entry, Scene, scene, Colormap, ramp, WellGrid, grid_scene, well_xy, well_name, Path,
       translate, arrange, write_svg, scatter_scene

end # module CHESSRendering
