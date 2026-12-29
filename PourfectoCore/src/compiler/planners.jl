# The two ready planners: one channel that aspirates once and dispenses many times, and a column of
# independent channels. Both return an action list. See "Writing a compiler with an action list" in Pourfecto/docs/src/manual/instruments.md.

"""
    transfer_rows(design, sources, targets) -> DataFrame

Flatten `design` (source wells by target wells, in µL) into one row per nonzero transfer, located by
the names of labware and wells (see [`action_list`](@ref)). The columns are `"Source Labware ID"`,
`"Source Position ID"`, `"Volume (uL)"`, `"Destination Labware ID"`, `"Destination Position ID"` and
`"Destination Kind"` (the kind of the target labware, which gives the row spacing of a head).
"""
function transfer_rows(design::AbstractMatrix{<:Real},sources::Vector{<:Labware},targets::Vector{<:Labware})
    src = vcat(well_names.(sources)...)
    tgt = vcat(well_names.(targets)...)
    size(design) == (length(src),length(tgt)) || throw(ArgumentError("the design is $(size(design,1)) x $(size(design,2)) but the labware hold $(length(src)) source and $(length(tgt)) target wells"))
    tgt_kind = vcat([fill(kindname(l),length(l)) for l in targets]...)
    rows = [(s,t) for t in axes(design,2) for s in axes(design,1) if design[s,t] > 0]
    sort!(rows,by=first) # by source well, then target well in column-major order
    return DataFrame("Source Labware ID"=>[src[s][1] for (s,t) in rows],"Source Position ID"=>[src[s][2] for (s,t) in rows],
        "Volume (uL)"=>[Float64(design[s,t]) for (s,t) in rows],
        "Destination Labware ID"=>[tgt[t][1] for (s,t) in rows],"Destination Position ID"=>[tgt[t][2] for (s,t) in rows],
        "Destination Kind"=>[tgt_kind[t] for (s,t) in rows])
end
transfer_rows(design::DataFrame,sources,targets) = transfer_rows(Matrix(design),sources,targets)

# (labware name, well) of the reserved waste fixture of a configuration, or nothing.
function waste_well(config::Configuration)
    i = findfirst(r -> r.waste,reserved(config))
    isnothing(i) && return nothing
    only(well_names(reserved(config)[i].labware))
end

# Shared volume settings of the planners: the capacity (the smaller of the channel and its piston), the
# capacity left for liquid after the buffers, the smallest volume of a shot and the largest.
function planner_volumes(config::Configuration,volume_precision::Int,aspirate_buffer::Real,dead_volume_buffer::Real)
    lim = channel_limits(config,1)
    aspirate_buffer >= 0 && dead_volume_buffer >= 0 || throw(ArgumentError("the aspirate buffer and the dead volume must not be negative"))
    reserved_volume = aspirate_buffer + dead_volume_buffer + 0.5 * 10.0^(-volume_precision)
    capacity = min(lim.capacity,lim.asp[2])
    reserved_volume < capacity || throw(ArgumentError("the buffers and the rounding margin ($reserved_volume µL) must be less than the capacity of the channel ($capacity µL)"))
    return (capacity=capacity,effective=capacity - reserved_volume,minimum=lim.disp[1],shot_limit=lim.disp[2])
end

function planner_waste(config::Configuration,waste,dead_volume_buffer::Real,who::AbstractString)
    dead_volume_buffer > 0 || return nothing
    w = isnothing(waste) ? waste_well(config) : waste
    isnothing(w) && throw(ArgumentError("$who: a dead volume of $dead_volume_buffer µL is blown out to waste, but $(CHESSCore.name(config)) reserves no waste fixture; pass waste=(labware name, well) or dead_volume_buffer=0"))
    return (String(w[1]),String(w[2]))
end

function check_tip_policy(tip_policy::Symbol)
    tip_policy in (:tip_change,:wash) || throw(ArgumentError("tip_policy must be :tip_change or :wash, got :$tip_policy"))
end

# The action that clears a channel before it takes up a new source.
clearing_action(tip_policy::Symbol) = tip_policy == :wash ? :wash : :tip_change

