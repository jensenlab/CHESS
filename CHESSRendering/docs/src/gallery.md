```@meta
CurrentModule = CHESSRendering
```

# Gallery

Every image on this page is drawn by the code above it when the documentation is built. A [`Scene`](@ref) displays
as SVG in a notebook, in Documenter and in any other environment that renders `image/svg+xml`, and
[`write_svg`](@ref) writes the same picture to a file.

```@example gallery
using CHESSRendering
using CHESSRendering: sample
nothing # hide
```

## Plates

A [`WellGrid`](@ref) describes the geometry of a plate and [`grid_scene`](@ref) draws it. Without further
arguments the plate is an empty SBS plate with row letters and column numbers.

```@example gallery
grid_scene(WellGrid(8, 12; name = "96-well plate"))
```

A plate with 16 rows and 24 columns uses the 384-well pitch and square wells.

```@example gallery
grid_scene(WellGrid(16, 24; name = "384-well plate"))
```

### Values and color maps

`values` colors each well through a color map. The `colormap` argument is the name of a ColorBrewer palette or a
[`Colormap`](@ref) made by [`ramp`](@ref). A color bar with `bar_title` is added under the plate, `clim` fixes the
limits, and `missing` or `NaN` values draw as empty wells.

```@example gallery
g = WellGrid(8, 12; name = "Signal")
vals = Union{Float64,Missing}[exp(-((r - 4.5)^2 + (c - 6.5)^2) / 18) for r in 1:8, c in 1:12]
vals[1, 1] = missing
grid_scene(g; values = vals, bar_title = "Signal")
```

```@example gallery
grid_scene(g; values = vals, colormap = "YlOrRd", clim = (0, 2), bar_title = "Signal", title = "YlOrRd, limits 0 to 2")
```

A diverging palette suits values centered on zero.

```@example gallery
dv = [(c - 6.5) / 5.5 for r in 1:8, c in 1:12]
grid_scene(g; values = dv, colormap = "RdBu", bar_title = "Difference", title = "RdBu")
```

### Fills, labels, states and halos

`fills` colors wells by category with `"#rrggbb"` strings, `labels` writes text in a well when it fits, `states`
hatches inactive wells (`:inactive`) or outlines them in the accent color (`:highlight`), `halos` draws a colored ring
inside the well edge so that a role can be shown without hiding the fill, and `legend` lists `color => text` pairs
beside the plate.

```@example gallery
g = WellGrid(8, 12; name = "Layout")
fills = Matrix{Any}(nothing, 8, 12)
labels = Matrix{Any}(nothing, 8, 12)
states = Matrix{Any}(nothing, 8, 12)
halos = Matrix{Any}(nothing, 8, 12)
fills[1:4, 1:6] .= "#fdb462"
fills[5:8, 7:12] .= "#80b1d3"
for c in 1:12
    labels[1, c] = "S$c"
end
states[:, 1] .= :inactive
states[8, 12] = :highlight
halos[4, 4] = "#d1342f"
halos[5, 9] = "#1b9e77"
grid_scene(g; fills = fills, labels = labels, states = states, halos = halos,
    legend = ["#fdb462" => "Medium A", "#80b1d3" => "Medium B", "#d1342f" => "Positive", "#1b9e77" => "Negative"])
```

### Themes

Every function that draws takes `theme = :light` or `theme = :dark`. The dark theme also adapts color ramps so that
larger values stay brighter on the dark panel.

```@example gallery
grid_scene(g; values = vals, bar_title = "Signal", title = "Dark theme", theme = :dark)
```

### Other body shapes

`body = :round` draws a bottle, tube or tip seen from above, `marks` adds concentric circles for a neck or cap,
`slotted = true` draws the wells of a holder as dashed positions, and `socket` draws a square pocket around each
well.

```@example gallery
bottle = grid_scene(WellGrid(1, 1; name = "Bottle", body = :round, width = 60, well = 40, marks = [26, 18]))
rack = grid_scene(WellGrid(4, 6; name = "Tube rack", pitch = 18, slotted = true, well = 14, socket = (16, 16),
    width = 127.76, height = 85.48))
arrange([bottle, rack]; title = "Round and slotted grids")
```

`pitch`, `well`, `shape`, `width`, `height`, `chamfer`, `bottom_chamfer` and `corner_radius` set the other
dimensions of a plate.

```@example gallery
grid_scene(WellGrid(4, 6; name = "Custom plate", pitch = (14, 18), well = (10, 14), shape = :rect,
    corner_radius = 3, chamfer = 0, bottom_chamfer = 8))
```

## Decks and benches

A [`SlotLayout`](@ref) is a set of named [`Slot`](@ref)s, and [`scene`](@ref) places [`Entry`](@ref) items in them.
Each item is drawn with its name when the name fits and its number otherwise, and a legend lists every item with its
slot, kind and any extra `details`.

```@example gallery
layout = SlotLayout("Bench", 300, 110,
    [sbs_slot("Source", 75, 55), sbs_slot("Destination", 225, 55)]; front = :bottom)
scene(layout; entries = [
    Entry("Source", "Reagent_Plate"; kind = "WP96", details = ["Contents" => "Water"]),
    Entry("Destination", "Assay Plate 1"; kind = "WP384", details = ["Contents" => "Empty"])])
```

