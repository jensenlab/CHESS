"""
    PlatePlan

The result of [`plan_plates`](@ref).

- `needs`: the input `RunMap`.
- `planned`: the `RunMap` with every control link pointing at copies on the run's own plate.
- `plates`: one `PlateMap` per plate.
- `labels`: the name of each plate.
- `groups`: the plate group key of each plate.
- `blocks`: for each plate, the block number of each well (0 outside every block).
- `origin`: the input node behind each planned node.
- `strategy`, `seed`, `version`: how the plan was made.
"""
struct PlatePlan
    needs::RunMap
    planned::RunMap
    plates::Vector{PlateMap{Any}}
    labels::Vector{String}
    groups::Vector{Any}
    blocks::Vector{Matrix{Int}}
    origin::Dict{Any,Any}
    strategy::PlacementStrategy
    seed::Int
    version::String
end

Base.show(io::IO, plan::PlatePlan) =
    print(io, "PlatePlan(", length(plan.plates), " plates, ", sum(length, plan.plates; init = 0), " wells filled)")

_nodekey(n::Integer) = (0, Int(n), "")
_nodekey(n) = hasproperty(n, :row) && hasproperty(n, :copy) ? (0, Int(n.row), string(n.copy)) : (1, 0, repr(n))
_sorted(nodes) = sort!(collect(Any, nodes); by = _nodekey)

function _find(parent, x)
    while parent[x] != x
        parent[x] = parent[parent[x]]
        x = parent[x]
    end
    return x
end
_union!(parent, a, b) = (parent[_find(parent, a)] = _find(parent, b))

# What the input map says: controls, items (runs that must stay together), and each run's controls.
struct _Needs
    control_role::Dict{Any,Symbol}
    control_links::Dict{Any,Vector{Tuple{Any,Symbol}}} # node => (control, role)
    items::Vector{Vector{Any}}                          # non-control runs, originals first
    replicate_of::Dict{Any,Any}
end

function _read_needs(needs::RunMap, copied, surrounding)
    edges = sort(RunMaps.edges(needs); by = e -> (_nodekey(e.run), _nodekey(e.linked_run), e.relation_type))
    control_role = Dict{Any,Symbol}()
    for e in edges
        e.relation_type in copied || continue
        get!(control_role, e.linked_run, e.relation_type) == e.relation_type || throw(ArgumentError(
            "control $(repr(e.linked_run)) is linked with two roles"))
    end
    replicate_of = Dict{Any,Any}(e.linked_run => e.run for e in edges if e.relation_type == :duplicate)
    control_links = Dict{Any,Vector{Tuple{Any,Symbol}}}()
    for e in edges
        e.relation_type in copied && push!(get!(control_links, e.run, Tuple{Any,Symbol}[]), (e.linked_run, e.relation_type))
    end
    samples = _sorted(n for n in RunMaps.runs(needs) if !haskey(control_role, n) && !(n in surrounding))
    parent = Dict{Any,Any}(n => n for n in samples)
    for e in edges
        e.relation_type in copied && continue
        haskey(parent, e.run) && haskey(parent, e.linked_run) && _union!(parent, e.run, e.linked_run)
    end
    members = Dict{Any,Vector{Any}}()
    order = Any[]
    for n in samples
        root = _find(parent, n)
        haskey(members, root) || push!(order, root)
        push!(get!(members, root, Any[]), n)
    end
    items = [sort(members[r]; by = n -> (haskey(replicate_of, n), _nodekey(n))) for r in order]
    return _Needs(control_role, control_links, items, replicate_of)
end

# All controls that a set of runs needs, including controls of controls.
function _controls_of(nodes, info::_Needs)
    found = Any[]
    queue = collect(Any, nodes)
    while !isempty(queue)
        for (c, _) in get(info.control_links, popfirst!(queue), ())
            c in found && continue
            push!(found, c)
            push!(queue, c)
        end
    end
    return found
end

struct _Part # one block on one plate
    samples::Vector{Any}
    controls::Vector{Any}
end

