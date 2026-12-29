# CHESS

```@meta
DocTestSetup = :(using CHESS)
```

Autonomous laboratories combine AI that selects experiments with robots that execute the experiments. Digital infrastructure is necessary for AI to interact with physical laboratories. Here, we introduce CHESS, a data framework for recording, reconstructing, and planning laboratory operations in autonomous laboratories.

In order to plan feasible experiments, planning software needs to know the state of the lab (e.g. what reagents are available and in what quantities, which instruments can be used, and what current data exist) so the experiments can be carried out in the real world. CHESS does not *directly* store the state of a lab at each point in time. Instead, it records the operations that produced that state: movements, environmental changes, transfers, and reads. These go into a permanent, append-only
[ledger](@extref CHESSDatabase :doc:`manual/ledger`), and any state is reconstructed by replaying the ledger. The design is inspired by how games of chess are recorded in databases: as a sequence of moves, replayed by a simulation engine. Thus, CHESS combines a database of laboratory actions with a simulation of the lab.

In CHESS, every action that happens in the lab is recorded, meaning that experiments can be traced from start to finish. CHESS can reconstruct the state of the lab at any time, including the contents of labware, their environments, and every measurement taken. The ability to reconstruct experiments by simulation means that any data from an experiment can be computed for secondary analysis. For example, if it is later found that a reagent bottle is contaminated, one could follow the chain of each individual liquid transfer made out of that bottle and subsequent intermediates to determine which experiments were affected.

