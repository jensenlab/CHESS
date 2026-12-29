
function all_unique_labware_names(sources::Vector{<:Labware},targets::Vector{<:Labware})
    all_labware_names = vcat(CHESSCore.name.(sources),CHESSCore.name.(targets))
    return allunique(all_labware_names)
end

"""
    unambiguous_labware_names(sources::Vector{<:Labware},targets::Vector{<:Labware})

Like `all_unique_labware_names`, but permits a labware name to appear in both `sources`
and `targets` (an in-place transfer). Still rejects a name repeated *within* `sources` alone, or
*within* `targets` alone, since that's always ambiguous regardless of in-place mode.
"""
function unambiguous_labware_names(sources::Vector{<:Labware},targets::Vector{<:Labware})
    return allunique(CHESSCore.name.(sources)) && allunique(CHESSCore.name.(targets))
end

"""
    same_well_pairs(source_labware::Vector{<:Labware},target_labware::Vector{<:Labware})

Index pairs `(s,t)` into `stocks(source_labware)`/`stocks(target_labware)` (equivalently, into the
`sources`/`targets` vectors `build_planning_model` operates on) whose wells are the exact same
physical well -- i.e. same labware name and same well name -- appearing in both the source and
target labware. Empty whenever no labware name is shared between `source_labware` and
`target_labware`.
"""
function same_well_pairs(source_labware::Vector{<:Labware},target_labware::Vector{<:Labware})
    src_wells = vcat(well_names.(source_labware)...)
    tgt_wells = vcat(well_names.(target_labware)...)
    pairs = Tuple{Int,Int}[]
    for (s,sw) in enumerate(src_wells)
        for (t,tw) in enumerate(tgt_wells)
            if sw == tw
                push!(pairs,(s,t))
            end
        end
    end
    return pairs
end

"""
    target_well_capacities(target_labware::Vector{<:Labware})

Physical well capacity (via `CHESSCore.wellcapacity`) for each well in
`target_labware`, in the same flattened order as `stocks(target_labware)`. Entries are `missing`
when the well's product doesn't define a capacity.
"""
function target_well_capacities(target_labware::Vector{<:Labware};unit=u"µL")
    wells = vcat(map(lw->vec(CHESSCore.wells(lw)),target_labware)...)
    return map(wells) do w
        cap = CHESSCore.wellcapacity(w)
        isnothing(cap) ? missing : ustrip(uconvert(unit,cap))
    end
end

"""
    planning_concentration(stock::CHESSCore.Stock, ingredient::CHESSCore.AbstractSolid)
    planning_concentration(stock::CHESSCore.Stock, ingredient::CHESSCore.Liquid)

Concentration of `ingredient` in `stock`, in the fixed convention the pourfecto planning
algorithm (`normalize_inputs`) needs: always `g/µL` for solids, always a dimensionless `percent` for
liquids -- regardless of the stock's own total quantity dimension. This is a different (and
narrower) contract than `CHESSCore.concentration`, which is dimension-aware (returns `percent`
whenever the ingredient's dimension matches the stock total's, a mass/volume-style ratio
otherwise) for the dataframe "vc" format. `normalize_inputs` needs a single fixed unit per
ingredient kind so `S[:,c]./normfactor` is always convertible to `µL^-1`; using
`CHESSCore.concentration` directly here breaks that for stocks whose total shares a solid
ingredient's dimension (e.g. a `Mixture`), where it returns `percent` instead of `g/µL`.
"""
function planning_concentration(stock::CHESSCore.Stock,ingredient::CHESSCore.AbstractSolid)
    ingredient in stock || return 0*u"g/µL"
    quant = solids(stock)[ingredient]/CHESSCore.quantity(stock)
    if !isa(quant,Unitful.Density)
        return convert(u"g/µL",quant,ingredient) # molar concentration issue
    else
        return uconvert(u"g/µL",quant)
    end
end

"""
    planning_concentration(stock::CHESSCore.Mixture, ingredient::CHESSCore.AbstractSolid)

Mass fraction of `ingredient` in a powder `Mixture`, expressed as `g/mg` so that `normalize_inputs`
can express it per milligram of the source, the planning unit of a powder source (see
[`amount_unit`](@ref)).
"""
function planning_concentration(stock::CHESSCore.Mixture,ingredient::CHESSCore.AbstractSolid)
    ingredient in stock || return 0*u"g/mg"
    return uconvert(u"g/mg",solids(stock)[ingredient]/CHESSCore.quantity(stock))
