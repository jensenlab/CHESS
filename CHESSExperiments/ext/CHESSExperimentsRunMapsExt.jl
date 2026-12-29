"""
    CHESSExperimentsRunMapsExt

Schedules an `Experiment`'s design-matrix rows onto one or more solved `PlateMaps.PlateMap`s, using a
`RunMaps.RunMap` for the run/control relationship structure. Neither `RunMaps` nor `PlateMaps` depends on
`CHESSExperiments` -- this extension only loads when all three packages are loaded.

**Node identity convention**: the `RunMap` passed in must register its run nodes as exactly
`1:nrow(experiment.design)` (`Int` identities, one per design row). This is the whole trick that replaces
`PlateArrays`' separate `run_index` field: a well's `PlateMap` occupant *is* its `run_index` when that
occupant is one of these `Int` nodes -- there is no ordering to compute or validate beyond "did every
design row's node get placed exactly once."

The `:layout` metadata this produces keeps `CHESSExperiments.LAYOUT_COLUMNS`' exact shape
(`well,row,col,run,positive,negative,run_index,labware,location_id,metadata`), derived from
`PlateMaps.DataFrame(::PlateMap, ::RunMap)`'s `occupant`/`incoming_roles` columns, so every existing
`CHESSQC` consumer (`control_bitmatrix`, `data_correction`, `control_summary`, ...) needs no changes.
"""
module CHESSExperimentsRunMapsExt

using CHESSExperiments, RunMaps, PlateMaps, DataFrames, CHESSCore

function __init__()
    CHESSExperiments.register_parameter!(:run_map, Vector; default = RunMaps.RunMap[])
    CHESSExperiments.register_parameter!(:plate_maps, Vector; default = Pair[])
    CHESSExperiments.register_parameter!(:plate_plan, AbstractString; default = "")
end

_has_role(::Missing, ::Symbol) = false
_has_role(roles, role::Symbol) = role in roles

function _layout_from_platemap(pm::PlateMaps.PlateMap, rm::RunMaps.RunMap, n_runs::Int, labware_name)
    df = PlateMaps.DataFrame(pm, rm)
    df.run = [occ isa Int && 1 <= occ <= n_runs for occ in df.occupant]
    df.positive = _has_role.(df.incoming_roles, :positive)
    df.negative = _has_role.(df.incoming_roles, :negative)
    df.run_index = [r ? occ : missing for (r, occ) in zip(df.run, df.occupant)]
    df.labware = Vector{Union{String,Missing}}(fill(labware_name, DataFrames.nrow(df)))
    return select(df, CHESSExperiments.LAYOUT_COLUMNS[1:8]) # well,row,col,run,positive,negative,run_index,labware -- location_id/metadata added below
end

"""
    schedule_layout(experiment::CHESSExperiments.Experiment,
                     plates::AbstractVector{<:Pair{<:Union{AbstractString,Missing},<:PlateMaps.PlateMap}},
                     rm::RunMaps.RunMap) -> CHESSExperiments.Experiment

Concatenate each `labware_name => pm` pair's layout (tagged with `labware = labware_name`) into a single
layout, and return a new `Experiment` with `:layout` metadata populated. `rm` is the `RunMap` every `pm`
in `plates` was scheduled from (shared across plates for a multi-plate schedule). Every design row's node
(`1:nrow(experiment.design)`) must appear across the given plates exactly once, with none missing,
duplicated, or unplaced.
"""
function CHESSExperiments.schedule_layout(experiment::CHESSExperiments.Experiment,
        plates::AbstractVector{<:Pair}, rm::RunMaps.RunMap)
    isempty(plates) && throw(ArgumentError("at least one plate is required"))
    n_runs = DataFrames.nrow(experiment.design)

    lay = reduce(vcat, (_layout_from_platemap(pm, rm, n_runs, labware_name) for (labware_name, pm) in plates))

    n_placed_runs = count(lay.run)
    n_placed_runs == n_runs || throw(ArgumentError(
        "plates have $n_placed_runs run wells across them but experiment.design has $n_runs rows -- they must match"))

    assigned = sort(collect(skipmissing(lay.run_index)))
    assigned == collect(1:n_runs) || throw(ArgumentError(
        "run_index values across the given plates must be exactly 1:$(n_runs) with no gaps, overlaps, or duplicates -- got $assigned"))

    lay.location_id = Vector{Union{Int,Missing}}(missing, DataFrames.nrow(lay))
    lay.metadata = [Dict{Symbol,Any}() for _ in 1:DataFrames.nrow(lay)]

    result = CHESSExperiments.with_parameter(experiment, :layout, lay)
    result = CHESSExperiments.with_parameter(result, :run_map, [rm])
    return CHESSExperiments.with_parameter(result, :plate_maps, collect(plates))