The [Jensen Lab](http://www.jensenlab.net) at the University of Michigan invented CHESS to power its self-driving lab for microbiology. This repository shares tools that address data challenges for high-throughput biological experiments.

## Packages

CHESS is a family of Julia packages that provide tools for different stages of experimental workflows. The `CHESS` package loads the core libraries together, and the other packages are loaded separately:

```@raw html
<svg class="chess-tiers" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 590" role="img" aria-labelledby="t d">
<title id="t">CHESS packages in conceptual tiers</title>
<desc id="d">The CHESS package contains six tiers: foundation, lab knowledge, recording and processing data, designing experiments, planning and scheduling, and instructing. The left column is the main line: CHESSCore, CHESSLibrary, CHESSDatabase, CHESSExperiments, Pourfecto, CHESSProtocols.</desc>
<defs><marker id="a" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto"><path d="M2 1L8 5L2 9" fill="none" stroke="#878787" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></marker></defs>
<style>.chess-tiers{max-width:680px;width:100%;height:auto}.chess-tiers text{font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;fill:#2C2C2C}.h{font-size:14px;font-weight:500}.s{font-size:12px}.chess-tiers .pk:hover rect{stroke-width:2}.chess-tiers .pk{cursor:pointer}</style>
<rect x="8" y="8" width="664" height="570" rx="20" fill="#EFEFEF" stroke="#5E5E5E" stroke-width="0.5"/>
<text x="28" y="34" dominant-baseline="central" style="font-size:24px;font-weight:500">CHESS</text>
<line x1="222" y1="122" x2="222" y2="138" stroke="#878787" stroke-width="1.5" marker-end="url(#a)"/>
<line x1="222" y1="202" x2="222" y2="218" stroke="#878787" stroke-width="1.5" marker-end="url(#a)"/>
<line x1="222" y1="282" x2="222" y2="298" stroke="#878787" stroke-width="1.5" marker-end="url(#a)"/>
<line x1="222" y1="362" x2="222" y2="378" stroke="#878787" stroke-width="1.5" marker-end="url(#a)"/>
<line x1="222" y1="442" x2="222" y2="458" stroke="#878787" stroke-width="1.5" marker-end="url(#a)"/>
<text class="h" x="28" y="90" dominant-baseline="central">Foundation</text>
<a href="../chesscore/dev/" class="pk">
<rect x="140" y="60" width="164" height="62" rx="8" fill="#EEEDFE" stroke="#534AB7" stroke-width="0.5"/>
<text class="h" x="222" y="78" text-anchor="middle" dominant-baseline="central" style="fill:#3C3489">CHESSCore</text>
<text class="s" x="222" y="97" text-anchor="middle" dominant-baseline="central" style="fill:#534AB7">Model and simulate</text>
<text class="s" x="222" y="111" text-anchor="middle" dominant-baseline="central" style="fill:#534AB7">laboratories</text>
</a>
<a href="../chessrendering/dev/" class="pk">
<rect x="318" y="60" width="164" height="62" rx="8" fill="#EEEDFE" stroke="#534AB7" stroke-width="0.5"/>
<text class="h" x="400" y="78" text-anchor="middle" dominant-baseline="central" style="fill:#3C3489">CHESSRendering</text>
<text class="s" x="400" y="97" text-anchor="middle" dominant-baseline="central" style="fill:#534AB7">Visualize</text>
<text class="s" x="400" y="111" text-anchor="middle" dominant-baseline="central" style="fill:#534AB7">laboratories</text>
</a>
<text class="h" x="28" y="170" dominant-baseline="central">Lab knowledge</text>
<a href="../chesslibrary/dev/" class="pk">
<rect x="140" y="140" width="164" height="62" rx="8" fill="#E1F5EE" stroke="#0F6E56" stroke-width="0.5"/>
<text class="h" x="222" y="158" text-anchor="middle" dominant-baseline="central" style="fill:#085041">CHESSLibrary</text>
<text class="s" x="222" y="177" text-anchor="middle" dominant-baseline="central" style="fill:#0F6E56">Populate</text>
<text class="s" x="222" y="191" text-anchor="middle" dominant-baseline="central" style="fill:#0F6E56">laboratories</text>
</a>
<a href="../chessauthoring/dev/" class="pk">
<rect x="318" y="140" width="164" height="62" rx="8" fill="#E1F5EE" stroke="#0F6E56" stroke-width="0.5"/>
<text class="h" x="400" y="158" text-anchor="middle" dominant-baseline="central" style="fill:#085041">CHESSAuthoring</text>
<text class="s" x="400" y="177" text-anchor="middle" dominant-baseline="central" style="fill:#0F6E56">Draft external</text>
<text class="s" x="400" y="191" text-anchor="middle" dominant-baseline="central" style="fill:#0F6E56">libraries</text>
</a>
<text class="h" x="28" y="242" dominant-baseline="central">Recording and</text><text class="h" x="28" y="261" dominant-baseline="central">processing data</text>
<a href="../chessdatabase/dev/" class="pk">
<rect x="140" y="220" width="164" height="62" rx="8" fill="#FAEEDA" stroke="#854F0B" stroke-width="0.5"/>
<text class="h" x="222" y="238" text-anchor="middle" dominant-baseline="central" style="fill:#633806">CHESSDatabase</text>
<text class="s" x="222" y="257" text-anchor="middle" dominant-baseline="central" style="fill:#854F0B">Record and replay</text>
<text class="s" x="222" y="271" text-anchor="middle" dominant-baseline="central" style="fill:#854F0B">laboratories</text>
</a>
<a href="../chessparsers/dev/" class="pk">
<rect x="318" y="220" width="164" height="62" rx="8" fill="#FAEEDA" stroke="#854F0B" stroke-width="0.5"/>
<text class="h" x="400" y="238" text-anchor="middle" dominant-baseline="central" style="fill:#633806">CHESSParsers</text>
<text class="s" x="400" y="257" text-anchor="middle" dominant-baseline="central" style="fill:#854F0B">Parse instrument</text>
<text class="s" x="400" y="271" text-anchor="middle" dominant-baseline="central" style="fill:#854F0B">files</text>
</a>
<a href="../chessprocessing/dev/" class="pk">
<rect x="496" y="220" width="160" height="62" rx="8" fill="#FAEEDA" stroke="#854F0B" stroke-width="0.5"/>
<text class="h" x="576" y="238" text-anchor="middle" dominant-baseline="central" style="fill:#633806">CHESSProcessing</text>
<text class="s" x="576" y="257" text-anchor="middle" dominant-baseline="central" style="fill:#854F0B">Process experiment</text>
<text class="s" x="576" y="271" text-anchor="middle" dominant-baseline="central" style="fill:#854F0B">data</text>
</a>
<text class="h" x="28" y="322" dominant-baseline="central">Designing</text><text class="h" x="28" y="341" dominant-baseline="central">experiments</text>
<a href="../chessexperiments/dev/" class="pk">
<rect x="140" y="300" width="164" height="62" rx="8" fill="#FBEAF0" stroke="#993556" stroke-width="0.5"/>
<text class="h" x="222" y="318" text-anchor="middle" dominant-baseline="central" style="fill:#72243E">CHESSExperiments</text>
<text class="s" x="222" y="337" text-anchor="middle" dominant-baseline="central" style="fill:#993556">Design</text>
<text class="s" x="222" y="351" text-anchor="middle" dominant-baseline="central" style="fill:#993556">experiments</text>
</a>
<a href="../runmaps/dev/" class="pk">
<rect x="318" y="300" width="164" height="62" rx="8" fill="#FBEAF0" stroke="#993556" stroke-width="0.5"/>
<text class="h" x="400" y="318" text-anchor="middle" dominant-baseline="central" style="fill:#72243E">RunMaps</text>
<text class="s" x="400" y="337" text-anchor="middle" dominant-baseline="central" style="fill:#993556">Link runs</text>
<text class="s" x="400" y="351" text-anchor="middle" dominant-baseline="central" style="fill:#993556">and controls</text>
</a>
<text class="h" x="28" y="402" dominant-baseline="central">Planning and</text><text class="h" x="28" y="421" dominant-baseline="central">scheduling</text>
<a href="../pourfecto/dev/" class="pk">
<rect x="140" y="380" width="164" height="62" rx="8" fill="#FAECE7" stroke="#993C1D" stroke-width="0.5"/>
<text class="h" x="222" y="398" text-anchor="middle" dominant-baseline="central" style="fill:#712B13">Pourfecto</text>
<text class="s" x="222" y="417" text-anchor="middle" dominant-baseline="central" style="fill:#993C1D">Schedule liquid</text>
<text class="s" x="222" y="431" text-anchor="middle" dominant-baseline="central" style="fill:#993C1D">transfers</text>
</a>
<a href="../platemaps/dev/" class="pk">
<rect x="318" y="380" width="164" height="62" rx="8" fill="#FAECE7" stroke="#993C1D" stroke-width="0.5"/>
<text class="h" x="400" y="398" text-anchor="middle" dominant-baseline="central" style="fill:#712B13">PlateMaps</text>
<text class="s" x="400" y="417" text-anchor="middle" dominant-baseline="central" style="fill:#993C1D">Plan plate</text>
<text class="s" x="400" y="431" text-anchor="middle" dominant-baseline="central" style="fill:#993C1D">layouts</text>
</a>
<text class="h" x="28" y="490" dominant-baseline="central">Instructing</text>
<a href="../chessprotocols/dev/" class="pk">
<rect x="140" y="460" width="164" height="62" rx="8" fill="#E6F1FB" stroke="#185FA5" stroke-width="0.5"/>
<text class="h" x="222" y="478" text-anchor="middle" dominant-baseline="central" style="fill:#0C447C">CHESSProtocols</text>
<text class="s" x="222" y="497" text-anchor="middle" dominant-baseline="central" style="fill:#185FA5">Instruct technicians</text>
<text class="s" x="222" y="511" text-anchor="middle" dominant-baseline="central" style="fill:#185FA5">and instruments</text>
</a>
</svg>
```

| Tier | Package | Contents |
|---|---|---|
| Foundation | [`CHESSCore`](@extref CHESSCore :doc:`index`) | The `Location`, `Stock`, `Attribute`, and `Read` types and the in-memory operations on them |
| | [`CHESSRendering`](@extref CHESSRendering :doc:`index`) | Plate and grid plotting |
| Lab knowledge | [`CHESSLibrary`](@extref CHESSLibrary :doc:`index`) | A starter set of registered reagents, organisms, labware, instruments, and stock recipes |
| | [`CHESSAuthoring`](@extref CHESSAuthoring :doc:`index`) | Tools for drafting library entries |
| Recording and processing data | [`CHESSDatabase`](@extref CHESSDatabase :doc:`index`) | An append-only SQLite history of every operation, and the reconstruction of state from it |
| | [`CHESSParsers`](@extref CHESSParsers :doc:`index`) | Parsers for instrument export files |
| | [`CHESSProcessing`](@extref CHESSProcessing :doc:`index`) | Composable processing operations on recorded experiment data |
| Designing experiments | [`CHESSExperiments`](@extref CHESSExperiments :doc:`index`) | Experimental designs: factors, design matrices, and blocking |
| | [`RunMaps`](@extref RunMaps :doc:`index`) | Linked runs, controls, and duplicates |
| Planning and scheduling | [`Pourfecto`](@extref Pourfecto :doc:`index`) | Planning and scheduling of automated liquid-handling workflows, with `PourfectoCore` and `PourfectoLibrary` |
| | [`PlateMaps`](@extref PlateMaps :doc:`index`) | Physical plate layouts |
| Instructing | [`CHESSProtocols`](@extref CHESSProtocols :doc:`index`) | Protocol files, step types, and validation |

The figure serves as a reading guide but does not illustrate the exact software dependencies. A few packages
depend on a package from a later tier. `CHESSDatabase` uses `CHESSExperiments`, `CHESSProcessing` uses
`CHESSExperiments`, `PlateMaps`, and `RunMaps`, and `Pourfecto` depends on `CHESSProtocols`, so installing
`Pourfecto` also installs `CHESSProtocols`. Some packages also add features when another package is loaded
alongside them. For example, `CHESSParsers` can record its reads as `CHESSCore` reads when both are loaded.
Each package works without its optional partners.

Loading `CHESS` loads `CHESSCore`, `CHESSDatabase`, `CHESSLibrary`, `CHESSRendering`, `CHESSParsers`,
`CHESSExperiments`, `CHESSProcessing`, `CHESSProtocols`, and `Unitful`. `CHESSAuthoring`, `RunMaps`, `PlateMaps`,
and `Pourfecto` (with `PourfectoCore` and `PourfectoLibrary`) are not part of `CHESS` and are loaded with their own
`using`. `CHESSProcessing` depends on `RunMaps` and `PlateMaps`, so `using CHESS` loads them, but it does not export
their names. Schedulers such as `Pourfecto` are add-ons: they load on top of `CHESS`, in the way solvers load on top
of JuMP.

## Installation

CHESS requires **Julia 1.12.4 or later**. Its packages are registered in the Jensen Lab registry, which
is added once to a Julia installation, next to the General registry:

```julia
using Pkg
Pkg.Registry.add("General")
Pkg.Registry.add(RegistrySpec(url = "https://github.com/jensenlab/JensenLabRegistry"))
Pkg.add("CHESS")
```

In the package REPL (press `]`), the same steps are:

```
pkg> registry add General
pkg> registry add https://github.com/jensenlab/JensenLabRegistry
pkg> add CHESS
```

`registry add General` changes nothing when General is installed. It is needed on a Julia
installation that has never installed a package, because adding another registry first leaves out
General. The first `Pkg.add` downloads and precompiles the dependencies, which takes a few minutes.

`using CHESS` loads `CHESSCore`, `CHESSDatabase`, `CHESSLibrary`, `CHESSRendering`, `CHESSParsers`,
`CHESSExperiments`, `CHESSProcessing`, `CHESSProtocols` and `Unitful`. The add-ons are installed the same
way and loaded with `using` on top of CHESS, for example `Pkg.add("Pourfecto")`, `Pkg.add("PlateMaps")`
and `Pkg.add("RunMaps")`.

### Working on CHESS

To change the packages, clone the repository and instantiate its environment:

```bash
git clone https://github.com/jensenlab/CHESS
cd CHESS
julia --project=. -e 'using Pkg; Pkg.instantiate()'
```

The repository is a Julia workspace, a feature of the package manager that was introduced in 1.12.
The `[sources]` table of the root `Project.toml` points each package to its directory, so a session in
the clone runs the code in the clone, not the registered versions. To start a session, run
`julia --project=.`. To work with one package, such as Pourfecto, set `--project` to its directory, and run its
tests with `Pkg.test()`.

## Where to go next

- The **[Quick Start](quickstart.md)** builds a small lab and reads an inherited temperature.
- The **[Tutorial](tutorial.md)** follows one experiment from setup to reconstruction.
- **[Locations](@extref CHESSCore :doc:`manual/core-concepts`)** is the first page of the CHESSCore
  manual, which describes the core concepts of CHESS.
- **[Troubleshooting](manual/troubleshooting.md)** explains common errors.
