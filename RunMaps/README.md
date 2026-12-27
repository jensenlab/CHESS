# RunMaps.jl

[![Documentation (dev)](https://img.shields.io/badge/docs-dev-blue.svg)](https://jensenlab.github.io/CHESS/runmaps/dev/manual/runmaps/)

`RunMaps` records how the runs of an experiment relate to each other: which controls validate which
sample and which wells are duplicates of the same treatment. A `RunMap` is a set of nodes joined by
directed, labeled links. The package converts a run map to a table or to JSON. It does not decide
which plate or well anything goes in.

## Installation

RunMaps is a package of the [CHESS](https://github.com/jensenlab/CHESS) repository and is installed with it. Follow the [CHESS installation instructions](https://jensenlab.github.io/CHESS/dev/#Installation), then, in the clone, start Julia with the RunMaps environment:

```bash
julia --project=RunMaps
```

## Example

```julia
using RunMaps

rm = RunMap{Symbol}()
for r in (:A, :B, :pos, :neg); add_run!(rm, r); end
link!(rm, :A, :pos, :positive)
link!(rm, :A, :neg, :negative)
link!(rm, :B, :pos, :positive)

sort(linked_runs(rm, :A))       # [:neg, :pos]
sort(linking_runs(rm, :pos))    # [:A, :B]
```

## Documentation

The [manual page](https://jensenlab.github.io/CHESS/runmaps/dev/manual/runmaps/) describes runs and links
and the table and JSON formats. The
[API reference](https://jensenlab.github.io/CHESS/runmaps/dev/api/runmaps/) lists every function.

## Works with

`PlateMaps` takes a run map of what each run needs, decides which plate and well each run goes in, and returns a run
map of what each run got.
