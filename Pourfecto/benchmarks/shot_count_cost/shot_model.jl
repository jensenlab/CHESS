# Shot-count helpers, probe objectives, and a timed copy of Pourfecto's scheduler loop. Everything the
# benchmark adds lives in this file; no Pourfecto source is changed. The probes are registered into
# Pourfecto's `objectives` and `_objective_MILP_` tables at load time, in this process only.

using Pourfecto, CHESSCore, JuMP, Unitful
import Gurobi, SCIP, HiGHS

const MOI = JuMP.MOI
const FLOW_TOL = 0.05 # uL; a route carries a shot only above this, matching the 0.1 uL precision of flows()

# Compiler reserves (Nimbus.jl / nimbus_four_channel.jl defaults): aspirate_buffer 0.01 + dead_volume_buffer 20
# + rounding margin 0.5*10^-1. Copied here, not read from the compiler, because the compiler keeps them as
# keyword defaults.
const NIMBUS_RESERVE = 0.01 + 20.0 + 0.05

"""
    node_context(source_labware, target_labware, configs) -> NamedTuple

Flow nodes and well-to-route maps for a problem, built the same way `build_scheduling_model` builds them.
"""
function node_context(source_labware, target_labware, configs)
    asp_nodes = PourfectoCore.compute_flow_nodes(PourfectoCore.AspNode, configs, source_labware)
    disp_nodes = PourfectoCore.compute_flow_nodes(PourfectoCore.DispNode, configs, target_labware)
    src_wellnames = vcat(PourfectoCore.well_names.(source_labware)...)
    tgt_wellnames = vcat(PourfectoCore.well_names.(target_labware)...)
    flow_connections = PourfectoCore.compute_flow_connections(src_wellnames, tgt_wellnames, asp_nodes, disp_nodes)
    A, D = length(asp_nodes), length(disp_nodes)
    valid = [PourfectoCore.is_valid_flow(asp_nodes[a], disp_nodes[d]) for a in 1:A, d in 1:D]
    # the planner's own per-shot limit of a route: the dispensing piston's maximum
    kappa_piston = [valid[a, d] ? PourfectoCore.maximum_shot(disp_nodes[d]) : Inf for a in 1:A, d in 1:D]
    # the limit the compiler actually uses: Nimbus reserves headroom for the aspirate buffer, the blowout dead volume and rounding
    kappa_compiler = [valid[a, d] ? compiler_shot_limit(disp_nodes[d]) : Inf for a in 1:A, d in 1:D]
    return (asp_nodes=asp_nodes, disp_nodes=disp_nodes, flow_connections=flow_connections, valid=valid,
            kappa_piston=kappa_piston, kappa_compiler=kappa_compiler, A=A, D=D)
end

function compiler_shot_limit(d::PourfectoCore.DispNode)
    limit = PourfectoCore.maximum_shot(d)
    cfg_type = PourfectoCore.get_config_type(d.configuration)
    return cfg_type <: Union{PourfectoCore.Nimbus,PourfectoCore.NimbusFourChannel} ? limit - NIMBUS_RESERVE : limit
end

shots(q::Real, kappa::Real) = q <= FLOW_TOL ? 0 : ceil(Int, q / kappa - 1e-9)

