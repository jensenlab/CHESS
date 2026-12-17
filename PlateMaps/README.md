# PlateMaps.jl

[![Documentation (dev)](https://img.shields.io/badge/docs-dev-blue.svg)](https://jensenlab.github.io/CHESS/platemaps/dev/)

`PlateMaps` plans plate layouts. It takes the runs of an experiment, the relationships they need
(a `RunMaps.RunMap`) and a placement strategy, puts the runs on as few plates as possible, places
each kind of run by a chosen method, and records how every layout was made.

## Installation

PlateMaps is a package of the [CHESS](https://github.com/jensenlab/CHESS) repository and is installed with it. Follow the [CHESS installation instructions](https://jensenlab.github.io/CHESS/dev/#Installation), then, in the clone, start Julia with the PlateMaps environment:

```bash
julia --project=PlateMaps
```

## Example

```julia
using PlateMaps, RunMaps

needs = RunMap{Symbol}()
for i in 1:72
    link!(needs, Symbol("s", i), :pos, :positive)
    link!(needs, Symbol("s", i), :neg, :negative)
end

strategy = controls_then_random([:positive, :negative])
plan = plan_plates(needs, strategy; control_copies = 12)

plan.plates     # one PlateMap for each plate
plan.planned    # the RunMap with each link pointing at the copies on its own plate
DataFrame(plan) # one row for each filled well
```

## Documentation

The [documentation](https://jensenlab.github.io/CHESS/platemaps/dev/) includes a Quick Start on
strategies, groups, replicates, surrounding wells and saving a plan.