An empty layout shows only the positions. `captions = false` leaves out the slot names, and `front` marks the side the
operator stands on.

```@example gallery
scene(layout; captions = false, title = "Empty deck")
```

### Slot builders

[`grid_slots`](@ref), [`ring_slots`](@ref), [`pile_slots`](@ref) and [`auto_slots`](@ref) build the common
arrangements. A slot with a `fixture` is always occupied, and `accepts` limits the kinds of item a slot takes.

```@example gallery
tubes = grid_slots(2, 4; x0 = 20, y0 = 20, dx = 20, dy = 20, w = 16, h = 16, shape = :circle)
carousel = ring_slots(8; cx = 60, cy = 60, radius = 40, w = 22, h = 22, shape = :circle)
rack_layout = SlotLayout("Tube rack", 160, 50, tubes)
ring_layout = SlotLayout("Carousel", 120, 120, carousel)
pile_layout = SlotLayout("Stacker", 50, 100, pile_slots(4; x = 25, y = 82, dy = -22, w = 40, h = 18))
mixed_layout = SlotLayout("Fixture and accepts", 160, 50,
    [Slot("Plates", 40, 25, 60, 36; accepts = ["WP96"]), Slot("Waste", 115, 25, 50, 36; fixture = "Waste")])
arrange([scene(rack_layout; entries = [Entry("A1", "Tube 1"), Entry("B3", "Tube 2")]),
         scene(ring_layout; entries = [Entry("1", "Sample 1"), Entry("4", "Sample 2")]),
         scene(pile_layout; entries = [Entry("1", "Plate 1"; kind = "WP96"), Entry("2", "Plate 2"; kind = "WP96")]),
         scene(mixed_layout; entries = [Entry("Plates", "Plate"; kind = "WP96")])];
    columns = 2, title = "Slot builders")
```

`auto_slots` places items of known sizes left to right and wraps them onto new rows, which suits a bench that has no
fixed positions.

```@example gallery
slots, w, h = auto_slots([(127.76, 85.48), (40, 40), (40, 40), (60, 60), (127.76, 85.48)]; maxwidth = 280,
    names = ["Plate", "Tube A", "Tube B", "Bottle", "Plate 2"])
scene(SlotLayout("Auto-arranged bench", w, h, slots);
    entries = [Entry("Plate", "Plate"), Entry("Bottle", "Media")])
```

### Nested slots

A slot can hold `inner` slots with coordinates relative to its center, and entries address them with a path from the
outermost slot inward.

```@example gallery
wells = grid_slots(2, 3; x0 = -20, y0 = -8, dx = 20, dy = 16, w = 14, h = 12)
nested = SlotLayout("Nested", 200, 80, [Slot("Rack", 100, 40, 150, 60; inner = wells, pad = 0.0)])
scene(nested; entries = [Entry(["Rack", "A1"], "Sample 1"), Entry(["Rack", "B3"], "Sample 2")])
```

## Combining scenes

[`arrange`](@ref) places scenes in a grid of `columns` columns with a `gap` and an overall `title`.

```@example gallery
a = grid_scene(WellGrid(8, 12; name = "Before"); values = [c / 12 for r in 1:8, c in 1:12])
b = grid_scene(WellGrid(8, 12; name = "After"); values = [r / 8 for r in 1:8, c in 1:12], colormap = "Greens")
arrange([a, b]; columns = 2, gap = 10, title = "Two plates")
```

## Category scatter

[`scatter_scene`](@ref) plots `y` against a category index, with one color per point.

```@example gallery
cats = ["Control", "Low", "High"]
x = repeat(1:3, inner = 5)
y = [1.0, 1.1, 0.9, 1.2, 1.0, 2.1, 2.4, 1.9, 2.2, 2.0, 3.8, 4.1, 3.5, 4.0, 3.9]
palette = role_palette(cats)
scatter_scene(cats, x, y; colors = [palette[cats[i]] for i in x], ytitle = "Growth", title = "Growth by dose")
```

## Colors and names

[`role_palette`](@ref) gives each key a fixed color, and [`ramp`](@ref) with [`Colormap`](@ref) gives the color
ramps that the plate heatmaps use. The two built-in themes are `LIGHT` and `DARK`.

```@example gallery
roles = [:positive, :negative, :duplicate, :blank]
pal = role_palette(roles)
cm = ramp("YlGnBu"; n = 9)
fills = Matrix{Any}(nothing, 4, 12)
for (i, r) in enumerate(roles), c in 1:12
    fills[i, c] = i == 1 ? sample(cm, (c - 1) / 11) : pal[r]
end
grid_scene(WellGrid(4, 12; name = "Role colors and a ramp"); fills = fills,
    legend = [pal[r] => string(r) for r in roles])
```

```@example gallery
(letter_code.([1, 26, 27, 52, 53]), display_name("TubeRack50ML_WellNames_0001"))
```

## Files

`write_svg(path, scene)` writes any scene to an SVG file, and `to_svg(scene)` returns the SVG text.

## Used by

The packages that draw labware, plate maps and processed plate data build their pictures with `CHESSRendering`.