end

function planning_concentration(stock::CHESSCore.Stock,ingredient::CHESSCore.Liquid)
    ingredient in stock || return 0*u"percent"
    return uconvert(u"percent",liquids(stock)[ingredient]/CHESSCore.quantity(stock))
end

"""
    planning_concentration(stock::CHESSCore.Stock, ingredient::CHESSCore.Strain)

`CHESSCore.concentration` is unambiguous for organisms: `Biomass` (`OD*mL`) never shares a stock's
plain Mass/Volume total dimension, so it always takes the cross-dimension ratio branch and
deterministically returns plain `OD` -- already the fixed unit `normalize_inputs` needs. This
method still forces the unit explicitly, for symmetry with the `Solid`/`Liquid` cases above.
"""
function planning_concentration(stock::CHESSCore.Stock,ingredient::CHESSCore.Strain)
    ingredient in stock || return 0*u"OD"
    return uconvert(u"OD",CHESSCore.concentration(stock,ingredient))
end

"""
    amount_unit(s::CHESSCore.Stock)

The unit in which the planner counts the amount drawn from `s`: milligrams (`u"mg"`) for a powder
`Mixture`, which is weighed, and microliters (`u"µL"`) for every other stock, which is measured by
volume. Milligrams keep the numbers of a weighed amount on the same scale as microliters, so
`min_vol_threshold` and the rounding of planned transfers apply to both.
"""
amount_unit(::CHESSCore.Stock) = u"µL"
amount_unit(::CHESSCore.Mixture) = u"mg"

"""
    amount_dimension(s::CHESSCore.Stock) -> Symbol

`:mass` for a powder `Mixture` and `:volume` for every other stock; the dimension a [`Piston`](@ref)
must have ([`piston_dimension`](@ref)) to draw from `s`.
"""
amount_dimension(s::CHESSCore.Stock) = amount_unit(s) == u"mg" ? :mass : :volume

# concentration of one component of a source per one planning unit of that source, relative to the
# normalization factor of the component. Zero stays zero without a unit conversion, because a
# component that a source does not hold carries a unit that cannot convert to the source's unit
# (the percent of an absent liquid in a powder mixture, for example).
function per_unit_amount(conc,normfactor,unit)
    iszero(ustrip(conc)) && return 0.0
    return ustrip(uconvert(inv(unit),conc/normfactor))
end

function normalize_inputs(sources::Vector{<:CHESSCore.Stock},targets::Vector{<:CHESSCore.Stock})

    chems = union(all_components(sources),all_components(targets))
    ns = length(sources)
    nt=length(targets)
    nc = length(chems)
    S = [planning_concentration(s,c) for s in sources, c in chems]
    T = [quantity(t,c) for t in targets, c in chems]
    units = amount_unit.(sources)
    Sout = zeros(ns,nc)
    Tout = zeros(nt,nc)
    for c in 1:nc
        normfactor = maximum(T[:,c])
        if ustrip(normfactor) == 0 # if all targets are zero (the gram unit is irrellevant)
            normfactor = maximum(quantity.(sources,(chems[c],))) # the normalization factor should be based on the maximum quantity in the sources 
        end
        for s in 1:ns
            Sout[s,c] = per_unit_amount(S[s,c],normfactor,units[s])
        end
        Tout[:,c] .= T[:,c] ./normfactor

    end 
    return Sout,Tout
end 






"""
    check_source_compatibility(sources, source_labware, configs; pinned=Int[])

Throw a `StockCompatibilityError` when a non-empty source can be drawn by none of `configs`, because no
configuration has a [`Piston`](@ref) of the dimension the source needs: a mass piston for a powder
`Mixture`, a volume piston for any other stock. `sources` are the flattened source stocks of
`source_labware`. Sources whose index is in `pinned` (in-place wells that stay where they are) are not
drawn at all and are skipped. Whether a compatible configuration can also reach the source's labware is
left to the scheduler.
"""
function check_source_compatibility(sources::Vector{<:CHESSCore.Stock},source_labware::Vector{<:Labware},configs::Vector{<:Configuration};pinned::AbstractVector{<:Integer}=Int[])
    dims = Set(piston_dimension(p) for c in configs for p in pistons(head(c)))
    wells = vcat(well_names.(source_labware)...)
    problems = String[]
    for s in eachindex(sources)
        sources[s] isa CHESSCore.Empty && continue
        s in pinned && continue
        amount_dimension(sources[s]) in dims && continue
        what = amount_dimension(sources[s]) == :mass ? "a powder, which must be weighed, and no configuration has a mass piston" : "a liquid, which must be measured by volume, and no configuration has a volume piston"
        push!(problems,"well $(wells[s][2]) of labware \"$(wells[s][1])\" holds $what")
    end
    isempty(problems) && return nothing
    throw(StockCompatibilityError("the instrument configurations cannot handle every source: " * join(problems,"; ") * ". Add a configuration that can, for example \"human\", which weighs powders and measures liquids."))
