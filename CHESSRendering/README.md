# CHESSRendering.jl

[![Documentation (dev)](https://img.shields.io/badge/docs-dev-blue.svg)](https://jensenlab.github.io/CHESS/chessrendering/dev/)

`CHESSRendering` is the shared drawing layer of CHESS. It draws plates, decks and benches as SVG in pure Julia,
with no plotting dependency. It depends on no other CHESS package. Packages with their own plate or labware
type build a `Scene` for it.

## Installation

CHESSRendering is a package of the [CHESS](https://github.com/jensenlab/CHESS) repository and is installed with it. Follow the [CHESS installation instructions](https://jensenlab.github.io/CHESS/dev/#Installation), then, in the clone, start Julia with the CHESSRendering environment:

```bash
julia --project=CHESSRendering
```

## Example

```julia
using CHESSRendering

g = WellGrid(8, 12; name = "Example plate")
write_svg("plate.svg", grid_scene(g; values = rand(8, 12), bar_title = "Signal"))
```

## Documentation

The [documentation](https://jensenlab.github.io/CHESS/chessrendering/dev/) describes slot layouts, scenes,
well grids, themes, and the naming and color functions.

## Works with

`CHESSCore` draws a plate with `labware_scene` when CHESSRendering is loaded. `PlateMaps`, `Pourfecto` and
`CHESSProcessing` build a `Scene` for a plate map, a deck and processed plate data.
