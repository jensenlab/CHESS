# Run Maps

```@meta
DocTestSetup = :(using RunMaps, DataFrames)
```

`RunMaps` records how the runs of an experiment relate to each other: which controls validate which
sample, and which wells are duplicates of the same treatment. It says nothing about where anything
goes on a plate.
[Experimental Designs](@extref CHESSExperiments :doc:`manual/experiments`) builds run maps from a design automatically.
It is a separate package that is loaded separately from `CHESS`.

## Runs and links

A [`RunMap`](@ref) is a set of nodes (runs) joined by directed, labeled links. A node can be any
value: an integer design row, a symbol, a tuple. [`add_run!`](@ref) adds a node and
[`link!`](@ref) adds a link from a run to the node it relates to, labeled with a relation type such
as `:positive`, `:negative`, or `:duplicate`:

```jldoctest runmaps
julia> using RunMaps

julia> rm = RunMap{Symbol}();

julia> for r in (:A, :B, :pos, :neg); add_run!(rm, r); end

julia> link!(rm, :A, :pos, :positive);

julia> link!(rm, :A, :neg, :negative);

julia> link!(rm, :B, :pos, :positive);
```

Here samples `A` and `B` share a positive control, and only `A` has a negative control. Links point
from the sample to its control: [`linked_runs`](@ref) follows them forward and
[`linking_runs`](@ref) backward. Both return the nodes in no particular order, so the examples sort
them:

```jldoctest runmaps
julia> sort(linked_runs(rm, :A))
2-element Vector{Symbol}:
 :neg
 :pos

julia> sort(linked_runs(rm, :A; type = :positive))
1-element Vector{Symbol}:
 :pos

julia> sort(linking_runs(rm, :pos))
2-element Vector{Symbol}:
 :A
 :B

julia> n_runs(rm), n_edges(rm)
(4, 3)
```

[`relation_types`](@ref), [`roles`](@ref RunMaps.roles), [`has_link`](@ref), and [`edges`](@ref) answer other
questions about the same links, and links can carry a metadata `Dict`.

## Editing a map

[`has_run`](@ref) tests whether a node is registered, and [`n_nodes`](@ref) counts the registered
nodes. [`unlink!`](@ref) removes the links between two nodes, either every link or only those of a
given relation type. The nodes stay registered. [`remove_run!`](@ref) removes a node and every link
that touches it. Links can carry metadata. [`set_metadata!`](@ref) merges a dictionary into the
metadata of an existing link and raises an error if the link does not exist, and
[`edge_metadata`](@ref) returns the metadata of a link, an empty dictionary for a link without
metadata, or `nothing` for a link that does not exist:

```jldoctest runmaps
julia> edited = RunMap{Symbol}();

julia> for r in (:A, :B, :ctl); add_run!(edited, r); end

julia> link!(edited, :A, :ctl, :positive);

julia> link!(edited, :B, :ctl, :positive);

julia> set_metadata!(edited, :A, :ctl, :positive, Dict(:note => "plate edge"));

julia> edge_metadata(edited, :A, :ctl, :positive)
Dict{Symbol, Any} with 1 entry:
  :note => "plate edge"

julia> edge_metadata(edited, :B, :ctl, :positive)
Dict{Symbol, Any}()

julia> edge_metadata(edited, :A, :B, :positive) === nothing
true

julia> unlink!(edited, :B, :ctl);

julia> has_run(edited, :B), n_nodes(edited)
(true, 3)

julia> remove_run!(edited, :ctl);

julia> has_run(edited, :ctl), n_edges(edited)
(false, 0)
```

## Tables and JSON

`DataFrame(map)` lists every link, one per row:

```jldoctest runmaps
julia> sort(DataFrame(rm), [:run, :linked_run])
3×4 DataFrame
 Row │ run     linked_run  relation_type  metadata
     │ Symbol  Symbol      Symbol         Dict…
─────┼────────────────────────────────────────────────────────
   1 │ A       neg         negative       Dict{Symbol, Any}()
   2 │ A       pos         positive       Dict{Symbol, Any}()
   3 │ B       pos         positive       Dict{Symbol, Any}()
```

[`runmap_to_json`](@ref) and [`json_to_runmap`](@ref) (or [`write_json`](@ref) and
[`read_runmap_json`](@ref) for files) convert a map to and from JSON. JSON has no symbols, so
symbol nodes come back as strings (relation types are converted back to symbols):

```jldoctest runmaps
julia> rm2 = json_to_runmap(runmap_to_json(rm));

julia> sort(linked_runs(rm2, "A"))
2-element Vector{Any}:
 "neg"
 "pos"
```

The [RunMaps API reference](../api/runmaps.md) lists every function.

## Works with

**PlateMaps** takes a run map of what each run needs, plans the plates, and returns a run map of what each run got.
See [PlateMaps](@extref PlateMaps :doc:`index`).
