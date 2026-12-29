```@meta
CurrentModule = CHESSRendering
```

# Quick Start

## A plate heatmap

```julia
using CHESSRendering

g = WellGrid(8, 12; name = "Plate 1")
sc = grid_scene(g; values = rand(8, 12), bar_title = "Signal")
write_svg("plate.svg", sc)
```

A `Scene` is a list of drawing primitives in millimetres. `write_svg` and `to_svg` turn it into SVG.

## Categorical fills, labels and states

```julia
fills = Matrix{Any}(nothing, 8, 12)
fills[2, 3] = "#6baed6"
states = Matrix{Any}(nothing, 8, 12)
states[1, :] .= :inactive
sc = grid_scene(g; fills = fills, states = states, theme = :dark)
```

## A deck

```julia
layout = SlotLayout("Bench", 300, 110,
    [sbs_slot("Source", 75, 55), sbs_slot("Destination", 225, 55)])
sc = scene(layout; entries = [Entry(["Source"], "Plate A"; kind = "WP96")])
```

## Several scenes in one picture

```julia
sc1 = grid_scene(g; values = rand(8, 12))
sc2 = grid_scene(g; values = rand(8, 12))
arrange([sc1, sc2]; columns = 2, title = "Flow")
```

## Consistent role coloring

```julia
colors = role_palette([:positive, :negative, :duplicate])
colors[:positive]  # the same color whenever this role set is passed in, anywhere in CHESS
```

## Row naming

```julia
letter_code.(25:30)  # ["Y", "Z", "AA", "AB", "AC", "AD"]
wellnames(trues(2,3)) # ["A1" "A2" "A3"; "B1" "B2" "B3"]
```