"""
    plan_single_channel(design, sources, targets, config; max_tip_use, batch_ordering=:greedy,
                        volume_precision=1, aspirate_buffer=0, dead_volume_buffer=0, waste=nothing,
                        tip_policy=:tip_change, polish_clustering=false) -> DataFrame

The planner of one channel that aspirates once and dispenses many times, built on the batching of the
Nimbus. Returns an [`action_list`](@ref) for `design` (source wells by target wells, in µL) on channel 1
of `config`.

For each source well, the transfers are split to fit the capacity of the channel
([`split_oversized`](@ref), which respects the minimum volume), packed into batches by distance
([`cluster_batches`](@ref), optionally [`polish_batches`](@ref)) and ordered within a batch
([`order_batch`](@ref)). A batch is one aspirate followed by its dispenses. The volumes of a batch are
rounded to `volume_precision` decimals so that they sum exactly to the aspirate volume less
`aspirate_buffer`.

- `max_tip_use`: aspirations after which the tip is refreshed; the setting `"max_tip_use"` of `config`
  by default, and never when absent.
- `dead_volume_buffer`: µL left in the tip after the last dispense of a batch and discarded to `waste`
  (a dispense into the waste labware, `(labware name, well)`; the reserved waste fixture of `config` by
  default) before the next aspirate under the same tip. Zero turns blowouts off.
- `tip_policy`: `:tip_change` changes the tip when the source changes or after `max_tip_use`
  aspirations; `:wash` washes instead. The first source of a protocol needs neither.
"""
function plan_single_channel(design,sources::Vector{<:Labware},targets::Vector{<:Labware},config::Configuration;
    max_tip_use::Integer=Int(get(settings(config),"max_tip_use",typemax(Int) ÷ 2)),batch_ordering::Symbol=:greedy,
    volume_precision::Int=1,aspirate_buffer::Real=0.0,dead_volume_buffer::Real=0.0,waste=nothing,
    tip_policy::Symbol=:tip_change,polish_clustering::Bool=false,polish_max_iterations::Int=1000)
    check_tip_policy(tip_policy)
    vol = planner_volumes(config,volume_precision,aspirate_buffer,dead_volume_buffer)
    waste_ = planner_waste(config,waste,dead_volume_buffer,"plan_single_channel")
    df = transfer_rows(design,sources,targets)

    source_keys = Tuple{String,String}[]
    groups = Dict{Tuple{String,String},Vector{Int}}()
    for r in 1:nrow(df)
        key = (df[r,"Source Labware ID"],df[r,"Source Position ID"])
        haskey(groups,key) || (groups[key] = Int[]; push!(source_keys,key))
        push!(groups[key],r)
    end

    batches = Vector{DispenseItem}[]
    batch_sources = Tuple{String,String}[]
    for key in source_keys
        items = [DispenseItem(r,well_position(df[r,"Destination Position ID"]),df[r,"Volume (uL)"]) for r in groups[key]]
        clustered = cluster_batches(split_oversized(items,min(vol.effective,vol.shot_limit);minimum=vol.minimum),vol.effective)
        polished = polish_clustering ? polish_batches(clustered,vol.effective;max_iterations=polish_max_iterations) : clustered
        for b in polished
            push!(batches,order_batch(b,batch_ordering))
            push!(batch_sources,key)
        end
    end
    flags = tip_change_flags(batch_sources,max_tip_use)

    actions = action_list()
    step = 0
    n = length(batches)
    for i in 1:n
        has_blowout = !isnothing(waste_) && i < n && flags[i+1] == 0
        raw = [item.volume for item in batches[i]]
        rounded = round_with_exact_sum(has_blowout ? vcat(raw,dead_volume_buffer) : raw,volume_precision)
        aspirate_volume = sum(rounded) + aspirate_buffer
        aspirate_volume <= vol.capacity + 1e-9 || throw(ArgumentError("plan_single_channel: rounded aspirate volume $aspirate_volume µL exceeds the channel capacity $(vol.capacity) µL"))
        if i == 1 && tip_policy == :tip_change
            push_action!(actions,step += 1,:tip_change,1)
        elseif i > 1 && flags[i] == 1
            push_action!(actions,step += 1,clearing_action(tip_policy),1)
        end
        push_action!(actions,step += 1,:aspirate,1;labware=batch_sources[i][1],well=batch_sources[i][2],volume=aspirate_volume)
        for (k,item) in enumerate(batches[i])
            push_action!(actions,step += 1,:dispense,1;labware=df[item.col,"Destination Labware ID"],well=df[item.col,"Destination Position ID"],volume=rounded[k])
        end
        has_blowout && push_action!(actions,step += 1,:dispense,1;labware=waste_[1],well=waste_[2],volume=rounded[end])
    end
    return actions
