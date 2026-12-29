# The shared check of an action list: whether a compiled protocol delivers the design within the
# limits of the instrument. See "Writing a compiler with an action list" in Pourfecto/docs/src/manual/instruments.md.

"""
    channel_count(config::Configuration) -> Int

The number of independent channels a compiler can address on `config`: the channels of its head, or
the `"n_channels"` setting when that is larger (the four-channel Nimbus describes one channel and
sets `"n_channels"` to 4).
"""
channel_count(config::Configuration) = max(length(aspirate_channels(head(config))),Int(get(settings(config),"n_channels",1)))

# The (limits, capacity) of a channel in µL. A channel beyond those of the head shares the first one.
function channel_limits(config::Configuration,channel::Integer)
    h = head(config)
    ch = min(channel,length(aspirate_channels(h)))
    capacity = ustrip(u"µL",aspirate_channels(h)[ch].capacity)
    p_asp = findfirst(aspirate_mask(h)[:,min(channel,size(aspirate_mask(h),2))])
    p_disp = findfirst(dispense_mask(h)[:,min(channel,size(dispense_mask(h),2))])
    (isnothing(p_asp) || isnothing(p_disp)) && throw(ArgumentError("channel $channel of $(CHESSCore.name(config)) has no piston"))
    asp = pistons(h)[p_asp]; disp = pistons(h)[p_disp]
    piston_dimension(asp) == :volume || throw(ArgumentError("the action list check handles volume pistons only"))
    (asp=ustrip.(u"µL",asp.asp),disp=ustrip.(u"µL",disp.disp),capacity=capacity)
end

"""
    check_step(config::Configuration, rows::AbstractDataFrame) -> Bool

The hook for hardware rules that depend on the instrument, such as the spacing of channels. An author
adds a method for the instrument of the configuration. `rows` holds the rows of one step of an
[`action_list`](@ref); the method returns `true` when the rows can happen at the same time. The default
method accepts everything.
"""
check_step(::Configuration,::AbstractDataFrame) = true