"""
    schedule_counts(Q, ctx) -> NamedTuple

Counts read from a flow matrix `Q` (A x D): active routes (one scheduler operation each), aspirations
as `min_aspirations` counts them (one per active multi-repeater aspirate node, one per active route for a
single repeater), and the shots those routes need under the planner's piston limit and under the
compiler's limit.
"""
function schedule_counts(Q::AbstractMatrix, ctx)
    active = Q .> FLOW_TOL
    routes = count(active)
    asp = 0
    asp_load = 0 # aspirations needed if each multi-repeater node's total load is drawn in full channels
    for a in 1:ctx.A
        n_active = count(active[a, :])
        n_active == 0 && continue
        multi = PourfectoCore.repeater_style(PourfectoCore.pistons(PourfectoCore.head(ctx.asp_nodes[a].mask))[ctx.asp_nodes[a].piston]) == PourfectoCore.MultiRepeater
        asp += multi ? 1 : n_active
        if multi
            d_first = findfirst(active[a, :])
            asp_load += ceil(Int, sum(Q[a, active[a, :]]) / ctx.kappa_compiler[a, d_first] - 1e-9)
        else
            asp_load += n_active
        end
    end
    shots_piston = sum(shots(Q[a, d], ctx.kappa_piston[a, d]) for a in 1:ctx.A, d in 1:ctx.D if active[a, d]; init=0)
    shots_compiler = sum(shots(Q[a, d], ctx.kappa_compiler[a, d]) for a in 1:ctx.A, d in 1:ctx.D if active[a, d]; init=0)
    return (sched_routes=routes, sched_aspirations=asp, asp_load_bound=asp_load, shots_piston=shots_piston, shots_compiler=shots_compiler)
end


## Probe objectives (defined here only, never in Pourfecto)

# Set by the runner before each solve: node context plus the planning solution V*.
const PROBE_CTX = Ref{Any}(nothing)

"""
    probe_weighted!(model, params)

Probe (a): linear, volume-weighted proxy. Route (a,d) costs `w_ad` per uL, with `w_ad = ceil(V*[s,t]/kappa) / V*[s,t]`
averaged over the well pairs (s,t) the route connects whose planned volume V*[s,t] is positive, where V* is the planning
solution. A route with no planned volume costs `1/kappa` per uL (the relaxed cost). Minimizes `sum(w .* Q)`, an LP.
"""
function probe_weighted!(model::JuMP.Model, params; kwargs...)
    ctx = PROBE_CTX[]
    Q = model[:Q]
    Vstar = ctx.Vstar
    S, T = size(Vstar)
    W = [ctx.valid[a, d] ? 1 / ctx.kappa_piston[a, d] : 0.0 for a in 1:ctx.A, d in 1:ctx.D]
    sums = zeros(ctx.A, ctx.D)
    counts = zeros(Int, ctx.A, ctx.D)
    for s in 1:S, t in 1:T
        Vstar[s, t] > FLOW_TOL || continue
        for idx in ctx.flow_connections[s, t]
            a, d = idx[1], idx[2]
            ctx.valid[a, d] || continue
            sums[a, d] += ceil(Vstar[s, t] / ctx.kappa_piston[a, d] - 1e-9) / Vstar[s, t]
            counts[a, d] += 1
        end
    end
    for a in 1:ctx.A, d in 1:ctx.D
        counts[a, d] > 0 && (W[a, d] = sums[a, d] / counts[a, d])
    end
    params[:probe_weights] = W
    set_objective_sense(model, MOI.FEASIBILITY_SENSE)
    @objective(model, Min, sum(W .* Q))
    optimize!(model)
    Qval = JuMP.value.(Q)
    @constraint(model, sum(W .* Q) <= sum(W .* Qval))
    return model, params
end

"""
    probe_int_shots!(model, params)

Probe (b): integer shot count per route. `probe_n[a,d]` is integer with `kappa_ad * probe_n[a,d] >= Q[a,d]`, one variable
per valid route, and the objective is `sum(probe_n)`. Linear, no indicator constraints, a MILP. It is an aggregate over the
well pairs a route carries, which the scheduler already treats as one operation.
"""
function probe_int_shots!(model::JuMP.Model, params; kwargs...)
    ctx = PROBE_CTX[]
    Q = model[:Q]
    routes = [(a, d) for a in 1:ctx.A, d in 1:ctx.D if ctx.valid[a, d]]
    @variable(model, probe_n[r in routes] >= 0, Int)
    for (a, d) in routes
        @constraint(model, ctx.kappa_piston[a, d] * probe_n[(a, d)] >= Q[a, d])
    end
    set_objective_sense(model, MOI.FEASIBILITY_SENSE)
    @objective(model, Min, sum(probe_n[r] for r in routes))
    optimize!(model)
    total = round(sum(JuMP.value(probe_n[r]) for r in routes))
    @constraint(model, sum(probe_n[r] for r in routes) <= total)
    return model, params
