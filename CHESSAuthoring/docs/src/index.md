```@meta
CurrentModule = CHESSAuthoring
```

# CHESSAuthoring.jl

`CHESSAuthoring` drafts additions to a CHESS library. A library is a Julia package of data files, one TOML file
per entry, that a lab shares: reagents, species, strains, labware, instruments and the other definitions
that [CHESSLibrary](@extref CHESSLibrary :doc:`index`) holds for the public library. `CHESSAuthoring` writes new
entries and corrections from structured fields, so nobody writes the files by hand, and it checks every
change by loading the library before anything is merged.

The package holds no data and has no dependency on other CHESS packages. It loads the library it works on in a
Julia process of its own, using [CHESSCore](@extref CHESSCore :doc:`index`) and the packages the library depends
on, and reports what that process finds. A library does not depend on `CHESSAuthoring`.

## What it does

| Function | Purpose |
|---|---|
| [`search`](@ref) | Find the entries of a library, and of the libraries it loads, by name, alias, catalog number or PubChem ID |
| [`preview`](@ref) | Write an addition into a copy of the library, check it, and return a summary and a token |
| [`publish`](@ref) | Merge the previewed addition into the library through a pull request, or by pushing |
| [`check`](@ref) | Audit a library: load it and run the CHESSCore library check |
| [`collisions`](@ref) | List the names and products that a library shares with the libraries it loads |
| [`build_catalog`](@ref) | Build the searchable HTML catalog of a library and the public libraries |
| [`create_library`](@ref) | Write a new, empty library package |

An addition is described by a *spec*, a dictionary (or the equivalent JSON) whose `kind` selects what is written:
`strain`, `reagent`, `product`, `correction`, `labware_entry`, `labware`, `instrument`, `configuration` or `head`.
Every spec records who added it, and every looked-up value records its source. A value that is not known is left
out.

## Skills

An assistant that talks to a bench scientist can drive the package. The repository ships six
[Claude Code](https://claude.com/claude-code) skills in `.claude/skills/` that hold the conversation, and the
package does every step that has to be right:

| Skill | Spec `kind` | Use |
|---|---|---|
| `add-reagent` | `reagent`, `product` | A reagent, or another supplier product of a reagent |
| `add-strain` | `strain` | A strain, with its taxon and constructs if they are new |
| `add-labware` | `labware` | A plate, tube, reservoir or bottle from a vendor sheet or a measurement |
| `add-instrument` | `instrument`, `head`, `configuration` | An instrument product, a head, or a deck configuration |
| `add-labware-entry` | `labware_entry` | A labware tested on a liquid-handler instrument |
| `correct-entry` | `correction` | Fields of an entry that is already in the library |

A skill asks plain questions, looks up the product, writes the spec, runs `preview`, shows the person a summary
built from the files to be written, and runs `publish` only after the person confirms. See the
[Manual](@ref) for the flow.

## Installation

CHESSAuthoring runs from a clone of the [CHESS](https://github.com/jensenlab/CHESS) repository, because the
skills and the command-line script are files of the repository and the package reads the library packages beside
it. `Pkg.add("CHESSAuthoring")` installs the package, but not the skills and the script, so the tool is used from a clone. Clone the repository as [Working on CHESS](@extref CHESS `Working-on-CHESS`)
describes, then, in the clone, install the dependencies of the package:

```bash
julia --project=CHESSAuthoring -e 'using Pkg; Pkg.instantiate()'
```

and start Julia with that environment:

```bash
julia --project=CHESSAuthoring
```

```julia
using CHESSAuthoring
```

`preview`, `check`, `search`, `collisions` and `publish` load the library that they are given, so the library
needs to be a clone beside the CHESS clone or elsewhere on the same computer, and `publish` needs `git`, and the
GitHub command line tool `gh` unless it is run with `via="push"`. The first load of a library on a computer takes a
few minutes while its packages compile. The compiled copy is kept in the Julia depot and later runs compile only the
library itself.

The same functions are available from the command line through `CHESSAuthoring/bin/chess-author.jl`, which the
skills use:

```bash
julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl search LIBRARY TERM...
```

`LIBRARY` is the folder of the library's clone. The commands are `search`, `preview`, `publish`, `check`,
`collisions`, `catalog` and `create`.

## Contents

```@contents
Pages = ["manual.md", "api-reference.md"]
Depth = 2
```

## Works with

- **PourfectoCore** and **PourfectoLibrary** read the labware entries of an instrument model. When a library
  depends on them, `CHESSAuthoring` loads them to check those entries, and [`build_catalog`](@ref) lists the entries of
  `PourfectoLibrary` among the public libraries. See [Pourfecto](@extref Pourfecto :doc:`index`).
