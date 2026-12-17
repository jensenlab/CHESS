```@meta
CurrentModule = PlateMaps
```

# PlateMaps.jl

`PlateMaps` plans plate layouts. It takes the runs of an experiment, the relationships they need and
a placement strategy, puts the runs on as few plates as possible, places each kind of run by a chosen
method, and records how every layout was made.

The relationships, such as which run needs which controls and which runs are replicates, are written
as a [`RunMaps.RunMap`](https://jensenlab.github.io/CHESS/dev/manual/runmaps/). `RunMaps` records
relationships; `PlateMaps` decides plates and wells.

## How a plan is made

1. The caller writes the **input map**: each run links to its controls, and to its replicates. A
   control appears once.
2. Runs that may not share a plate are given different **groups**.
3. Runs joined by links form a **block**. Blocks are put on the fewest plates. A block is split over
   plates only when that lowers the number of plates.
4. Each plate gets its own copy of every control that its runs link to.
5. Each block takes compact, centered wells, and the **strategy** places its runs within them.
6. The result is a [`PlatePlan`](@ref): the plates, and the **planned map**, whose links point at
   copies on the run's own plate.

## Core types

[`PlacementStrategy`](@ref) says how runs are placed, [`plan_plates`](@ref) makes the plan, and
[`PlateMap`](@ref) records which run is in which well of one plate. With `CHESSCore` loaded,
`wells_from_product` gives the wells of a registered labware product.

## Installation

PlateMaps is a package of the [CHESS](https://github.com/jensenlab/CHESS) repository and is installed with it. Follow the [CHESS installation instructions](https://jensenlab.github.io/CHESS/dev/#Installation), then, in the clone, start Julia with the PlateMaps environment:

```bash
julia --project=PlateMaps
```

and load the package:

```julia
using PlateMaps
```