end

PourfectoCore.objectives["probe_weighted"] = probe_weighted!
PourfectoCore.objectives["probe_int_shots"] = probe_int_shots!
PourfectoCore._objective_MILP_["probe_weighted"] = false
PourfectoCore._objective_MILP_["probe_int_shots"] = true


## Timed scheduler

const INDICATOR_OBJECTIVES = ["min_active_flow", "min_aspirations", "min_sources", "min_labware", "min_config"]

"""
    solver_ok(optimizer_name, objectives, enforce_minimum_shot) -> Bool

HiGHS has no indicator constraints (min_active_flow and the other binary objectives use them) and cannot solve
the mixed-integer quadratic planning problem that `enforce_minimum_shot=true` builds, so it is skipped there.
"""
function solver_ok(name::AbstractString, objectives::Vector{String}, enforce_minimum_shot::Bool)
    name == "HiGHS" || return true
    enforce_minimum_shot && return false
    return !any(o in INDICATOR_OBJECTIVES for o in objectives)
end

const OPTIMIZERS = Dict("Gurobi" => Gurobi.Optimizer, "SCIP" => SCIP.Optimizer, "HiGHS" => HiGHS.Optimizer)

"""
    schedule_timed(inst, objectives; solver, timelimit, enforce_minimum_shot) -> NamedTuple

The steps of `PourfectoCore.scheduler` with per-phase timing: build, planning, then each scheduling objective in turn
(`objectives` is a vector of objective names, run in sequence as `pourfecto(objective=[...])` does). Returns the
Pourcast, the planning solution, per-objective seconds and solver status.
"""
function schedule_timed(inst, objectives::Vector{String}; solver::AbstractString, timelimit::Real=60, enforce_minimum_shot::Bool=false)
    optimizer = OPTIMIZERS[solver]
    kw = (; optimizer, quiet=true, solver_timelimit=timelimit, enforce_minimum_shot, objective=objectives)
    params = PourfectoCore.ParameterDict()
    PourfectoCore.pourfecto_version_metadata!(params)
    params[:allow_in_place] = false

    (mdl, params, sources, targets), t_build = let r = @timed PourfectoCore.build_scheduling_model(inst.sources, inst.targets, inst.configs, params; kw...)
        r.value, r.time
    end
    ctx = node_context(inst.sources, inst.targets, inst.configs)

    (_, t_plan) = let r = @timed PourfectoCore.solve_planning_model(mdl, sources, targets, params; kw...)
        r.value, r.time
    end
    Vstar = copy(JuMP.value.(mdl[:V]))
    PROBE_CTX[] = merge(ctx, (Vstar=Vstar,))

    params[:objective] = objectives
    obj_times = Float64[]
    obj_status = String[]
    for o in objectives
        r = @timed begin
            PourfectoCore.objectives[o](mdl, params; kw...)
            optimize!(mdl)
            PourfectoCore.check_solve_status!(mdl, "scheduling")
        end
        push!(obj_times, r.time)
        push!(obj_status, string(termination_status(mdl)))
    end

    sol = PourfectoCore.pourfecto_model_solution(mdl)
    # the probe's sparse variable container cannot be written by pourcast_to_json (CartesianIndex keys), which compile needs
    probe_shots = haskey(sol, :probe_n) ? sum(values(sol[:probe_n].data)) : missing
    delete!(sol, :probe_n)
    pc = PourfectoCore.Pourcast(sources, targets, inst.sources, inst.targets, inst.configs, params, sol, objective_value(mdl))
    Vfinal = JuMP.value.(mdl[:V])
    return (pc=pc, ctx=ctx, Vstar=Vstar, Vfinal=Vfinal, build_s=t_build, plan_s=t_plan,
            obj_s=obj_times, obj_status=obj_status, probe_shots=probe_shots)
end
