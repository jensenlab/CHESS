



function min_cost_flow!(model::JuMP.Model,params::ParameterDict;config_costs::Vector{<:Real} = ones(params[:n_configs]),kwargs...)
        params[:config_costs]= config_costs
        Q = model[:Q]
        asp_configs = Int.(round.(JuMP.value.(model[:asp_config])))
        disp_configs = Int.(round.(JuMP.value(model[:disp_config])))

        costs = [sqrt(config_costs[a]*config_costs[d]) for a in asp_configs , d in disp_configs]

        set_objective_sense(model, MOI.FEASIBILITY_SENSE)
        @objective(model, Min,sum(costs .* Q)) # minimize total masked operations 
        optimize!(model)
        Qval= JuMP.value.(Q) 
        @constraint(model,sum(costs .* Q) <= sum( costs .* Qval))
        return model,params
end 

function regularize_flows!(model::JuMP.Model,params::ParameterDict;kwargs...)
        Q = model[:Q]
        


        set_objective_sense(model, MOI.FEASIBILITY_SENSE)
        @objective(model, Min,sum(Q.^2)) # minimize with l2 norm to regularize flows
        optimize!(model)
        Qval= JuMP.value.(Q) 
        @constraint(model,sum(Q.^2) <= sum(Qval.^2))
        return model,params
end 




function min_active_flow!(model::JuMP.Model,params::ParameterDict;kwargs...) 
    Q = model[:Q] 
    A,D =size(Q)
    if !params[:enforce_minimum_shot] # enforce minimum shot already creates an indicator 
        @variable(model, QI[1:A,1:D],Bin)
        for a in 1:A 
                for d in 1:D 
                        @constraint(model, !QI[a,d] --> {Q[a,d] <= params[:grb_feasibility_tol]})
                end 
        end 
        set_objective_sense(model, MOI.FEASIBILITY_SENSE)
        @objective(model, Min, sum(QI))
        optimize!(model)
        QIval = round(sum(JuMP.value.(QI)))
        @constraint(model,sum(QI) <= QIval)
    else 
        QI = model[:QI]
        set_objective_sense(model, MOI.FEASIBILITY_SENSE)
        @objective(model, Min, sum(QI))
        optimize!(model)
        QIval = round(sum(JuMP.value.(QI)))
        @constraint(model,sum(QI) <= QIval)
    end 

    return model , params 
end 



function min_sources!(model::JuMP.Model,params::ParameterDict;kwargs...)
    V=model[:V]
    S,T = size(V)
    @variable(model,sourceI[1:S],Bin)
    for s in 1:S 
            @constraint(model, !sourceI[s] --> {sum(V[s,:]) <= params[:grb_feasibility_tol]})
    end 
    set_objective_sense(model, MOI.FEASIBILITY_SENSE)
    @objective(model, Min, sum(sourceI))
    optimize!(model)
    sourceIval= round(sum(JuMP.value.(sourceI)))
    @constraint(model,sum(sourceI) <= sourceIval)
    return model ,params 
end 


function min_labware!(model::JuMP.Model,params::ParameterDict;kwargs...)
    Q=model[:Q]

    asp_labware = Int.(round.(JuMP.value.(model[:asp_labware])))
    disp_labware = Int.(round.(JuMP.value(model[:disp_labware])))

    n_source_labware = params[:n_source_labware]
    n_target_labware = params[:n_target_labware]

    @variable(model,lwI[1:n_source_labware,1:n_target_labware],Bin)

    for slw in 1:n_source_labware
        for tlw in 1:n_target_labware
            src_nodes = findall(x->x==slw,asp_labware)
            tgt_nodes = findall(x->x==tlw,disp_labware)
            coords = vec(collect(Iterators.product(src_nodes,tgt_nodes)))
            idxs = map(x-> CartesianIndex(x),coords)
            @constraint(model, !lwI[slw,tlw] --> {sum(Q[idxs]) <= params[:grb_feasibility_tol]})
        end 
    end 
    set_objective_sense(model, MOI.FEASIBILITY_SENSE)
    @objective(model,Min,sum(lwI))
    optimize!(model)
    lwIval = round(sum(JuMP.value.(lwI)))
    @constraint(model,sum(lwI) <= lwIval)
    return model, params 
end 