# The blocks of each plate of one group.
function _plan_group(items, info::_Needs, ncopies, capacity)
    needed = [_controls_of(item, info) for item in items]
    controls = _sorted(unique(reduce(vcat, needed; init = Any[])))
    index = Dict(c => k for (k, c) in enumerate(controls))
    cwidth = [ncopies(c) for c in controls]

    # Blocks are items joined by shared controls. Items with no control share one block.
    parent = Dict{Any,Any}(i => i for i in eachindex(items))
    owner = Dict{Any,Int}()
    for (i, cs) in enumerate(needed)
        key = isempty(cs) ? [nothing] : cs
        for c in key
            haskey(owner, c) ? _union!(parent, i, owner[c]) : (owner[c] = i)
        end
    end
    roots = unique(_find(parent, i) for i in eachindex(items))
    block_of = [findfirst(==(_find(parent, i)), roots) for i in eachindex(items)]

    classkey = [(block_of[i], length(items[i]), sort!([index[c] for c in needed[i]])) for i in eachindex(items)]
    keys_ = unique(classkey)
    classes = [ItemClass(k[1], k[2], k[3], count(==(k), classkey)) for k in keys_]
    counts = _partition(classes, cwidth, capacity, length(roots))

    queues = [[items[i] for i in eachindex(items) if classkey[i] == k] for k in keys_]
    return map(counts) do x
        parts = Dict{Int,Vector{Int}}() # block => classes present
        samples = Dict{Int,Vector{Any}}()
        for (t, n) in enumerate(x)
            n == 0 && continue
            b = classes[t].block
            push!(get!(parts, b, Int[]), t)
            for _ in 1:n
                append!(get!(samples, b, Any[]), popfirst!(queues[t]))
            end
        end
        [_Part(samples[b], _sorted(unique(controls[k] for t in parts[b] for k in classes[t].controls)))
         for b in sort!(collect(keys(parts)))]
    end
end

# Fill one plate. `cache` reuses the positions of the roles on plates of identical makeup.
function _fill_plate(parts, info, ncopies, strategy, label_index, name_copy, cache, rng)
    demands = map(parts) do part
        demand = Dict{Symbol,Int}()
        isempty(part.samples) || (demand[:sample] = length(part.samples))
        for c in part.controls
            r = info.control_role[c]
            demand[r] = get(demand, r, 0) + ncopies(c)
        end
        demand
    end
    cells, roles = get!(cache, demands) do
        sizes = [sum(values(d)) for d in demands]
        cells = block_wells(sizes, strategy.allowed)
        roles = [_place_roles(cells[b], demands[b], strategy.steps, rng) for b in eachindex(demands)]
        (cells, roles)
    end
    R, C = size(strategy.allowed)
    occupant = Matrix{Union{Missing,Any}}(missing, R, C)
    blocks = zeros(Int, R, C)
    copies = Dict{Any,Vector{Any}}() # control => its nodes on this plate
    origin = Dict{Any,Any}()
    for (b, part) in enumerate(parts)
        blocks[cells[b]] .= b
        pools = Dict{Symbol,Vector{Any}}()
        isempty(part.samples) || (pools[:sample] = shuffle(rng, part.samples))
        for c in part.controls
            copies[c] = [name_copy(c, label_index, k) for k in 1:ncopies(c)]
            foreach(n -> origin[n] = c, copies[c])
            append!(get!(pools, info.control_role[c], Any[]), copies[c])
        end
        for r in keys(pools)
            r == :sample || shuffle!(rng, pools[r])
        end
        for (I, r) in zip(cells[b], roles[b])
            occupant[I] = popfirst!(pools[r])
        end
    end
    return occupant, blocks, copies, origin
end

