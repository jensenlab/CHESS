# [Pourcasts](@id pourfecto_pourcasts)

```@meta
CurrentModule = PourfectoCore
```

A [`Pourcast`](@ref) is the result of a `pourfecto` run. It stores the inputs, results, and metadata of the run. [`pourfecto`](@ref) creates it. In the examples on this page, `sources` and `targets` are vectors of CHESSCore `Stock`s, `source_labware` and `target_labware` are vectors of CHESSCore `Labware`, and `configs` is a vector of [`Configuration`](@ref)s, as in the [Quick Start](@ref pourfecto_quickstart):

```julia
pc = pourfecto(source_labware, target_labware, configs)
```

The returned `pc` holds the planned transfers, scheduled flows, target errors, instrument configurations, and run parameters.

## Stored features

A [`Pourcast`](@ref) contains:

- source stocks,
- target stocks,
- source labware,
- target labware,
- instrument configurations,
- run parameters,
- raw model solution variables,
- final objective value.

### Planning-only Pourcasts

Calling `pourfecto` with stocks:

```julia
pc = pourfecto(sources, targets)
```

or with labware and no configurations:

```julia
pc = pourfecto(source_labware, target_labware)
```

runs in **planning mode**. A planning-only `Pourcast` contains:

- source stocks,
- target stocks,
- planning parameters,
- the transfer matrix `V`,
- slack variables.

It has no instrument-level flow variables, because no configurations were supplied.

### Accessing Pourcast fields

Each field of a `Pourcast` has an accessor function:

```julia
source_stocks(pc)
target_stocks(pc)
params(pc)
scheduling_objective_value(pc)
```

### Source and target stocks

Use [`source_stocks`](@ref) and [`target_stocks`](@ref) to recover the stock objects used by Pourfecto.

```julia
S = source_stocks(pc)
T = target_stocks(pc)
```

The source stocks are the materials that Pourfecto could use. The target stocks are the outputs that it tried to create.

### Source and target labware

Use [`source_labware`](@ref) and [`target_labware`](@ref) to recover the labware associated with a scheduled run.

```julia
source_labware(pc)
target_labware(pc)
```

Not all `Pourcast`s have labware. Planning-only runs created directly from stocks store empty labware vectors:

```julia
source_labware(pc) == Labware[]
target_labware(pc) == Labware[]
```

Labware is stored separately from stocks because planning works with or without labware.

### Configurations

Use [`configs`](@ref) to inspect the instrument configurations used during scheduling.

```julia
configs(pc)
```

Planning-only `Pourcast`s do not use configurations and usually store an empty configuration vector.

### Parameters

Use [`params`](@ref) to inspect the `ParameterDict` associated with a run.

```julia
p = params(pc)
```

The dictionary holds the keyword arguments, defaults, metadata, and run information. Common entries include:

```julia
params(pc)[:objective]
params(pc)[:priority]
params(pc)[:quiet]
params(pc)[:solver_timelimit]
params(pc)[:min_vol_threshold]
params(pc)[:require_nonzero]
params(pc)[:slack_tol]
params(pc)[:solution_tolerance]
params(pc)[:solver_elapsed]
```

`params(pc)[:solver_elapsed]` is the elapsed solve time.

### Raw model solution

Use [`model_solution`](@ref) to access the raw solution dictionary extracted from the JuMP model.

```julia
m = model_solution(pc)
```

The keys are symbols corresponding to model variables:

```julia
keys(model_solution(pc))
```

Important entries include:

| Key | Meaning |
|---|---|
| `:V` | Source-to-target transfer volumes |
| `:Q` | Scheduled flow volumes |
| `:slacks` | Target-composition error variables |

Most users should use the convenience accessors [`transfers`](@ref), [`flows`](@ref), and [`slacks`](@ref) instead of reading `model_solution(pc)` directly.

### Objective value

Use [`scheduling_objective_value`](@ref) to inspect the final objective value.

```julia
scheduling_objective_value(pc)
```