function min_config!(model::JuMP.Model, params::ParameterDict;kwargs...) 
    Q=model[:Q]

    asp_config = Int.(round.(JuMP.value.(model[:asp_config])))
    n_configs= params[:n_configs]

    @variable(model,configI[1:n_configs],Bin)

    for slw in 1:n_configs
            config_nodes = findall(x->x==slw,asp_config)

            @constraint(model, !configI[slw] --> {sum(Q[config_nodes,:]) <= params[:grb_feasibility_tol]})
    end 
    set_objective_sense(model, MOI.FEASIBILITY_SENSE)
    @objective(model,Min,sum(configI))
    optimize!(model)
    configIval = round(sum(JuMP.value.(configI)))
    @constraint(model,sum(configI) <= configIval)
    return model, params 
end 


# Above this many dispense nodes min_shots skips the lower-bound solves of add_shot_lower_bounds!: one LP per
# node costs more than it saves, and the plate-scale problems it would apply to solve quickly without them.
const SHOT_BOUND_MAX_NODES = 500

# Counts per route are made against a capacity reduced by the rounding of the reported flows: a flow of exactly n
# full shots can round up (1959.88 to 1959.9) and then compile as n+1 shots. A flow with at most n*(capacity - margin)
# rounds to at most n*capacity.
function shot_rounding_margin(params::ParameterDict)
    digits = -Int(floor(log10(params[:min_vol_threshold])))
    return 0.5 * 10.0^(-digits)
end

# The fewest shots each dispense node d can need: ceil(L_d / capacity_d), where L_d is the least total flow any schedule
# can send to d. The relaxation of the shot constraints only reaches sum(Q)/capacity, which is far below the ceilings
# the integer solution pays; sum_a n[a,d] >= these values give the solver the ceilings up front. The least flows come
# from one LP per node, which is only an exact minimum while the model holds no integer variables from an earlier
# objective (the Gurobi placeholder binary is not one), so the bounds are skipped (zeros) otherwise. Call this
# before the shot variables are added to the model.
function shot_lower_bounds(model::JuMP.Model,capacities::AbstractVector{<:Real},valid::AbstractMatrix{Bool})
    Q = model[:Q]
    A,D = size(Q)
    n_min = zeros(Int,D)
    D <= SHOT_BOUND_MAX_NODES || return n_min
    n_integer = num_constraints(model,VariableRef,MOI.Integer) + num_constraints(model,VariableRef,MOI.ZeroOne) - (haskey(model,:MILP_placeholder) ? 1 : 0)
    n_integer == 0 || return n_min
    for d in 1:D
        routes = findall(valid[:,d])
        isempty(routes) && continue
        set_objective_sense(model, MOI.MIN_SENSE)
        @objective(model, Min, sum(Q[a,d] for a in routes))
        optimize!(model)
        termination_status(model) == MOI.OPTIMAL || continue
        n_min[d] = max(0,ceil(Int, JuMP.objective_value(model) / capacities[d] - 1e-6))
    end
    return n_min
end

# One integer per route: the dispenses the route's volume needs at the dispensing node's effective capacity. The
# per-node lower-bound rows are added when `bounds` is true.
function add_dispense_counts!(model::JuMP.Model,params::ParameterDict;bounds::Bool=true)
    Q=model[:Q]
    A,D = size(Q)

    asp_nodes = model.ext[:pourfecto_asp_nodes]
    disp_nodes = model.ext[:pourfecto_disp_nodes]

    margin = shot_rounding_margin(params)
    capacities = [effective_capacity(disp_nodes[d]) - margin for d in 1:D]
    valid = [is_valid_flow(asp_nodes[a],disp_nodes[d]) for a in 1:A, d in 1:D]

    n_min = bounds ? shot_lower_bounds(model,capacities,valid) : zeros(Int,D)

    @variable(model, shotsN[1:A,1:D] >= 0, Int)
    for a in 1:A
        for d in 1:D
            if valid[a,d]
                @constraint(model, capacities[d] * shotsN[a,d] >= Q[a,d])
            else
                fix(shotsN[a,d], 0; force=true) # no flow runs on an invalid route, so it costs no dispenses
            end
        end
    end
    for d in 1:D
        n_min[d] > 0 && @constraint(model, sum(shotsN[a,d] for a in 1:A if valid[a,d]) >= n_min[d])
    end
    return shotsN
end