end

function total_quantity(stocks::Vector{<:CHESSCore.Stock},chem::CHESSCore.StockComponent)

    return sum(map(x->quantity(x,chem),stocks))
end


function input_balance(sources::Vector{<:CHESSCore.Stock},targets::Vector{<:CHESSCore.Stock})

    chems= union(all_components(sources),all_components(targets))
    balances= Dict{CHESSCore.StockComponent,Unitful.Quantity}()
    for chem in chems 

        balances[chem] = total_quantity(sources,chem) - total_quantity(targets,chem) 
     end 
    return balances 
end 


function check_inputs(sources::Vector{<:CHESSCore.Stock},targets::Vector{<:CHESSCore.Stock})

    balances = input_balance(sources,targets)
    shortages = filter(x-> ustrip(balances[x]) < 0,collect(keys(balances)))
    if length(shortages) > 0 
        bals = map(x-> balances[x],shortages)
        throw(ComponentShortageError("there is a shortage of the following components:",Dict(shortages .=> bals)))
    end 

    return nothing 
end

    
function update_priority(sources::Vector{<:CHESSCore.Stock},targets::Vector{<:CHESSCore.Stock},priority::PriorityDict)
    new_priority=PriorityDict()
    src_chems= all_components(sources)
    tgt_chems = all_components(targets)
        # Update priorities: priority increases with decreasing level

    # Level 0: All level 0 ingredeients are blocked from the design. They may not appear in the stock. 
    # Level 1+: All other ingredients are scheduled sequentially by priority. we allow slack for all nonzero priorities, where we try to minimize the slack for each ingredient and then constrain the slack for future priority levels. 
    # Level 2^(64)-1: Maximum allowable priority level, typically a solvent like water that we would use to back fill will be assigned maximum priority level. 
    for chem in keys(priority) 
        new_priority[chem] = priority[chem]
    end 


    for chem in component_to_string.(tgt_chems)
        if !in(chem,keys(new_priority))
            new_priority[chem]=UInt64(1)
        end 
    end 
    for chem in component_to_string.(src_chems)
        if !in(chem,keys(new_priority)) # if the user hasn't specified a source ingredient priority or included it in the targets (see above), assume it is priority 0. (These ingredients will be blocked, regardless of a discrete or continuous robot)
            new_priority[chem]=UInt64(0) 
        end 
    end 
    return new_priority 
end





function compute_flow_nodes(nodetype::Type{<:FlowNode},configs::Vector{<:Configuration},labware::Vector{<:Labware})
    combinations = vec(collect(Iterators.product(configs,labware)))
    node_info = map(x-> (Mask(head(x[1]),x[2]),x[1]),combinations)
    nodes = nodetype[]
    position_dict = Dict(
        AspNode => asp_positions,
        DispNode => disp_positions
    )

    for info in node_info
        mask = info[1]
        config = info[2]
        n_pistons = length(pistons(head(mask)))
        n_positions = prod(position_dict[nodetype](mask))
        for piston in 1:n_pistons 
            for position in 1:n_positions 
                node = nodetype(mask,config, piston,position)
                push!(nodes,node)
            end
        end
    end
    return nodes 
end 



function well_connections(node::FlowNode) 
    mask = node.mask 
    piston = node.piston 
    position = node.position 
    lw = labware(mask) 
    wellnames = vec(CHESSCore.name.(CHESSCore.wells(lw))) # the masks count wells column by column
    n_wells = length(wellnames)
    connections = Tuple{<:String,<:Integer}[]
    piston_channel_mask = node isa DispNode ? dispense_mask(head(mask)) : aspirate_mask(head(mask)) # aspirate/dispense may have different piston-channel connectivity (e.g. Tempest)
    channels_to_test = findall(x->x==true,piston_channel_mask[piston,:]) # which channels connect to the selected piston
    mask_type = asp
    if node isa DispNode
        mask_type = disp
    end
    for w in 1:n_wells 
        connecting_channels = map(x-> mask_type(mask)(w, position,x),channels_to_test)

        for c in eachindex(connecting_channels)
            if connecting_channels[c] # channels_to_test[c] connects to well w 
                push!(connections,(wellnames[w],channels_to_test[c]))
            end
        end 
    end 
    return map(x->(CHESSCore.name(lw),x...),connections) # a triple of the labware name, well name, and the channel index 
