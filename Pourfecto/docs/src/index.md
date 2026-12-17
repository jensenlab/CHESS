# Pourfecto.jl

```@meta
CurrentModule = PourfectoCore
```

[Pourfecto.jl](https://github.com/jensenlab/CHESS) is a julia package for generating automated liquid-handling workflows by turning experimental goals into executable liquid-handling protocols. It separates protocol design into two stages: planning, which determines how available reagents should be combined to produce the desired target solutions, and scheduling, which decides how those transfers should be carried out on specific liquid-handling instruments. Pourfecto accounts for reagent availability, stock quantities, target compositions, labware constraints, instrument capabilities, deck space, and allowable transfer volumes to produce optimized workflows.

Pourfecto builds directly on [CHESSCore](@extref CHESSCore :doc:`index`)'s reagent, stock, and labware/location model — see the [CHESSCore documentation](@extref CHESSCore :doc:`index`) for the underlying data model this package plans and schedules over.

!!! note "Prerequisite reading"
    Pourfecto's manual assumes familiarity with CHESSCore's
    [Locations](@extref CHESSCore :doc:`manual/core-concepts`),
    [Movement & Occupancy](@extref CHESSCore :doc:`manual/movement`),
    [Reagents & Species](@extref CHESSCore :doc:`manual/reagents-species`), and
    [Stocks](@extref CHESSCore :doc:`manual/stocks`) chapters. The ledger/database
    chapters (Committing & Uploading, The Ledger, Caching & Repair, and so on) aren't needed to use
    Pourfecto.

## Installation

Pourfecto is a package of the [CHESS](https://github.com/jensenlab/CHESS) repository. Follow the
[CHESS installation instructions](@extref CHESS `Installation`) to clone it. The examples on this site also
use packages that the `Pourfecto` environment does not load, such as `DataFrames`, `SCIP` and `CHESSCore`. Set
up an environment that has them by starting Julia in the clone:

```bash
julia --project=@pourfecto
```

and running, once:

```julia
using Pkg
Pkg.develop([PackageSpec(path = p) for p in ["CHESSCore", "CHESSRendering", "PourfectoCore", "PourfectoLibrary", "Pourfecto"]])
Pkg.add(["DataFrames", "SCIP", "Unitful", "CSV"])
```

`@pourfecto` is a named environment that later sessions open with the same command. Add `HiGHS` or `Gurobi` to
it to use those solvers. Load the package with:

```julia
using Pourfecto
```

`Pourfecto` loads and re-exports two packages. `PourfectoCore` holds the algorithms, and `PourfectoLibrary` holds
the liquid-handler heads, instruments, decks, labware entries and default configurations. A lab with its own
library data can load `PourfectoCore` alone.

!!! note 
    By default, Pourfecto's planning and scheduling algorithms use [Gurobi](https://www.gurobi.com) (licenses are free for academic users as of the time of writing), but a Gurobi license isn't required — any JuMP-compatible optimizer can be used instead via the `optimizer` keyword. See [Choosing a solver](@ref pourfecto_choosing_a_solver) for the free alternatives Pourfecto is tested against and their tradeoffs.