"""
    plan_plates(needs::RunMap, strategy::PlacementStrategy; kwargs...) -> PlatePlan

Put the runs of `needs` on as few plates as possible.

`needs` states what each run needs, with no plates involved: a link with a role in `strategy.copied`
points from a run to its control, and a `:duplicate` link points from a run to each of its replicates.
Runs joined through a shared control form one block.

# Keywords
- `groups`: a `Dict` from run to a key. Runs with different keys never share a plate.
- `control_copies`: wells per plate for each control, as one number or a `Dict` keyed by control or
  role. Default 1.
- `surrounding`: pairs `node => wells` for runs that fill wells outside the blocks, such as water.
  `wells` is a `BitMatrix` or `:unused`.
- `seed`: the seed of every random choice.
- `name_copy`: `(node, plate, k) -> name` of the `k`th copy of a run on a plate.
"""
function plan_plates(needs::RunMap, strategy::PlacementStrategy; groups = Dict(), control_copies = 1,
        surrounding = Pair[], seed::Integer = 1, name_copy = (node, plate, k) -> (node, plate, k))
    foreach(_encode, RunMaps.runs(needs)) # fail now rather than when the plan is saved
    foreach(_encode, values(groups))
    rng = Xoshiro(seed)
    fillers = Any[first(p) for p in surrounding]
    info = _read_needs(needs, Set(strategy.copied), Set(fillers))
    ncopies(c) = control_copies isa Integer ? Int(control_copies) :
        Int(get(control_copies, c, get(control_copies, info.control_role[c], 1)))
    capacity = count(strategy.allowed)

    replicated = strategy.replicates isa ReplicatePlates
    items = replicated ? [filter(n -> !haskey(info.replicate_of, n), item) for item in info.items] : info.items
    replicates = Dict{Any,Vector{Any}}() # original => replicate nodes
    for (copy_, original) in info.replicate_of
        push!(get!(replicates, original, Any[]), copy_)
    end
    foreach(sort_ -> sort!(sort_; by = _nodekey), values(replicates))

    keyof(item) = begin
        ks = unique(get(groups, n, nothing) for n in item if haskey(groups, n))
        length(ks) <= 1 || throw(ArgumentError("runs $(item) must stay together but are in different groups"))
        isempty(ks) ? nothing : only(ks)
    end
    itemkeys = [keyof(item) for item in items]

    plates = PlateMap{Any}[]
    labels = String[]
    plate_groups = Any[]
    blocks = Matrix{Int}[]
    origin = Dict{Any,Any}()
    sample_plate = Dict{Any,Int}()
    plate_copies = Dict{Any,Vector{Any}}[]
    cache = Dict{Any,Any}()
    number = 0

    function add_plate!(occupant, block, copies, key, label)
        p = length(plates) + 1
        for n in skipmissing(occupant)
            if !haskey(origin, n)
                sample_plate[n] = p
                origin[n] = n
            end
        end
        _fill_surrounding!(occupant, block, surrounding, p, name_copy, origin)
        push!(plates, PlateMap{Any}(.!ismissing.(occupant) .| strategy.allowed, occupant))
        push!(labels, label)
        push!(plate_groups, key)
        push!(blocks, block)
        push!(plate_copies, copies)
    end

    function fill_new(parts, cache_)
        occupant, block, copies, from = _fill_plate(parts, info, ncopies, strategy, length(plates) + 1,
            name_copy, cache_, rng)
        merge!(origin, from)
        return occupant, block, copies
    end

    # Replicate plate `r` with the wells of the first: each run is replaced by its `r`th replicate, or
    # its well is left empty.
    function copy_plate(occupant, block, copies, r)
        p = length(plates) + 1
        renamed = Dict{Any,Any}()
        newcopies = Dict{Any,Vector{Any}}()
        for (c, names) in copies
            newcopies[c] = [name_copy(c, p, k) for k in eachindex(names)]
            for (old, new) in zip(names, newcopies[c])
                renamed[old] = new
                origin[new] = c
            end
        end
        out = Matrix{Union{Missing,Any}}(missing, size(occupant))
        for I in CartesianIndices(occupant)
            (block[I] == 0 || ismissing(occupant[I])) && continue
            n = occupant[I]
            if haskey(renamed, n)
                out[I] = renamed[n]
            elseif length(get(replicates, n, ())) >= r - 1
                out[I] = replicates[n][r-1]
            end
        end
        return out, copy(block), newcopies
    end

    for key in unique(itemkeys)
        members = items[findall(isequal(key), itemkeys)]
        for parts in _plan_group(members, info, ncopies, capacity)
            number += 1
            if !replicated
                add_plate!(fill_new(parts, cache)..., key, "p$number")
                continue
            end
            every = reduce(vcat, (p.samples for p in parts); init = Any[])
            total = 1 + maximum(n -> length(get(replicates, n, ())), every; init = 0)
            first_plate = fill_new(parts, Dict{Any,Any}())
            saved = (copy(first_plate[1]), first_plate[2], first_plate[3])
            add_plate!(first_plate..., key, "p$(number)_r1")
            for r in 2:total
                if strategy.replicates.same_layout
                    add_plate!(copy_plate(saved..., r)..., key, "p$(number)_r$r")
                else
                    rparts = [_Part(Any[replicates[n][r-1] for n in part.samples
                                        if length(get(replicates, n, ())) >= r - 1], part.controls)
                              for part in parts]
                    add_plate!(fill_new(rparts, Dict{Any,Any}())..., key, "p$(number)_r$r")
                end
            end
        end
    end

    planned = _planned_map(needs, info, strategy, sample_plate, plate_copies, origin)
    return PlatePlan(needs, planned, plates, labels, plate_groups, blocks, origin, strategy, Int(seed),
        string(pkgversion(@__MODULE__)))
