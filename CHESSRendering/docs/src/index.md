```@meta
CurrentModule = CHESSRendering
```

# CHESSRendering.jl

`CHESSRendering` is the shared drawing layer of CHESS. It draws plates, decks and benches as SVG, in pure Julia
with no plotting dependency. The packages that draw labware, plate maps and processed plate data share it.

`CHESSRendering` is a leaf package with no dependencies on other CHESS packages and no knowledge of
`CHESSCore.Labware`, `PlateMaps.PlateMap` or any other domain type. Each package with its own type builds a
[`Scene`](@ref) for it, in a package extension or a source file, and every package can depend on `CHESSRendering`
without a circular dependency.

## Layers

1. **Primitives.** A scene is a list of [`Box`](@ref), [`Disc`](@ref), [`Segment`](@ref), [`Label`](@ref) and
   [`Path`](@ref) primitives in millimetres. [`to_svg`](@ref) is the only code that writes SVG.
2. **Layouts and decks.** A [`SlotLayout`](@ref) is a set of named slots. [`scene`](@ref) places
   [`Entry`](@ref) items in the slots and adds a legend that lists every item.
3. **Wells.** A [`WellGrid`](@ref) gives the geometry of a plate, and [`grid_scene`](@ref) draws values, fills,
   labels, states and halos on it.
4. **Composition.** [`arrange`](@ref) combines scenes, [`scatter_scene`](@ref) draws a category scatter, and
   [`write_svg`](@ref) writes a file. Themes (`:light` and `:dark`) apply to all of them.

[`letter_code`](@ref) and [`wellnames`](@ref) name rows in bijective base 26, and
[`role_palette`](@ref) maps roles to consistent colors.

The [Quick Start](@ref) shows each of these, and the [Gallery](@ref) shows the pictures they draw.

## Installation

CHESSRendering is a package of the [CHESS](https://github.com/jensenlab/CHESS) repository and is installed with it. Follow the [CHESS installation instructions](@extref CHESS `Installation`), then, in the clone, start Julia with the CHESSRendering environment:

```bash
julia --project=CHESSRendering
```

and load the package:

```julia
using CHESSRendering
```