end 

function well_names(l::Labware)

    return map(x-> (CHESSCore.name(l),CHESSCore.name(x)),vec(CHESSCore.wells(l)))
end 

function compute_flow_connections(src_wells::Vector{Tuple{String,String}},tgt_wells::Vector{Tuple{String,String}},asp_nodes::Vector{AspNode},disp_nodes::Vector{DispNode})

    asp_connections = well_connections.(asp_nodes)

    asp_well_labware = map(y -> map(x-> x[[1,2]],y),asp_connections)
    disp_connections = well_connections.(disp_nodes) 
    disp_well_labware = map(y -> map(x-> x[[1,2]],y),disp_connections)

    src_well_connections = map(w-> findall(x-> in(w,x),asp_well_labware),src_wells)
    tgt_well_connections = map(w-> findall(x-> in(w,x),disp_well_labware),tgt_wells)

    S = length(src_well_connections)
    T = length(tgt_well_connections)

    flow_connections =[CartesianIndex{2}[] for s in 1:S , t in 1:T]

    for s in 1:S
        for t in 1:T
            for na in src_well_connections[s]
                for nd in tgt_well_connections[t]
                    asp_nodes[na].configuration === disp_nodes[nd].configuration || continue # routing is only meaningful within the same physical instrument -- a config mismatch is invalid regardless (see is_valid_flow) and their channel index spaces aren't comparable anyway

                    sw = asp_connections[na][findall(x-> x == src_wells[s],asp_well_labware[na])] # grab only connections that interact with our well of interest
                    s_chs = map(x->x[3],sw) # find the aspirate channel indices that facilitate that connection

                    tw = disp_connections[nd][findall(x-> x == tgt_wells[t],disp_well_labware[nd])]
                    t_chs = map(x->x[3],tw) # find the dispense channel indices that facilitate that connection

                    routing = channel_routing(head(asp_nodes[na].mask)) # channel_routing[i,j]: does aspirate channel i physically reach dispense channel j (identity for most instruments; a real fan-out for e.g. Tempest)
                    if any(routing[ac,dc] for ac in s_chs, dc in t_chs) # the channels must be physically connected for the wells to truly connect
                        push!(flow_connections[s,t],CartesianIndex(na,nd))

                    end
                end
            end
        end
    end

     return flow_connections

end



function can_slot_labware_pair(a::Labware,b::Labware,config::Configuration) 

    open_slots = Set{Tuple{DeckPosition,Int}}()

    for position in deck(config) 
        n_slots = prod(slot_grid(position))
        for i in 1:min(n_slots,2) 
            push!(open_slots,(position,i))
        end 
    end 
    placed_a = false 
    placed_b = false 

    for s in open_slots
        if can_place(a,s[1],config)
            placed_a=true
            delete!(open_slots,s)
            break
        end

    end

    for s in open_slots
        if can_place(b,s[1],config)
            placed_b=true
            delete!(open_slots,s)
            break
        end
    end

    return placed_a && placed_b

end 




function is_valid_flow(a::AspNode, d::DispNode) 

   if  a.configuration != d.configuration # flows must use the same configuration 
        return false 
   end 
   con = a.configuration # we know at this point the configs are the same 

   if !can_slot_labware_pair(labware(a.mask),labware(d.mask),con) # we must be able to slot the labware simultaneously 
        return false 
   end 

   if a.piston != d.piston # the flow must use the same piston 
        return false 
   end 
   return true 

end  


"""
    piston_unit(p::Piston)

The planning unit of the amounts a piston moves: `u"µL"` for a volume piston and `u"mg"` for a mass
piston, matching [`amount_unit`](@ref).
"""
piston_unit(p::Piston) = piston_dimension(p) == :mass ? u"mg" : u"µL"

