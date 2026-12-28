# Shot-count cost benchmark (see README.md).
#
# Usage (from the CHESS repo root):
#   julia --project=Pourfecto Pourfecto/benchmarks/shot_count_cost/run_benchmark.jl [results_csv] [smoke]
#
# For every instance, existing scheduling objective (min_cost_flow, min_active_flow, min_aspirations) and
# probe objective (probe_weighted, probe_int_shots; shot_model.jl), on Gurobi, SCIP and HiGHS where HiGHS can run
# it, this schedules the problem, compiles the resulting Pourcast with PourfectoCore.compile, and records the
# scheduler's operation counts, the compiler's operation counts, and solver times.
#
# HiGHS needs more care: its QP solver does not finish the planning phase (a QP) within a time limit even
# for 8 transfers, so it runs a reduced instance set with a short limit. See README.md.

using Pourfecto, CHESSCore, CSV, DataFrames, Unitful

include(joinpath(@__DIR__, "generate_instances.jl"))
include(joinpath(@__DIR__, "shot_model.jl"))

const CURRENT_OBJECTIVES = [["min_cost_flow"], ["min_active_flow"], ["min_aspirations"]]
const PROBE_OBJECTIVES = [["probe_weighted"], ["probe_int_shots"]]
const TIMELIMIT = Dict("Gurobi" => 60.0, "SCIP" => 60.0, "HiGHS" => 10.0)
# HiGHS planning QP always runs to its time limit (3 solves), so HiGHS gets one mid-range instance per family.
const HIGHS_INSTANCES = ["nc2000", "np1500", "mn800"]

"""
    compiled_counts(pc) -> NamedTuple

Run `PourfectoCore.compile` on `pc` and count the rows of what it wrote. Nimbus writes an action CSV (Aspirate /
Dispense / Blowout rows); an instrument without a batching compiler writes the generic `transfer_table.csv`, one
row per source-well/target-well transfer. `max_volume` is the largest single Dispense (or table) volume.
"""
function compiled_counts(pc)
    dir = mktempdir()
    t = @elapsed PourfectoCore.compile(dir, pc)
    aspirate = dispense = blowout = table_rows = 0
    max_volume = 0.0
    for (root, _, files) in walkdir(dir), f in files
        endswith(f, ".csv") || continue
        df = CSV.read(joinpath(root, f), DataFrame)
        if f == "transfer_table.csv"
            table_rows += nrow(df)
            nrow(df) > 0 && (max_volume = max(max_volume, maximum(df.volume)))
        elseif "Action" in names(df)
            aspirate += count(==("Aspirate"), df.Action)
            dispense += count(==("Dispense"), df.Action)
            blowout += count(==("Blowout"), df.Action)
            rows = df[df.Action .== "Dispense", "Volume (uL)"]
            isempty(rows) || (max_volume = max(max_volume, maximum(rows)))
        end
    end
    rm(dir; recursive=true, force=true)
    return (compiled_aspirate=aspirate, compiled_dispense=dispense, compiled_blowout=blowout,
            compiled_table_rows=table_rows, compiled_max_volume=max_volume, compile_s=t, compile_error="")
end

const COMPILE_CACHE = Dict{Any,Any}()

function run_one(inst, objectives, solver, enforce_minimum_shot)
    base = (instance=inst.name, family=string(inst.family), volume=inst.volume, solver=solver,
            enforce_minimum_shot=enforce_minimum_shot, objective=join(objectives, "+"),
            objective_class=startswith(objectives[1], "probe_") ? "probe" : "current")
    try
        r = schedule_timed(inst, objectives; solver, timelimit=TIMELIMIT[solver], enforce_minimum_shot)
        Q = flows(r.pc)
        counts = schedule_counts(Q, r.ctx)
        key = (inst.name, round.(Q; digits=1), enforce_minimum_shot)
        comp = get!(COMPILE_CACHE, key) do
            try
                compiled_counts(r.pc)
            catch e
                (compiled_aspirate=-1, compiled_dispense=-1, compiled_blowout=-1, compiled_table_rows=-1,
                 compiled_max_volume=NaN, compile_s=NaN, compile_error=first(replace(sprint(showerror, e), '\n' => ' '), 200))
            end
        end
        stale = maximum(abs.(r.Vfinal .- r.Vstar)) / max(maximum(r.Vstar), 1.0)
        requested = sum(PourfectoCore.stock_quantity.(target_stocks(r.pc)))
        plan_error = (sum(Q) - requested) / requested # signed relative error of the total scheduled volume
        return merge(base, (status=join(r.obj_status, "/"), plan_s=round(r.plan_s, digits=3), sched_s=round(sum(r.obj_s), digits=3),
                            total_s=round(r.build_s + r.plan_s + sum(r.obj_s), digits=3), stale_V=round(stale, digits=4),
                            plan_error=round(plan_error, digits=4)),
                     counts, comp)
    catch e
        msg = first(replace(sprint(showerror, e), '\n' => ' '), 160)
        return merge(base, (status="error: $msg", plan_s=NaN, sched_s=NaN, total_s=NaN, stale_V=NaN, plan_error=NaN,
                            sched_routes=-1, sched_aspirations=-1, asp_load_bound=-1, shots_piston=-1, shots_compiler=-1,
                            compiled_aspirate=-1, compiled_dispense=-1, compiled_blowout=-1,
                            compiled_table_rows=-1, compiled_max_volume=NaN, compile_s=NaN, compile_error=""))
    end
end

function main()
    out_csv = length(ARGS) >= 1 ? ARGS[1] : joinpath(@__DIR__, "results", "shot_count_results.csv")
    smoke = "smoke" in ARGS
    mkpath(dirname(out_csv))

    instances = all_instances()
    smoke && (instances = filter(i -> i.name in ["nc2000", "np1500", "mn800"], instances))

    # untimed warm-up so JIT compilation and solver startup do not inflate the first rows
    warm = nimbus_conical_instance(1000.0)
    for solver in ["Gurobi", "SCIP"], objs in [["min_cost_flow"], ["probe_int_shots"]]
        run_one(warm, objs, solver, false)
    end
    empty!(COMPILE_CACHE)

    rows = NamedTuple[]
    for inst in instances
        min_shot_flags = inst.family === :manual ? [false, true] : [false]
        for emin in min_shot_flags, objs in vcat(CURRENT_OBJECTIVES, PROBE_OBJECTIVES), solver in ["Gurobi", "SCIP", "HiGHS"]
            solver_ok(solver, objs, emin) || continue
            solver == "HiGHS" && !(inst.name in HIGHS_INSTANCES) && continue
            row = run_one(inst, objs, solver, emin)
            println("$(row.instance) $(row.solver) emin=$(row.enforce_minimum_shot) $(row.objective): $(row.status) " *
                    "plan=$(row.plan_s)s sched=$(row.sched_s)s routes=$(row.sched_routes) shots=$(row.shots_compiler) " *
                    "compiled asp/disp/rows=$(row.compiled_aspirate)/$(row.compiled_dispense)/$(row.compiled_table_rows)")
            push!(rows, row)
            CSV.write(out_csv, DataFrame(rows)) # rewritten after every row so a crash keeps the finished part
        end
    end
    println("wrote ", relpath(out_csv))
end

main()