end

"""
    compute_shared_windows(items, n_channels, labware_id, dest_kind, spacing) -> Vector{DispenseWindow}

Like [`compute_dispense_windows`](@ref) for one source that every channel draws from: any channel can
take any item, so `items` (the already split [`DispenseItem`](@ref)s of the source for one destination
labware) are grouped into the fewest simultaneous windows, each with at most one item per channel at
`offset + (channel-1)*spacing`. Greedy, per column, like its counterpart.
"""
function compute_shared_windows(items::Vector{DispenseItem},n_channels::Integer,labware_id::AbstractString,dest_kind::Symbol,spacing::Integer)
    windows = DispenseWindow[]
    for col in sort(unique(it.position[2] for it in items))
        pending = [it for it in items if it.position[2] == col]
        while !isempty(pending)
            offsets = unique(it.position[1] - (c-1)*spacing for it in pending for c in 1:n_channels)
            best_offset = 0; best = Tuple{Int,Int}[] # (channel, index into pending)
            for offset in offsets
                hits = Tuple{Int,Int}[]
                for c in 1:n_channels
                    row = offset + (c-1)*spacing
                    k = findfirst(it -> it.position[1] == row,pending)
                    isnothing(k) || push!(hits,(c,k))
                end
                length(hits) > length(best) && ((best_offset, best) = (offset, hits))
            end
            push!(windows,DispenseWindow(labware_id,dest_kind,col,best_offset,[(c,pending[k]) for (c,k) in best]))
            deleteat!(pending,sort([k for (c,k) in best]))
        end
    end
    return windows
end

# Turn the ordered windows of one group into actions, one step per wave: blowouts, tip changes or
# washes, aspirates, then the dispenses of a window. Rewrites assemble_windows of the four-channel
# Nimbus, which writes its wide CSV, to produce the action list.
function windows_to_actions!(actions::DataFrame,step::Int,ordered_windows::Vector{DispenseWindow},df::DataFrame,
    source_keys_by_channel::Dict{Int,Tuple{String,String}},used::Set{Int},vol,waste_,dead_volume_buffer::Real,
    volume_precision::Int,aspirate_buffer::Real,max_tip_use::Int,tip_policy::Symbol,n_channels::Integer,synchronize_reloads::Bool)

    channels = [c for c in 1:n_channels if haskey(source_keys_by_channel,c) && !isempty(channel_event_sequence(ordered_windows,c))]
    channel_items = Dict{Int,Vector{Tuple{Int,DispenseItem}}}(c=>channel_event_sequence(ordered_windows,c) for c in channels)
    cycles,trigger_window,disposal = compute_synchronized_cycles(ordered_windows,channels,channel_items,vol.effective;synchronized=synchronize_reloads)
    insert_blowouts = !isnothing(waste_)
    cdata = Dict{Int,Any}(c=>channel_cycle_data(cycles[c],source_keys_by_channel[c],vol.capacity,volume_precision,insert_blowouts,dead_volume_buffer,aspirate_buffer,max_tip_use) for c in channels)

    channels_starting_at = Dict{Int,Vector{Tuple{Int,Int}}}()
    for c in channels, (ci,w_idx) in enumerate(trigger_window[c])
        push!(get!(channels_starting_at,w_idx,Tuple{Int,Int}[]),(c,ci))
    end

    locate(c,k) = begin
        cum = 0
        for (ci,cyc) in enumerate(cycles[c])
            k <= cum + length(cyc) && return ci,k - cum
            cum += length(cyc)
        end
        error("windows_to_actions!: progress index out of range for channel $c")
    end

    progress = zeros(Int,n_channels)
    for (w_idx,w) in enumerate(ordered_windows)
        starts = get(channels_starting_at,w_idx,Tuple{Int,Int}[])
        if !isempty(starts)
            blowouts = [(c,cdata[c][ci-1].rounded[end]) for (c,ci) in starts if ci > 1 && cdata[c][ci-1].has_trailing_blowout]
            if !isempty(blowouts)
                step += 1
                for (c,v) in blowouts
                    push_action!(actions,step,:dispense,c;labware=waste_[1],well=waste_[2],volume=v)
                end
            end
            clears = [c for (c,ci) in starts if ci == 1 || cdata[c][ci].tip_change == 1]
            # the first load of a channel needs a clean tip but, when washing, no wash
            clears = [c for c in clears if tip_policy == :tip_change || c in used]
            if !isempty(clears)
                step += 1
                for c in clears
                    push_action!(actions,step,clearing_action(tip_policy),c)
                end
            end
            step += 1
            for (c,ci) in starts
                key = source_keys_by_channel[c]
                push_action!(actions,step,:aspirate,c;labware=key[1],well=key[2],volume=cdata[c][ci].aspirate_volume)
                push!(used,c)
            end
        end
        step += 1
        for (c,it) in w.active
            progress[c] += 1
            ci,within = locate(c,progress[c])
            push_action!(actions,step,:dispense,c;labware=w.labware_id,well=df[it.col,"Destination Position ID"],volume=cdata[c][ci].rounded[within])
        end
    end
    return step
