# CHESS

```@meta
DocTestSetup = :(using CHESS)
```

CHESS is a data framework for recording, reconstructing, and planning the operations of a
laboratory, whether automated or not. CHESS does not store the state of a lab (what is where, what
is in it, how full it is) at each point in time. It records the operations that produced that
state, which are movements, environmental changes, transfers, and reads, in a permanent, append-only
[ledger](@extref CHESSDatabase :doc:`manual/ledger`). Any state is reconstructed on demand by simulating that history. The
design follows the way chess games are recorded: as a sequence of moves, not a sequence of board
states, replayed by an engine that knows the rules.

## Packages

The repository holds a family of packages. Each has its own documentation site.

### The CHESS engine

| Package | Contents |
|---|---|
| [`CHESSCore`](@extref CHESSCore :doc:`index`) | The `Location`, `Stock`, `Attribute`, and `Read` types and the in-memory operations on them |
| [`CHESSDatabase`](@extref CHESSDatabase :doc:`index`) | An append-only SQLite history of every operation, and the reconstruction of state from it |
| [`CHESSLibrary`](@extref CHESSLibrary :doc:`index`) | A starter set of registered reagents, organisms, labware, instruments, and stock recipes |
| [`CHESSParsers`](@extref CHESSParsers :doc:`index`) | Parsers for instrument export files |

The `CHESS` package re-exports `CHESSCore`, `CHESSDatabase`, `CHESSLibrary`, and `Unitful`, so loading `CHESS` loads
all of them. `CHESSParsers` is loaded separately.

### Schedulers

| Package | Contents |
|---|---|
| [`Pourfecto`](@extref Pourfecto :doc:`index`) | Planning and scheduling of automated liquid-handling workflows, with `PourfectoCore` and `PourfectoLibrary` |
| [`PlateMaps`](@extref PlateMaps :doc:`index`) | Physical plate layouts |
| [`RunMaps`](@extref RunMaps :doc:`index`) | Linked runs, controls, and duplicates |
| [`CHESSProtocols`](@extref CHESSProtocols :doc:`index`) | Protocol files, step types, and validation |

### Experiments, data processing, and plotting

| Package | Contents |
|---|---|
| [`CHESSExperiments`](@extref CHESSExperiments :doc:`index`) | Experimental designs: factors, design matrices, and blocking |
| [`CHESSProcessing`](@extref CHESSProcessing :doc:`index`) | Composable processing operations on recorded experiment data |
| [`CHESSRendering`](@extref CHESSRendering :doc:`index`) | Plate and grid plotting |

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

## Where to go next

- The **[Quick Start](quickstart.md)** builds a small lab and reads an inherited temperature.
- The **[Tutorial](tutorial.md)** follows one experiment from setup to reconstruction and uses each
  part of CHESS once.
- **[Locations](@extref CHESSCore :doc:`manual/core-concepts`)** is the first page of the CHESSCore manual, which
  describes the core concepts of CHESS in the order that they build on each other.
- **[Troubleshooting](manual/troubleshooting.md)** explains common errors.