function minimum_shot(a::AspNode) 
    piston_idx = a.piston 
    h = head(a.mask)
    p = pistons(h)[piston_idx] 

    asp_limits = p.asp 

    min_asp = asp_limits[1]

    return ustrip(uconvert(piston_unit(p),min_asp))
end 
function maximum_shot(a::AspNode) 
    piston_idx = a.piston 
    h = head(a.mask)
    p = pistons(h)[piston_idx] 

    asp_limits = p.asp 

    max_asp = asp_limits[2]

    return ustrip(uconvert(piston_unit(p),max_asp))
end 


function minimum_shot(a::DispNode) 
    piston_idx = a.piston 
    h = head(a.mask)
    p = pistons(h)[piston_idx] 

    disp_limits = p.disp

    min_disp= disp_limits[1]

    return ustrip(uconvert(piston_unit(p),min_disp))
end 

function maximum_shot(a::DispNode) 
    piston_idx = a.piston 
    h = head(a.mask)
    p = pistons(h)[piston_idx] 

    disp_limits = p.disp

    max_disp = disp_limits[2]

    return ustrip(uconvert(piston_unit(p),max_disp))
end 


# Headroom the Nimbus compilers keep free in every channel load. The compilers (Nimbus.jl batch_design,
# nimbus_four_channel.jl) take these as keyword defaults and effective_capacity reads them, so the planner's
# per-shot limit and the compiler's split point cannot drift apart.
const NIMBUS_ASPIRATE_BUFFER = 0.01 # µL added to every aspirate
const NIMBUS_DEAD_VOLUME_BUFFER = 20.0 # µL of trailing blowout drawn with every load
const NIMBUS_VOLUME_PRECISION = 1 # decimal places dispense volumes are rounded to

"""
    nimbus_rounding_margin(volume_precision::Integer=NIMBUS_VOLUME_PRECISION)

Headroom for the worst a raw dispense volume can round up by at `volume_precision` decimal places.
"""
nimbus_rounding_margin(volume_precision::Integer=NIMBUS_VOLUME_PRECISION) = 0.5 * 10.0^(-volume_precision)

"""
    compiler_reserve(::Type{<:InstrumentModel}) -> Float64

The µL the instrument's compiler keeps free of every channel load, at the compiler's default settings.
Zero unless an instrument defines a method.
"""
compiler_reserve(::Type{<:InstrumentModel}) = 0.0

"""
    effective_capacity(node::Union{AspNode,DispNode})

The largest planned volume (mass for a mass piston) one shot or one load of `node` carries once the compiler's
padding is accounted for. Planned volumes `Q` are delivered volumes, so the capacity is in delivered units.

- For a dispense node: `maximum_shot` less the instrument's [`compiler_reserve`](@ref), and no more than its
  [`compiler_shot_limit`](@ref). A planned operation above this is compiled as more than one shot. The `min_dispenses`
  objective counts shots against it.
- For an aspirate node: the piston's maximum aspiration less the reserve, divided by the piston's `deadPad`, because
  the instrument draws `deadPad` times the volume it delivers. A load above this needs more than one aspiration.

# Effective versus true capacity
The scheduler plans against the effective capacity, which is smaller than the piston's true capacity
(`maximum_shot`). The difference is the buffer the compiler adds to a load: on the Nimbus a dead volume
(`NIMBUS_DEAD_VOLUME_BUFFER`, 20 µL) that the tip carries until it is blown out at the end of the cycle, and on the
Cobra the padding (`deadPad`) that over-aspirates to keep the channel from blowing out early. A planned load of
exactly the effective capacity is compiled as an aspirate of the effective capacity plus that buffer, which is the
true capacity. So a compiled aspirate can exceed the effective capacity, and is meant to, but never the true capacity.
Effective capacity is the limit on delivered volume. It is not the limit on what the compiled aspirate draws.
"""
effective_capacity(node::DispNode) =
    min(maximum_shot(node) - compiler_reserve(get_config_type(node.configuration)), compiler_shot_limit(node.configuration))

effective_capacity(node::AspNode) =
    (maximum_shot(node) - compiler_reserve(get_config_type(node.configuration))) / pistons(head(node.mask))[node.piston].deadPad

"""
    compiler_shot_limit(config::Configuration) -> Real

A per-shot volume limit the instrument's compiler applies on top of the piston, from the configuration's settings.
`Inf` unless an instrument defines a method.
"""
compiler_shot_limit(::Configuration) = Inf