end

"""
    plan_channels(design, sources, targets, config; row_spacing, n_channels=channel_count(config),
                  shared=[], slotting=nothing, channel_order=nothing, max_tip_use,
                  tip_policy=:tip_change, volume_precision=1, aspirate_buffer=0, dead_volume_buffer=0,
                  waste=nothing, synchronize_reloads=true) -> DataFrame

The planner of a column of independent channels, generalized from the four-channel Nimbus. Returns an
[`action_list`](@ref) for `design` (source wells by target wells, in µL). A source runs on one channel for
a whole tip session; with more sources than channels the sources form groups that run one after
another ([`group_reagents`](@ref)), each group with its channel order from [`best_channel_order`](@ref)
(every order up to four channels, a local search above). Within a group, the demand of all channels for
one target labware is pooled into the fewest simultaneous dispenses ([`compute_dispense_windows`](@ref)),
the windows are put in a short tour ([`order_windows`](@ref)), and reloads are synchronized across
channels ([`compute_synchronized_cycles`](@ref)).

The author sets

- `row_spacing`: the number of well rows between neighboring channels for a target labware, an integer or a
  function of the kind of the labware (a `Symbol`, see [`kindname`](@ref)). Required: it is a fact of the head.
- `shared`: sources that every channel draws from instead of one channel each, given as
  `(labware name, well)` pairs. A shared source runs as a group of its own and its demand is spread over
  all channels.
- `channel_order`: an explicit list of all sources as `(labware name, well)` pairs; consecutive runs of
  `n_channels` are groups and position in a run is the channel. By default groups and channels
  are chosen to need the fewest dispenses. A `slotting` fixes the order of sources by their position on the
  deck instead, so that channels follow tube positions.
- `tip_policy`: `:tip_change` or `:wash` for the channel before a new source or after `max_tip_use`
  aspirations (the setting `"max_tip_use"` of `config`, never when absent).
- `volume_precision`, `aspirate_buffer`, `dead_volume_buffer` and `waste`, as in
  [`plan_single_channel`](@ref).

Other behavior needs the author's own planner. The hardware rules of an instrument are checked by
[`check_step`](@ref).
"""
function plan_channels(design,sources::Vector{<:Labware},targets::Vector{<:Labware},config::Configuration;
    row_spacing::Union{Integer,Function},n_channels::Integer=channel_count(config),shared=Tuple{String,String}[],
    slotting::Union{Nothing,SlottingDict}=nothing,channel_order::Union{Nothing,AbstractVector}=nothing,
    max_tip_use::Integer=Int(get(settings(config),"max_tip_use",typemax(Int) ÷ 2)),tip_policy::Symbol=:tip_change,
    volume_precision::Int=1,aspirate_buffer::Real=0.0,dead_volume_buffer::Real=0.0,waste=nothing,
    synchronize_reloads::Bool=true,reload_weight::Real=8.0)
    check_tip_policy(tip_policy)
    n_channels <= channel_count(config) || throw(ArgumentError("plan_channels: $n_channels channels requested but $(CHESSCore.name(config)) has $(channel_count(config))"))
    spacing = row_spacing isa Integer ? (_ -> row_spacing) : row_spacing
    vol = planner_volumes(config,volume_precision,aspirate_buffer,dead_volume_buffer)
    waste_ = planner_waste(config,waste,dead_volume_buffer,"plan_channels")
    df = transfer_rows(design,sources,targets)
    shared_keys = Set((String(a),String(b)) for (a,b) in shared)

    source_keys = Tuple{String,String}[]
    rows_of = Dict{Tuple{String,String},Vector{Int}}()
    for r in 1:nrow(df)
        key = (df[r,"Source Labware ID"],df[r,"Source Position ID"])
        haskey(rows_of,key) || (rows_of[key] = Int[]; push!(source_keys,key))
        push!(rows_of[key],r)
    end
    if !isnothing(slotting)
        slot_by_name = Dict(CHESSCore.name(l) => slot_position_order(slotting[l]) for l in keys(slotting))
        sort!(source_keys,by=key -> get(slot_by_name,key[1],("",0,0)))
    end
    unknown = setdiff(shared_keys,Set(source_keys))
    isempty(unknown) || throw(ArgumentError("plan_channels: shared sources $(collect(unknown)) are not sources of the design"))

    own = [k for k in source_keys if !(k in shared_keys)]
    demand(key) = reagent_demand(df,rows_of[key],vol.effective;minimum=vol.minimum,shot_limit=vol.shot_limit)

    # groups of own-channel sources, each in channel order
    groups = Vector{Tuple{String,String}}[]
    if !isnothing(channel_order)
        keys_ = [(String(a),String(b)) for (a,b) in channel_order]
        Set(keys_) == Set(own) && length(keys_) == length(own) || throw(ArgumentError("plan_channels: channel_order must list each non-shared source (labware name, well) exactly once"))
        groups = [keys_[i:min(i+n_channels-1,end)] for i in 1:n_channels:length(keys_)]
    elseif !isempty(own)
        demands = [demand(k) for k in own]
        volumes = [sum(df[rows_of[k],"Volume (uL)"]) for k in own]
        idx_groups = length(own) <= n_channels ? [collect(1:length(own))] :
            group_reagents(demands,volumes,n_channels,vol.effective;reload_weight,row_spacing=spacing)
        for g in idx_groups
            order,_ = best_channel_order(demands,g,n_channels;row_spacing=spacing)
            push!(groups,own[order])
        end
    end

    actions = action_list()
    step = 0
    used = Set{Int}()
    for g in groups
        by_dest = Dict{Tuple{String,Symbol},Dict{Int,Vector{DispenseItem}}}()
        dest_order = Tuple{String,Symbol}[]
        for (c,key) in enumerate(g), (dest,items) in demand(key)
            haskey(by_dest,dest) || (by_dest[dest] = Dict{Int,Vector{DispenseItem}}(); push!(dest_order,dest))
            by_dest[dest][c] = items
        end
        windows = DispenseWindow[]
        for dest in dest_order
            append!(windows,order_windows(compute_dispense_windows(by_dest[dest],n_channels,dest[1],dest[2],spacing(dest[2]))))
        end
        step = windows_to_actions!(actions,step,windows,df,Dict(c=>k for (c,k) in enumerate(g)),used,vol,waste_,dead_volume_buffer,
            volume_precision,aspirate_buffer,Int(max_tip_use),tip_policy,n_channels,synchronize_reloads)
    end
    for key in source_keys
        key in shared_keys || continue
        windows = DispenseWindow[]
        for (dest,items) in demand(key)
            append!(windows,order_windows(compute_shared_windows(items,n_channels,dest[1],dest[2],spacing(dest[2]))))
        end
        step = windows_to_actions!(actions,step,windows,df,Dict(c=>key for c in 1:n_channels),used,vol,waste_,dead_volume_buffer,
            volume_precision,aspirate_buffer,Int(max_tip_use),tip_policy,n_channels,synchronize_reloads)
    end
    return actions
end