end

"""
    schedule_layout(experiment::CHESSExperiments.Experiment, pm::PlateMaps.PlateMap, rm::RunMaps.RunMap;
                     labware=missing) -> CHESSExperiments.Experiment

Single-plate form of `schedule_layout`, tagged with `labware`.
"""
function CHESSExperiments.schedule_layout(experiment::CHESSExperiments.Experiment,
        pm::PlateMaps.PlateMap, rm::RunMaps.RunMap; labware = missing)
    return CHESSExperiments.schedule_layout(experiment, [labware => pm], rm)
end

_replicates(design, i) = hasproperty(design, :duplicates) && !ismissing(design[i, :duplicates]) ? design[i, :duplicates] : 1

# A control row applies to a sample row when they agree on every `link_by` column that the control fills.
_applies(design, control, sample, link_by) =
    all(c -> ismissing(design[control, c]) || isequal(design[control, c], design[sample, c]), link_by)

"""
    schedule_blocked_layout(experiment::CHESSExperiments.Experiment, strategy::PlateMaps.PlacementStrategy;
                             link_by=Symbol[], surrounding=Pair[], seed=1,
                             reagent_context=CHESSCore) -> CHESSExperiments.Experiment

Plan the plates of a design with [`PlateMaps.plan_plates`](@ref).

Control templates are expanded ([`CHESSExperiments.expand_control_templates`](@ref)) and rows are
grouped by the blocking factors ([`CHESSExperiments.partition_by_blocking`](@ref)). Groups never share
a plate. Within a group, each sample links to every control row that applies to it:

- `link_by`: design columns that tie a control to some samples only. A control row with a value in such
  a column applies to samples with the same value; a `missing` value applies to all.
- The `:duplicates` column gives the replicates of a sample row, and the wells per plate of a control
  row.
- `surrounding`: pairs `role => wells` for control roles that fill wells outside the blocks, such as
  `:water => :unused`. They are linked to nothing.

The returned `Experiment` has an expanded design: the sample rows, followed by one row for each control
or surrounding well. It has `:layout`, `:plate_conditions`, `:well_conditions`, `:run_map` (the planned
map), `:plate_maps` and `:plate_plan` (see [`CHESSExperiments.plate_plan`](@ref)).
"""
function CHESSExperiments.schedule_blocked_layout(experiment::CHESSExperiments.Experiment,
        strategy::PlateMaps.PlacementStrategy; link_by = Symbol[], surrounding = Pair[], seed::Integer = 1,
        reagent_context = CHESSCore)
    expanded = CHESSExperiments.expand_control_templates(experiment)
    design = expanded.design
    blocking_cols, groups = CHESSExperiments.partition_by_blocking(expanded)
    fill_roles = Dict{Symbol,Any}(surrounding)
    # A role read from a file may be a string.
    role(i) = (r = CHESSExperiments.control_role(design, i); ismissing(r) ? r : Symbol(r))

    sample_rows = [i for i in 1:DataFrames.nrow(design) if ismissing(role(i))]
    index = Dict(row => k for (k, row) in enumerate(sample_rows)) # design row => new run index

    needs = RunMaps.RunMap()
    plategroup = Dict{Any,Any}()
    control_copies = Dict{Any,Int}()
    for (gi, group) in enumerate(groups)
        samples = [i for i in group.rows if ismissing(role(i))]
        controls = [i for i in group.rows if !ismissing(role(i)) && !haskey(fill_roles, role(i))]
        for i in samples
            s = index[i]
            RunMaps.add_run!(needs, s)
            plategroup[s] = gi
            for n in 2:_replicates(design, i)
                replicate = (row = s, copy = n)
                RunMaps.link!(needs, s, replicate, :duplicate)
                plategroup[replicate] = gi
            end
        end
        for c in controls
            role(c) in strategy.copied || throw(ArgumentError(
                "control row $c has role :$(role(c)), which the strategy does not copy onto plates"))
            linked = [i for i in samples if _applies(design, c, i, link_by)]
            isempty(linked) && throw(ArgumentError("control row $c applies to no sample row"))
            node = (control = c,)
            control_copies[node] = _replicates(design, c)
            foreach(i -> RunMaps.link!(needs, index[i], node, role(c)), linked)
        end
    end

    fillers = Pair[]
    for (r, wells) in fill_roles
        row = findfirst(i -> isequal(role(i), r), 1:DataFrames.nrow(design))
        row === nothing && throw(ArgumentError("no design row has the surrounding role :$r"))
        node = (surrounding = row,)
        RunMaps.add_run!(needs, node)
        push!(fillers, node => wells)
    end

    sources = Int[] # the design row behind each added run
    function name_copy(node, plate, k)
        push!(sources, node isa NamedTuple && haskey(node, :control) ? node.control : node.surrounding)
        return length(sample_rows) + length(sources)
    end
    plan = PlateMaps.plan_plates(needs, strategy; groups = plategroup, control_copies = control_copies,
        surrounding = fillers, seed = seed, name_copy = name_copy)

    runs = vcat(design[sample_rows, :], design[sources, :])
    n_total = DataFrames.nrow(runs)
    plate_conditions = Dict{Any,Dict{Symbol,Any}}()
    layouts = DataFrames.DataFrame[]
    for (p, (label, pm)) in enumerate(zip(plan.labels, plan.plates))
        key = groups[plan.groups[p]].key
        plate_conditions[label] = Dict{Symbol,Any}(zip(blocking_cols, key))
        # A surrounding run has the conditions of its plate.
        for n in PlateMaps.nodes(pm), (c, v) in zip(blocking_cols, key)
            n isa Int || continue
            r = CHESSExperiments.control_role(runs, n)
            !ismissing(r) && haskey(fill_roles, Symbol(r)) && (runs[n, c] = v)
        end
        push!(layouts, _layout_from_platemap(pm, plan.planned, n_total, label))
    end

    merged = reduce(vcat, layouts)
    merged.location_id = Vector{Union{Int,Missing}}(missing, DataFrames.nrow(merged))
    merged.metadata = [Dict{Symbol,Any}() for _ in 1:DataFrames.nrow(merged)]

    result = CHESSExperiments.Experiment(runs, copy(expanded.metadata))
    result = CHESSExperiments.with_parameter(result, :layout, merged)
    result = CHESSExperiments.with_parameter(result, :plate_conditions, plate_conditions)
    result = CHESSExperiments.with_parameter(result, :run_map, [plan.planned])
    result = CHESSExperiments.with_parameter(result, :plate_maps, Pair.(plan.labels, plan.plates))
    result = CHESSExperiments.with_parameter(result, :plate_plan, PlateMaps.plan_to_json(plan))
    return CHESSExperiments.populate_well_conditions(result; reagent_context = reagent_context)
end

function CHESSExperiments.plate_plan(experiment::CHESSExperiments.Experiment)
    saved = CHESSExperiments.get_parameter(experiment, :plate_plan)
    isempty(saved) && throw(ArgumentError("this experiment has no plate plan"))
    return PlateMaps.json_to_plan(saved)
end

function CHESSExperiments.fill_plates!(plates, experiment::CHESSExperiments.Experiment, stock_for)
    wells = PlateMaps.DataFrame(CHESSExperiments.plate_plan(experiment))
    for row in eachrow(wells)
        # A replicate well holds what the design row of its original describes.
        i = row.node isa Integer ? row.node : row.node.row
        stock = stock_for(experiment.design[i, :])
        (stock === nothing || ismissing(stock)) && continue
        CHESSCore.deposit!(plates[row.label][row.well], stock)
    end
    return plates
end

end # module CHESSExperimentsRunMapsExt