"""
    action_problems(actions, design, source, target, config; tolerance=0.1) -> Vector{String}

Everything wrong with an [`action_list`](@ref) as a protocol for `design` (source wells by target
wells, in µL) on `config`; an empty vector means the list is valid. It verifies that

- each aspirate and dispense is within the volume limits of the piston of its channel, the minimum
  volume included (a dispense to waste has no minimum), and that no channel holds more than its capacity;
- a channel dispenses no more than it holds and does not take up a second source before a tip change,
  wash or flush has emptied it;
- the design is delivered: the volume that reaches each target well from each source well matches
  `design` to within `tolerance` µL. A dispense into labware that is not a target (the waste) is not
  delivery;
- the rows of every step pass [`check_step`](@ref), and no channel acts twice in a step.

`source` and `target` are the labware the design was built for.
"""
function action_problems(actions::DataFrame,design::AbstractMatrix{<:Real},source::Vector{<:Labware},target::Vector{<:Labware},config::Configuration;tolerance::Real=0.1)
    validate_actions(actions)
    problems = String[]
    src_wells = vcat(well_names.(source)...)
    tgt_wells = vcat(well_names.(target)...)
    size(design) == (length(src_wells),length(tgt_wells)) || throw(ArgumentError("the design is $(size(design,1)) x $(size(design,2)) but the labware hold $(length(src_wells)) source and $(length(tgt_wells)) target wells"))
    src_index = Dict(w => i for (i,w) in enumerate(src_wells))
    tgt_index = Dict(w => j for (j,w) in enumerate(tgt_wells))
    n_channels = channel_count(config)

    delivered = zeros(length(src_wells),length(tgt_wells))
    content = Dict{Int,Dict{Int,Float64}}() # channel => source well => µL
    held(c) = sum(values(get(content,c,Dict{Int,Float64}())),init=0.0)

    order = sortperm(actions.step) # stable: rows of a step keep the order they were added in
    for rows in groupby(actions[order,:],:step)
        step = first(rows.step)
        check_step(config,DataFrame(rows)) || push!(problems,"step $step: the rows break a hardware rule of $(CHESSCore.name(config))")
        allunique(rows.channel) || push!(problems,"step $step: a channel acts more than once")
        for r in eachrow(rows)
            c = r.channel
            where_ = "step $step, channel $c"
            if c > n_channels
                push!(problems,"$where_: $(CHESSCore.name(config)) has $n_channels channels")
                continue
            end
            lim = channel_limits(config,c)
            cont = get!(content,c,Dict{Int,Float64}())
            if r.kind in (:tip_change,:wash,:flush)
                empty!(cont)
            elseif r.kind == :aspirate
                loc = (r.labware,r.well)
                s = get(src_index,loc,nothing)
                if isnothing(s)
                    push!(problems,"$where_: aspirate from $(loc[1]) $(loc[2]), which is not a source well")
                    continue
                end
                lim.asp[1] - 1e-9 <= r.volume <= lim.asp[2] + 1e-9 || push!(problems,"$where_: aspirate of $(r.volume) µL is outside the piston range $(lim.asp[1]) to $(lim.asp[2]) µL")
                if !isempty(cont) && held(c) > tolerance && !haskey(cont,s)
                    push!(problems,"$where_: aspirate from $(loc[1]) $(loc[2]) into a channel still holding liquid from another source")
                end
                cont[s] = get(cont,s,0.0) + r.volume
                held(c) <= lim.capacity + 1e-9 || push!(problems,"$where_: the channel holds $(held(c)) µL, over its capacity of $(lim.capacity) µL")
            else # dispense
                t = get(tgt_index,(r.labware,r.well),nothing)
                # a discharge to waste has no accuracy to protect, so only the maximum applies there
                min_disp = isnothing(t) ? 0.0 : lim.disp[1]
                min_disp - 1e-9 <= r.volume <= lim.disp[2] + 1e-9 || push!(problems,"$where_: dispense of $(r.volume) µL is outside the piston range $(min_disp) to $(lim.disp[2]) µL")
                total = held(c)
                if r.volume > total + tolerance
                    push!(problems,"$where_: dispense of $(r.volume) µL from a channel holding $(round(total,digits=3)) µL")
                end
                share = total > 0 ? min(r.volume,total) / total : 0.0
                for (s,v) in cont
                    isnothing(t) || (delivered[s,t] += v * share)
                    cont[s] = v * (1 - share)
                end
            end
        end
    end

    for s in axes(design,1), t in axes(design,2)
        if abs(delivered[s,t] - design[s,t]) > tolerance
            push!(problems,"design: $(src_wells[s][1]) $(src_wells[s][2]) to $(tgt_wells[t][1]) $(tgt_wells[t][2]) should receive $(round(design[s,t],digits=3)) µL but receives $(round(delivered[s,t],digits=3)) µL")
        end
    end
    return problems
end

action_problems(actions::DataFrame,design::DataFrame,source::Vector{<:Labware},target::Vector{<:Labware},config::Configuration;kwargs...) =
    action_problems(actions,Matrix(design),source,target,config;kwargs...)

"""
    check_actions(actions, design, source, target, config; tolerance=0.1) -> DataFrame

Like [`action_problems`](@ref), but throws an `ErrorException` listing the problems if there are any,
and returns `actions` otherwise.
"""
function check_actions(actions::DataFrame,design,source::Vector{<:Labware},target::Vector{<:Labware},config::Configuration;kwargs...)
    problems = action_problems(actions,design,source,target,config;kwargs...)
    isempty(problems) || error("the action list is not a valid protocol for the design:\n  " * join(first(problems,20),"\n  ") * (length(problems) > 20 ? "\n  ... and $(length(problems)-20) more" : ""))
    return actions
end
