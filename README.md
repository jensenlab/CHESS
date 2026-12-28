# CHESS.jl

[![Documentation (dev)](https://img.shields.io/badge/docs-dev-blue.svg)](https://jensenlab.github.io/CHESS/dev)
[![CI](https://github.com/jensenlab/CHESS/actions/workflows/CI.yml/badge.svg)](https://github.com/jensenlab/CHESS/actions/workflows/CI.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

CHESS.jl is a data framework for recording, reconstructing, and planning the operations of a
laboratory -- automated or otherwise. Rather than storing the *state* of a lab (what's where,
what's in it, how full it is) at each point in time, CHESS records the *operations* that produced
that state -- movements, environmental changes, transfers, and reads -- as a permanent, append-only
ledger, and reconstructs any state on demand by simulating that history. The design is directly
inspired by how chess games are recorded: not as a sequence of board positions, but as a sequence
of moves, replayed by an engine that knows the rules.

This repository is organized into a few functional categories of packages:

### CHESS

The core engine: recording, reconstructing, and looking up lab state.

| Package | Description | Docs |
|---|---|---|
| [`CHESSCore`](CHESSCore) | The "lab engine": `Location`/`Stock`/`Attribute`/`Read` types and the pure, in-memory operations that act on them (`move_into!`, `transfer!`, `set_attribute!`, `record_read!`). | [dev](https://jensenlab.github.io/CHESS/chesscore/dev/) |
| [`CHESSDatabase`](CHESSDatabase) | An append-only SQLite-backed history of every operation, plus the reconstruction algorithms that replay it into `CHESSCore` objects on demand. | [dev](https://jensenlab.github.io/CHESS/chessdatabase/dev/) |
| [`CHESSLibrary`](CHESSLibrary) | A starter set of registered lab constants (reagents, organisms, labware, instrument and head products, standard stock recipes) built on `CHESSCore`'s registry -- a template for defining your own lab's constants. | [dev](https://jensenlab.github.io/CHESS/chesslibrary/dev/) |
| `CHESS` | The umbrella package: `@reexport`s `CHESSCore`, `CHESSDatabase`, `CHESSLibrary`, `CHESSRendering`, `CHESSParsers`, `CHESSExperiments`, `CHESSProcessing` and `CHESSProtocols`, plus `Unitful`. Schedulers (`Pourfecto`), `PlateMaps`, `RunMaps` and `CHESSAuthoring` are loaded separately. | [dev](https://jensenlab.github.io/CHESS/dev) |
| [`CHESSExperiments`](CHESSExperiments) | The experimental-design layer: `Experiment`/`Factor`/design-matrix types, parsing a design into populated well conditions, and blocking -- independent of `RunMaps`/`PlateMaps`, with `schedule_layout` onto them provided by a package extension. | [dev](https://jensenlab.github.io/CHESS/chessexperiments/dev/) |

### Schedulers

Packages that plan and schedule lab operations against the CHESS engine's data model.

| Package | Description | Docs |
|---|---|---|
| [`Pourfecto`](Pourfecto) | Plans and schedules automated liquid-handling workflows -- turns source stocks, target compositions, labware, and instrument configurations into an executable protocol. See [`Pourfecto/README.md`](Pourfecto/README.md) for its own install/quickstart notes (it has extra solver-license setup CHESS itself doesn't need). | [dev](https://jensenlab.github.io/CHESS/pourfecto/dev/) |
| [`RunMaps`](RunMaps) | Represents run-graphs -- linked runs, controls and duplicates, with a JSON round-trip -- pairs naturally with `PlateMaps` for the plate-layout side. | [dev](https://jensenlab.github.io/CHESS/runmaps/dev/) |
| [`PlateMaps`](PlateMaps) | Schedules physical plate layouts (which node occupies which well, across one or more plates) from an edge-linked relationship structure -- pairs naturally with `RunMaps` for the run/control side. | [dev](https://jensenlab.github.io/CHESS/platemaps/dev/) |

### Data Processing

Packages for processing and analyzing data recorded through CHESS (e.g. reads and measurements).

| Package | Description | Docs |
|---|---|---|
| [`CHESSParsers`](CHESSParsers) | Parses instrument-exported data files (starting with BioTek plate readers/incubators: Epoch2, Synergy, Cytation, BioSpa, Take3 Trio) into a `DataFrame`, `CHESSCore.Read`s, or JSON, through a generic, pluggable per-instrument-format interface. | [dev](https://jensenlab.github.io/CHESS/chessparsers/dev/) |
| [`CHESSProcessing`](CHESSProcessing) | A standard library of composable `Experiment`-processing operations -- `resolve`/`aggregate`/`normalize`/`correct`/`flag`/`merge` -- each appending a `ProcessingRecord` to the experiment's append-only processing log for provenance, so any subset or order can be composed rather than following a fixed pipeline. | [dev](https://jensenlab.github.io/CHESS/chessprocessing/dev/) |

### Visualization

Shared plotting utilities consumed by packages across the other categories.

| Package | Description | Docs |
|---|---|---|
| [`CHESSRendering`](CHESSRendering) | Shared grid/plate plotting primitives -- gridlines, lettered rows, shape markers, heatmap overlays, and role-based coloring -- used by `CHESSCore`, `PlateMaps`, `Pourfecto`, and `CHESSProcessing`. | [dev](https://jensenlab.github.io/CHESS/chessrendering/dev/) |

## Installation

CHESS requires **Julia 1.12 or later**. The repository is a Julia workspace, a feature of the
package manager that was introduced in 1.12, and its packages find each other through local paths.
None of the packages is published to a registry. CHESS must therefore be used from a local clone.
Adding it to another project from its URL does not work, because the package manager does not carry
the local paths of a workspace over to a project that depends on it.

Clone the repository and instantiate its environment:

```bash
git clone https://github.com/jensenlab/CHESS
cd CHESS
julia --project=. -e 'using Pkg; Pkg.instantiate()'
```

Instantiating installs every package in the workspace from its local path, together with their
dependencies. To start a session, run `julia --project=.` in the clone. To work with a package
other than CHESS, such as Pourfecto, set `--project` to the directory of that package instead.

## Quick Start

```julia
using CHESS

room = build_location("Main Room")
plate = build_location(loc"WP96", "Plate 1")
move_into!(room, plate)

set_attribute!(room, attr"Temperature"(25u"°C"))
deposit!(plate["A1"], 100u"µL" * rgt"water")

environment(plate["A1"])[:Temperature] # inherited from room -> plate -> well
```

## Documentation

Each package has its own documentation site, and the
**[CHESS home page](https://jensenlab.github.io/CHESS/dev/)** links to all of them. It also holds the Quick Start and the Tutorial. The core
concepts of CHESS start with [Locations](https://jensenlab.github.io/CHESS/chesscore/dev/manual/core-concepts/) in the CHESSCore manual.

## License

CHESS is licensed under the [MIT License](LICENSE).