# The aspirations each aspirate node performs. A multi repeater piston draws one load and feeds many dispenses, so
# its aspirations are the loads its total delivered volume fills at the node's effective capacity (a lower bound on the
# aspirations the compiler makes, which can batch less tightly). A single repeater piston aspirates once per dispense,
# so its aspirations are its dispenses.
function add_aspiration_counts!(model::JuMP.Model,shotsN)
    Q=model[:Q]
    A,D = size(Q)
    asp_nodes = model.ext[:pourfecto_asp_nodes]

    @variable(model, loadsN[1:A] >= 0, Int)
    for a in 1:A
        if repeater_style(pistons(head(asp_nodes[a].mask))[asp_nodes[a].piston]) == MultiRepeater
            @constraint(model, effective_capacity(asp_nodes[a]) * loadsN[a] >= sum(Q[a,:]))
        else
            @constraint(model, loadsN[a] == sum(shotsN[a,:]))
        end
    end
    return loadsN
end

# Minimizes aspirate_weight * (aspirations) + dispense_weight * (dispenses), then freezes the optimum. The three
# objectives below differ only in their default weights.
function min_counts!(model::JuMP.Model,params::ParameterDict,aspirate_weight::Real,dispense_weight::Real)
    (aspirate_weight >= 0 && dispense_weight >= 0 && aspirate_weight + dispense_weight > 0) ||
        throw(ArgumentError("aspirate_weight and dispense_weight must be non-negative and not both zero, got $aspirate_weight and $dispense_weight"))

    shotsN = add_dispense_counts!(model,params;bounds = dispense_weight > 0)
    loadsN = add_aspiration_counts!(model,shotsN)

    cost = aspirate_weight * sum(loadsN) + dispense_weight * sum(shotsN)
    set_objective_sense(model, MOI.FEASIBILITY_SENSE)
    @objective(model,Min,cost)
    optimize!(model)
    best = JuMP.value(cost)
    @constraint(model, cost <= best + 1e-6 * max(1.0,abs(best)))
    return model, params
end

"""
    min_dispenses

Minimizes the number of dispenses, counting a planned operation larger than one dispense as several. Also available as
`"min_shots"`.
"""
min_dispenses!(model::JuMP.Model,params::ParameterDict;kwargs...) = min_counts!(model,params,0.0,1.0)

"""
    min_aspirations

Minimizes the number of aspirations: the loads each multi repeater aspirate node needs for its total delivered volume,
and one per dispense on a single repeater node.
"""
min_aspirations!(model::JuMP.Model,params::ParameterDict;kwargs...) = min_counts!(model,params,1.0,0.0)

"""
    min_operations

Minimizes `aspirate_weight * aspirations + dispense_weight * dispenses`. The weights are keyword arguments (default 1.0
each) so a machine's relative timings can be passed in.
"""
min_operations!(model::JuMP.Model,params::ParameterDict;aspirate_weight::Real=1.0,dispense_weight::Real=1.0,kwargs...) =
    min_counts!(model,params,aspirate_weight,dispense_weight)


"""
    objectives 

Pourfecto provides an assortment of pre-defined objectives. Use `keys(objectives)` to see available options

Note that many non-default options turn the problem into an MILP in the scheduling phase, which can lead to long and unpredictable run times. 

"""
const objectives = Dict{String,Function}(
    "min_cost_flow" => min_cost_flow!,
    "min_active_flow" => min_active_flow!,
    "min_sources" => min_sources!,
    "min_labware" => min_labware!,
    "min_config" => min_config!,
    "min_aspirations" => min_aspirations!,
    "min_dispenses" => min_dispenses!,
    "min_shots" => min_dispenses!, # the earlier name of min_dispenses
    "min_operations" => min_operations!,
    "regularize_flows" => regularize_flows!
)


# Internal constant for the planning solver to check what type of problem (LP/MILP) will come up later in scheduling. If true, we need to add a dummy binary variable before optimizing. Gurobi errors out if you add integer or binary variables after solving with only continuous variables
const _objective_MILP_ = Dict{String,Bool}(
    "min_cost_flow" => false,
    "min_active_flow" => true,
    "min_sources" => true,
    "min_labware" => true,
    "min_config" => true,
    "min_aspirations" => true,
    "min_dispenses" => true,
    "min_shots" => true,
    "min_operations" => true,
    "regularize_flows"=> false
)