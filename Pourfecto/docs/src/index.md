# Pourfecto.jl

```@meta
CurrentModule = PourfectoCore
```

[Pourfecto.jl](https://github.com/jensenlab/Pourfecto) is a julia package for generating automated liquid-handling workflows by turning experimental goals into executable liquid-handling protocols. It separates protocol design into two stages: planning, which determines how available reagents should be combined to produce the desired target solutions, and scheduling, which decides how those transfers should be carried out on specific liquid-handling instruments. Pourfecto accounts for reagent availability, stock quantities, target compositions, labware constraints, instrument capabilities, deck space, and allowable transfer volumes to produce optimized workflows.

Pourfecto builds directly on [CHESSCore](https://jensenlab.github.io/CHESS/dev/)'s reagent, stock, and labware/location model — see the [CHESS documentation](https://jensenlab.github.io/CHESS/dev/) for the underlying data model this package plans and schedules over.

!!! note "Prerequisite reading"
    Pourfecto's manual assumes familiarity with CHESSCore's
    [Locations](https://jensenlab.github.io/CHESS/dev/manual/core-concepts/),
    [Movement & Occupancy](https://jensenlab.github.io/CHESS/dev/manual/movement/),
    [Reagents & Species](https://jensenlab.github.io/CHESS/dev/manual/reagents-species/), and
    [Stocks](https://jensenlab.github.io/CHESS/dev/manual/stocks/) chapters. The ledger/database
    chapters (Committing & Uploading, The Ledger, Caching & Repair, and so on) aren't needed to use
    Pourfecto.

## Installation

Pourfecto is a package of the [CHESS](https://github.com/jensenlab/CHESS) repository and is installed with it. Follow the [CHESS installation instructions](https://jensenlab.github.io/CHESS/dev/#Installation), then, in the clone, start Julia with the Pourfecto environment:

```bash
julia --project=Pourfecto
```

and load the package:

```julia
using Pourfecto
```

`Pourfecto` loads and re-exports two packages. `PourfectoCore` holds the algorithms, and `PourfectoLibrary` holds
the liquid-handler heads, instruments, decks, labware entries and default configurations. A lab with its own
library data can load `PourfectoCore` alone.

!!! note 
    By default, Pourfecto's planning and scheduling algorithms use [Gurobi](https://www.gurobi.com) (licenses are free for academic users as of the time of writing), but a Gurobi license isn't required — any JuMP-compatible optimizer can be used instead via the `optimizer` keyword. See [Choosing a solver](@ref pourfecto_choosing_a_solver) for the free alternatives Pourfecto is tested against and their tradeoffs.