function padding_factor(a::AspNode,d::DispNode)
    if is_valid_flow(a,d)
        piston_idx = a.piston 
        h= head(a.mask)
        p = pistons(h)[piston_idx]

        return p.deadPad 
    else
        return 0 
    end 
end 

function node_costs(asp_nodes::Vector{AspNode},disp_nodes::Vector{DispNode},c::Vector{<:Configuration},config_costs::Vector{<:Real})

    

    costs = [ config_costs[findfirst(x->x == a.configuration,c)] for a in asp_nodes , d in disp_nodes]

    return costs 
end 


"""
    stock_quantity(s::CHESSCore.Stock; unit = amount_unit(s))

The amount of `s` as a plain number in `unit`, which defaults to the planning unit of `s`
([`amount_unit`](@ref)). An empty stock has quantity zero.
"""
function stock_quantity(s::CHESSCore.Stock;unit = amount_unit(s))
        sq = CHESSCore.quantity(s)
        stock_quantity = 0
        if !ismissing(sq)
                stock_quantity= ustrip(uconvert(unit,sq))
        end 
        return stock_quantity
end 


"""
    target_volume(s::CHESSCore.Stock)

The liquid volume of `s` in µL, the quantity a target well must hold. A powder `Mixture` and an
empty stock hold no liquid, so their volume is zero.
"""
function target_volume(s::CHESSCore.Stock)
    q = CHESSCore.quantity(s)
    (ismissing(q) || !(q isa Unitful.Volume)) && return 0.0
    return ustrip(uconvert(u"µL",q))
end


function pourfecto_model_solution(m::JuMP.Model) 
  mdl_objs = JuMP.object_dictionary(m)
  mdl_solution = Dict{Symbol,Any}()
  for obj_key in keys(mdl_objs)
    obj = JuMP.value.(m[obj_key])
    mdl_solution[obj_key] = obj
  end 
  return mdl_solution 
end 


function pourfecto_version_metadata!(params::ParameterDict)
    params[:pourfecto_vesion]= pkgversion(PourfectoCore)
    params[:gurobi_version] = Gurobi._GUROBI_VERSION
    params[:solve_time] = string(Dates.now())
    return params 
end 


function solution_quality(p::Pourcast)
    s = slacks(p) 
    tol = params(p)[:solution_tolerance]
    quality_flag = abs.(s) .> tol 
    return quality_flag
end


function solution_quality_report(p::Pourcast) 

    sources = source_stocks(p)
    targets = target_stocks(p) 

    chems= union(all_components(sources),all_components(targets))
    s = slacks(p)

    quality_flag = solution_quality(p)
    stocks = Integer[]
    chem_idx = Integer[]
    chem_name = String[]
    slack_values = Real[]
    tolerances = Real[]
    for idx in findall(x->x==true,quality_flag) 
      i,j = Tuple(idx) 
      push!(stocks,i)
      push!(chem_idx,j)
      push!(chem_name,CHESSCore.name(chems[j]))
      push!(slack_values,s[i,j])
      push!(tolerances,params(p)[:solution_tolerance])
    end 

    return DataFrame(stock = stocks, chemical_index = chem_idx, chemical = chem_name, slack_value = slack_values , tolerance = tolerances )
  end 

"""
    warn_subthreshold_transfers(model, params)

Warn when the solved `model` contains source-to-target transfers `V[s,t]` between 0 and `min_vol_threshold`. Such transfers
are numerical residue the solver kept because the constraints required it, typically when the sources are nearly
exhausted. The compilers drop them, so the compiled protocol has fewer operations than the schedule counted, and the
counts of `min_dispenses`, `min_aspirations` and `min_operations` include one operation for each. Returns the number of
such transfers. Does nothing when `quiet` is set.
"""
warn_subthreshold_transfers(model::JuMP.Model,params::ParameterDict) = warn_subthreshold_transfers(JuMP.value.(model[:V]),params)

function warn_subthreshold_transfers(V::AbstractMatrix{<:Real},params::ParameterDict)
    threshold = params[:min_vol_threshold]
    small = count(v -> 1e-9 < v < threshold,V)
    if small > 0 && !get(params,:quiet,false)
        total = sum(v for v in V if 1e-9 < v < threshold)
        @warn "$small planned transfers are smaller than min_vol_threshold ($threshold µL), $(round(total,sigdigits=3)) µL in total. The compilers drop them, and the operation counts of the count objectives include one operation for each. This happens when the sources are nearly exhausted; check the source volumes."
    end
    return small
end
