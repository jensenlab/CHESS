```@meta
CurrentModule = PlateMaps
```

# Quick Start

## Set up an environment

The examples on this page use packages that the `PlateMaps` environment does not load, such as `RunMaps`,
`CHESSCore` and `HiGHS`. In the clone, start Julia with `julia --project=@platemaps` and run, once:

```julia
using Pkg
Pkg.develop([PackageSpec(path = p) for p in ["CHESSCore", "CHESSLibrary", "CHESSRendering", "RunMaps", "PlateMaps"]])
Pkg.add(["DataFrames", "HiGHS"])
```

## A first plan

```julia
using PlateMaps, RunMaps

needs = RunMap{Symbol}()
for i in 1:72
    link!(needs, Symbol("s", i), :pos, :positive)
    link!(needs, Symbol("s", i), :neg, :negative)
end

plan = plan_plates(needs, controls_then_random([:positive, :negative]); control_copies = 12)
DataFrame(plan)        # plate, label, well, row, col, node, source, role, block
plate_scene(plan, 1)   # a drawing of the first plate
```

`control_copies` is the number of wells per plate for each control, as one number or a `Dict` keyed
by control or role. A control copy is named `(control, plate, k)`, for example `(:pos, 1, 3)`.

Splitting blocks over plates solves an integer program with Gurobi. `using HiGHS` and
`set_optimizer!(HiGHS.Optimizer)` use another solver instead.

## Strategies

A strategy has the wells that blocks may use, the roles that are copied onto plates, and steps that
are applied in order. Runs that are not controls have the role `:sample`.

```julia
strategy = PlacementStrategy(
    allowed = inner_wells(8, 12, margin = 1),
    copied  = [:positive, :negative],
    steps   = [spread([:positive, :negative], Hybrid()),
               randomly(:sample)],
)
```

| Method | Behavior |
|---|---|
| `RandomFill()` | Random free wells. |
| `Coverage()` | Smallest farthest distance from a well of the block to a run of the role, then smallest average. |
| `MeanDistance()` | Smallest average distance from a well of the block to a run of the role. |
| `Maximin()` | Largest smallest distance between runs of the role. It favors the edges of the block. |
| `LatinHypercube()` | Balance over the rows and columns of the block. |
| `Hybrid(alpha)` | The average distance of `MeanDistance`, weighed against the balance of `LatinHypercube`. The default, with `alpha = 0.5`. |

Each role is scored on its own, so a positive and a negative control may be neighbors. Distances are
straight-line distances between wells. `Coverage` and `MeanDistance` also have an exact solver,
`spread(roles, MeanDistance(); solver = IntegerProgram())`, which is much slower than the default search.

A new method is a subtype of `PlacementMethod` with a [`role_score`](@ref) method.

## Blocks

Runs that share a control, directly or through other runs, form one block. Two strains, each linked
only to its own controls, give two blocks. Runs with no control form one block. Every block is
contiguous and compact, and the blocks of a plate are centered in the allowed wells, with a gap
between them when spare wells allow.

## Groups, replicates and surrounding wells

```julia
# runs with different keys never share a plate
plan_plates(needs, strategy; groups = Dict(:s1 => "aerobic", :s2 => "anaerobic"))

# replicates are linked from the run, and share its block
link!(needs, :s1, :s1_again, :duplicate)

# or each plate is made once for each replicate, with the same layout
controls_then_random([:positive]; replicates = ReplicatePlates())

# water in every unused well
add_run!(needs, :water)
plan_plates(needs, strategy; surrounding = [:water => :unused])
```

## Saving a plan

A plan records the input map, the planned map, the plates, the strategy, the seed and the package
version. The same input and seed give the same plan. A later version may give a different layout for
the same seed, so keep the saved plan.

```julia
json = plan_to_json(plan)
json_to_plan(json).plates == plan.plates
```

Run names must be integers, strings, symbols, or tuples of these.

## With CHESSCore

```julia
using CHESSCore, CHESSLibrary

strategy = controls_then_random([:positive]; allowed = wells_from_product(loc"WP96"))
```

With `CHESSExperiments`, `schedule_blocked_layout` makes a plan from a design table.

## DataFrame and JSON interfaces

A single plate:

```julia
occupant = Matrix{Union{Missing,Symbol}}(missing, 8, 12)
occupant[1, 1:3] = [:s1, :s2, :s3]
pm = PlateMap(trues(8, 12), occupant)

df = DataFrame(pm)
PlateMap(df) == pm

json_to_platemap(platemap_to_json(pm)) == pm
```

A batch of several plates converts to one table or one JSON document. The table has a leading
`plate` column, and the JSON is wrapped with a `"PlateMapBatch"` tag. The batch functions take a
`Vector{PlateMap}`. A whole plan is saved with `plan_to_json` instead:

```julia
pms = PlateMap[pm, pm]
df = DataFrame(pms)                    # one "plate" column, stacked rows
platemaps_from_dataframe(df) == pms

json_to_platemaps(platemaps_to_json(pms)) == pms
```

`DataFrame(pm, rm::RunMap)` returns the table of a plate joined with a `RunMap`.