end

function _fill_surrounding!(occupant, blocks, surrounding, plate, name_copy, origin)
    ordered = sort(collect(surrounding); by = p -> last(p) === :unused)
    count(p -> last(p) === :unused, ordered) <= 1 || throw(ArgumentError("only one run can fill every unused well"))
    for (node, wells) in ordered
        k = 0
        for I in CartesianIndices(occupant)
            (ismissing(occupant[I]) && blocks[I] == 0 && (wells === :unused || wells[I])) || continue
            k += 1
            name = name_copy(node, plate, k)
            occupant[I] = name
            origin[name] = node
        end
    end
end

# Point every link at the runs of the same plate.
function _planned_map(needs, info, strategy, sample_plate, plate_copies, origin)
    planned = RunMap()
    foreach(n -> RunMaps.add_run!(planned, n), keys(origin))
    meta(a, b, role) = (m = RunMaps.edge_metadata(needs, a, b, role); m === nothing || isempty(m) ? nothing : m)
    control_link!(node, source, plate) = for (c, role) in get(info.control_links, source, ())
        haskey(plate_copies[plate], c) || continue
        for name in plate_copies[plate][c]
            RunMaps.link!(planned, node, name, role; metadata = meta(source, c, role))
        end
    end
    for (node, plate) in sample_plate
        # A replicate with no control links of its own takes those of its original.
        source = haskey(info.control_links, node) ? node : get(info.replicate_of, node, node)
        control_link!(node, source, plate)
    end
    for (plate, copies) in enumerate(plate_copies), (control, names) in copies, name in names
        control_link!(name, control, plate)
    end
    for e in RunMaps.edges(needs)
        e.relation_type in strategy.copied && continue
        haskey(sample_plate, e.run) && haskey(sample_plate, e.linked_run) &&
            RunMaps.link!(planned, e.run, e.linked_run, e.relation_type; metadata = meta(e.run, e.linked_run, e.relation_type))
    end
    return planned
end

"""
    DataFrame(plan::PlatePlan)

One row per filled well: `plate`, `label`, `well`, `row`, `col`, `node`, `source` (the input node),
`role` and `block`.
"""
function DataFrame(plan::PlatePlan)
    copied = Set(plan.strategy.copied)
    control_role = Dict{Any,Symbol}(e.linked_run => e.relation_type for e in RunMaps.edges(plan.needs) if e.relation_type in copied)
    out = DataFrame(plate = Int[], label = String[], well = String[], row = Int[], col = Int[],
        node = Any[], source = Any[], role = Symbol[], block = Int[])
    for (p, pm) in enumerate(plan.plates)
        names = wellnames(pm.wells)
        for I in CartesianIndices(pm.occupant)
            n = pm.occupant[I]
            ismissing(n) && continue
            source = plan.origin[n]
            role = get(control_role, source, plan.blocks[p][I] == 0 ? :surrounding : :sample)
            push!(out, (p, plan.labels[p], names[I], I[1], I[2], n, source, role, plan.blocks[p][I]))
        end
    end
    return out
end

"""
    plate_scene(plan::PlatePlan, i; kwargs...)

Draw plate `i` of a plan with its control roles outlined.
"""
plate_scene(plan::PlatePlan, i::Integer; kwargs...) =
    plate_scene(plan.plates[i], plan.planned; title = plan.labels[i], kwargs...)