The meaning of this value depends on the objective of the run. For `"min_cost_flow"`, it is the final optimized cost.

## Computed features

### Transfer variables

The transfer matrix is accessed with [`transfers`](@ref):

```julia
V = transfers(pc)
```

`V` is indexed by source stock and target stock:

```julia
V[source_index, target_index]
```

For example:

```julia
V[1, 2]
```

is the planned volume transferred from source stock `1` to target stock `2`.

Rows correspond to `source_stocks(pc)` and columns to `target_stocks(pc)`.

### Flow variables

Scheduled flow variables are accessed with [`flows`](@ref):

```julia
Q = flows(pc)
```

`Q` is indexed by aspiration node and dispense node:

```julia
Q[asp_node_index, disp_node_index]
```

Flow variables exist only for `Pourcast`s created with configurations. A planning-only `Pourcast` has no `:Q` variable.

### Slack variables

[`slacks`](@ref) returns the slack variables:

```@docs
slacks
```

```julia
E = slacks(pc)
```

Slack variables are the differences between the requested target compositions and the compositions that the solved plan produces. The planning model enforces:

```julia
planned_target - slack == requested_target
```

A small slack means that the planned stock closely matches the target. A large slack means that Pourfecto could not produce a target component exactly under the constraints. Slack variables help diagnose:

- insufficient source material,
- missing reagents,
- infeasible exact-match constraints,
- priority tradeoffs,
- target compositions that cannot be made exactly.

## Quality control and reporting

`pourfecto(directory, source_labware, target_labware, configs; kwargs...)` checks solution quality before compiling. It compares [`slacks`](@ref) with `params(pc)[:solution_tolerance]`, which is `1e-2` by default. A slack whose magnitude exceeds the tolerance fails the check. [Adjust solution-quality tolerance](@ref pourfecto_method) describes how to change the tolerance.

If any slack fails, `pourfecto` writes `solution_quality_report.csv` and `pourcast.json` to `directory` and raises an error. No protocol files are written. The check cannot be turned into a warning or skipped.

### Reading the quality report

`solution_quality_report.csv` has one row per `(stock, chemical)` pair that failed tolerance:

| Column | Meaning |
|---|---|
| `stock` | Index of the stock with the failing slack |
| `chemical_index` | Index of the chemical within that stock |
| `chemical` | Name of the chemical |
| `slack_value` | The slack's actual value |
| `tolerance` | The tolerance it was checked against |

```julia
using CSV, DataFrames

report = CSV.read(joinpath(directory, "solution_quality_report.csv"), DataFrame)
```

### Checking quality manually

The same check can be run on a solved `Pourcast` before compiling. `solution_quality` and `solution_quality_report` are not exported, so they are called with the module name:

```julia
flags = PourfectoCore.solution_quality(pc)         # BitMatrix, true where a slack fails tolerance
report = PourfectoCore.solution_quality_report(pc) # DataFrame of just the failures
```

### Comparing planned and target stocks

Use [`planned_stocks`](@ref) to reconstruct the stocks implied by the planned transfers:

```julia
planned = planned_stocks(pc)
```

Comparing `planned_stocks(pc)` with `target_stocks(pc)` is the simplest check that the plan produced the intended outputs.

## Dispense precision

[`precision_report`](@ref) estimates how precisely a plan delivers its volumes, from the reported dispense precision of each instrument's piston. The precision of a piston is an optional [`Precision`](@ref) attached to it: the coefficient of variation (CV) of one dispense at a few volumes, interpolated linearly between the points and held at the end values outside them. A piston without a `Precision` has none, and its rows report `missing`, never zero.

```julia
precision_report(pc)                         # one row per source well, target well and instrument
precision_report(pc; by = :well)             # the interval of the total delivered into each target well
precision_report(pc; by = :instrument)       # a summary per instrument, to compare instruments on one plan
precision_report(pc; z = 2.576)              # a 99% interval; the default z = 1.96 is 95%
```

