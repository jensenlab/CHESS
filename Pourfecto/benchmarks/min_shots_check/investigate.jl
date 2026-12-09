# Why is min_shots slow at 200 large vessels? Runs variants of the integer-shots objective on lv200 (Gurobi).
#
# Usage (from the CHESS repo root):
#   julia --project=Pourfecto Pourfecto/benchmarks/min_shots_check/investigate.jl [200|tm4000] [variant ...]
#
# A variant is the integer-shots model with a chosen kappa (the per-shot limit), optional bounds on n, and optional
# Gurobi attributes. Each variant is solved alone and cold; the objective's own seconds and Gurobi's node count, gap
# and status are recorded in results/investigate_<size>.csv.

using Pourfecto, CHESSCore, CSV, DataFrames, JuMP, Unitful

include(joinpath(@__DIR__, "..", "shot_count_scale", "generate_instances.jl"))
include(joinpath(@__DIR__, "..", "shot_count_cost", "shot_model.jl"))

# ARGS[1] is a number of large vessels (200) or "tm<N>" for N Tempest wells (tm4000)
const INSTANCE = length(ARGS) >= 1 ? ARGS[1] : "200"
const SIZE = INSTANCE
const TIMELIMIT = 300

# name => (kappa, attributes, bounds)
#   kappa: :piston (1000), :effective (979.94), or a number
#   bounds: add n <= ceil(Qmax / kappa) with Qmax from the planning solution V* routed through the route (:ub)
const VARIANTS = Dict(
    "base"          => (kappa=:effective, attrs=Pair{String,Any}[], bounds=false),
    "kappa_piston"  => (kappa=:piston, attrs=Pair{String,Any}[], bounds=false),
    "kappa_979"     => (kappa=:effective, attrs=Pair{String,Any}[], bounds=false),
    "base_margin"   => (kappa=979.89, attrs=Pair{String,Any}[], bounds=false),
    "cut_margin"    => (kappa=979.89, attrs=Pair{String,Any}[], bounds=true),
    "log"           => (kappa=:effective, attrs=Pair{String,Any}["OutputFlag" => 1], bounds=false),
    "cut"           => (kappa=:effective, attrs=Pair{String,Any}[], bounds=true),
    "mipfocus1"     => (kappa=:effective, attrs=Pair{String,Any}["MIPFocus" => 1], bounds=false),
    "mipfocus3"     => (kappa=:effective, attrs=Pair{String,Any}["MIPFocus" => 3], bounds=false),
    "heur"          => (kappa=:effective, attrs=Pair{String,Any}["Heuristics" => 0.5], bounds=false),
    "presolve2"     => (kappa=:effective, attrs=Pair{String,Any}["Presolve" => 2], bounds=false),
    "symmetry2"     => (kappa=:effective, attrs=Pair{String,Any}["Symmetry" => 2], bounds=false),
    "cuts2"         => (kappa=:effective, attrs=Pair{String,Any}["Cuts" => 2], bounds=false),
)

kappa_of(spec, d) = spec === :piston ? PourfectoCore.maximum_shot(d) : spec === :effective ? PourfectoCore.effective_capacity(d) : float(spec)

function make_objective(spec)
    function obj!(model::JuMP.Model, params; kwargs...)
        Q = model[:Q]
        A, D = size(Q)
        asp_nodes = model.ext[:pourfecto_asp_nodes]
        disp_nodes = model.ext[:pourfecto_disp_nodes]
        @variable(model, vn[1:A, 1:D] >= 0, Int)
        for a in 1:A, d in 1:D
            if PourfectoCore.is_valid_flow(asp_nodes[a], disp_nodes[d])
                @constraint(model, kappa_of(spec.kappa, disp_nodes[d]) * vn[a, d] >= Q[a, d])
            else
                fix(vn[a, d], 0; force=true)
            end
        end
        if spec.bounds
            # per dispense node, the least total flow any feasible schedule sends to it, from one LP each;
            # the shots into the node are then at least ceil(L_d / kappa)
            t_lp = @elapsed for d in 1:D
                valid = [a for a in 1:A if PourfectoCore.is_valid_flow(asp_nodes[a], disp_nodes[d])]
                isempty(valid) && continue
                set_objective_sense(model, MOI.MIN_SENSE)
                @objective(model, Min, sum(Q[a, d] for a in valid))
                optimize!(model)
                L = JuMP.objective_value(model)
                nmin = ceil(Int, L / kappa_of(spec.kappa, disp_nodes[d]) - 1e-6)
                nmin > 0 && @constraint(model, sum(vn[a, d] for a in valid) >= nmin)
            end
            println("bound LPs: $(round(t_lp, digits=2)) s")
        end
        for (k, v) in spec.attrs
            set_attribute(model, k, v)
        end
        set_objective_sense(model, MOI.FEASIBILITY_SENSE)
        @objective(model, Min, sum(vn))
        optimize!(model)
        total = round(sum(JuMP.value.(vn)))
        @constraint(model, sum(vn) <= total)
        return model, params
    end
    return obj!
end

function main()
    names = length(ARGS) >= 2 ? ARGS[2:end] : ["base", "kappa_piston"]
    inst = startswith(INSTANCE, "tm") ? build_tempest_instance(parse(Int, INSTANCE[3:end])) : build_large_vessel_instance(parse(Int, INSTANCE))
    rows = NamedTuple[]
    for nm in names
        spec = VARIANTS[nm]
        PourfectoCore.objectives["variant"] = make_objective(spec)
        PourfectoCore._objective_MILP_["variant"] = true
        r = schedule_timed(inst, ["variant"]; solver="Gurobi", timelimit=TIMELIMIT)
        n = round(Int, sum(JuMP.value.(r.pc.model_solution[:vn])))
        row = (instance=inst.name, variant=nm, status=r.obj_status[1], sched_s=round(r.obj_s[1], digits=2), shots=n, routes=count(>(FLOW_TOL), flows(r.pc)))
        push!(rows, row); println(row); flush(stdout)
        CSV.write(joinpath(@__DIR__, "results", "investigate_$(SIZE).csv"), DataFrame(rows))
    end
end

main()