A planned operation larger than the instrument's effective capacity is dispensed as several equal dispenses, and the errors of separate dispenses are taken as independent, so their variances add. The interval assumes normally distributed errors and covers random error only: it does not include systematic bias (accuracy). A dispense below the piston's minimum volume has no CV and is flagged in `below_minimum`.

The values bundled with the instruments are published figures, not measurements of this laboratory's instruments:

| Instrument | CV used | Source |
|---|---|---|
| Mantis | 1.4% at 0.1 µL, 0.5% at 0.5 µL, 0.8% at 1 µL, 1.1% at 5 µL and above | Formulatrix chip specification table; at 1 µL the larger of the low-volume and high-volume chip values |
| Tempest | 5% at every volume | Formulatrix specification limit (below 5% at 0.2 µL) |
| Nimbus, NimbusFourChannel | 2% at every volume | A 2011 average over the volume range, not a specification |

The Cobra, PlateMaster and the manual pipettes have no precision data yet. Attach measured values to a piston with `Piston{...}(asp, disp, deadPad, Precision(volumes_ul, cvs, "source"))`.

## Visualizing scheduled flows

`flow_scenes` draws the flows of a scheduled `Pourcast` as a vector of scenes, one per flow. Write one with `CHESSRendering.write_svg`:

```julia
scenes = flow_scenes(pc)
CHESSRendering.write_svg("flow_1.svg", scenes[1])
```

## Serializing Pourcasts

A `Pourcast` can be saved to JSON and loaded later.

```julia
json = pourcast_to_json(pc)

open("pourcast.json", "w") do io
    write(io, json)
end
```

To load it back:

```julia
json = read("pourcast.json", String)
pc2 = json_to_pourcast(json)
```

The file records the reagents of the stocks (an unregistered reagent keeps its molar mass and density) and the lot and attributes of each labware. Libraries that define the reagents and instrument models the run used must be loaded before the file is read.

This archives results, helps debug failed runs, and passes a `Pourcast` to downstream compilation tools. [Compiling Protocols](@ref pourfecto_compiling) describes turning a solved `Pourcast` into protocol files for an instrument.

## Common inspection workflow

A `Pourcast` displays as a short summary: the number of stocks, labware and configurations, and the objective value. `pourcast_details(pc)` prints everything it holds, which for a real schedule is tens of thousands of characters.

A typical inspection workflow after a run:

```julia
pc = pourfecto(source_labware, target_labware, configs)

# 1. Check parameters and objective
params(pc)
scheduling_objective_value(pc)

# 2. Inspect planned source-to-target transfers
transfers(pc)

# 3. Inspect composition errors
slacks(pc)

# 4. Inspect scheduled instrument flows
flows(pc)

# 5. Reconstruct planned target stocks
planned_stocks(pc)

# 6. Visualize scheduled flows
flow_scenes(pc)
```

## Troubleshooting

### `flows(pc)` is unavailable

If `flows(pc)` fails or the `:Q` variable is missing, the `Pourcast` was probably created in planning-only mode. Call `pourfecto(source_labware, target_labware, configs)`, which schedules, and not `pourfecto(sources, targets)`, which only plans.

### Large slack values

Large slack values mean that the requested targets could not be matched exactly. Possible causes:

- missing reagents in the source stocks,
- insufficient source volume,
- overly strict priority-zero constraints,
- minimum-volume constraints,
- incompatible target compositions.

Inspect:

```julia
slacks(pc)
params(pc)[:priority]
transfers(pc)
```

[Quality control and reporting](@ref) describes the automatic check of these slack values and the report written when they fail.

### Unexpectedly small transfer values

Transfer and flow values are rounded according to `params(pc)[:min_vol_threshold]`. Check:

```julia
params(pc)[:min_vol_threshold]
vol_sigdigs(pc)
```

To keep smaller transfers, rerun with a smaller threshold:

```julia
pc = pourfecto(
    sources,
    targets;
    min_vol_threshold = 0.01,
)
```