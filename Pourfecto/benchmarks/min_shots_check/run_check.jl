# Gurobi re-check of the min_shots objective (plan 8), using the plan 7 instances and harness.
#
# Usage (from the CHESS repo root):
#   julia --project=Pourfecto Pourfecto/benchmarks/min_shots_check/run_check.jl
#
# For each instance it runs min_cost_flow, the plan 7 probe `probe_int_shots` (integer shots at the piston limit)
# and `min_shots` (integer shots at the effective capacity), each alone and cold, with the plan 7 timing of build,
# planning and scheduling. For the Nimbus large-vessel instances it then compiles the `min_shots` schedule and
# compares the shots the scheduler counted with the Dispense rows the compiler wrote.

using Pourfecto, CHESSCore, CSV, DataFrames, JuMP, Unitful

include(joinpath(@__DIR__, "..", "shot_count_scale", "generate_instances.jl"))
include(joinpath(@__DIR__, "..", "shot_count_cost", "shot_model.jl")) # probes, schedule_counts, node_context, schedule_timed

const CASES = [(:large_vessel, build_large_vessel_instance, [8, 50, 200]), (:tempest, build_tempest_instance, [1000, 4000])]
const OBJECTIVES = ["min_cost_flow", "probe_int_shots", "min_shots"]
const TIMELIMIT = 300

function compiled_dispenses(pc)
    dir = mktempdir()
    PourfectoCore.compile(dir, pc)
    aspirate = dispense = 0
    for (root, _, files) in walkdir(dir), f in files
        endswith(f, ".csv") || continue
        df = CSV.read(joinpath(root, f), DataFrame)
        "Action" in names(df) || continue
        aspirate += count(==("Aspirate"), df.Action)
        dispense += count(==("Dispense"), df.Action)
    end
    rm(dir; recursive=true, force=true)
    return aspirate, dispense
end

function main()
    rows = NamedTuple[]
    warm = build_large_vessel_instance(8)
    for o in OBJECTIVES # untimed warm-up
        schedule_timed(warm, [o]; solver="Gurobi", timelimit=TIMELIMIT)
    end
    for (fam, build, sizes) in CASES, n in sizes
        inst = build(n)
        for o in OBJECTIVES
            r = schedule_timed(inst, [o]; solver="Gurobi", timelimit=TIMELIMIT)
            Q = flows(r.pc)
            counts = schedule_counts(Q, r.ctx)
            sol = r.pc.model_solution
            shotsN = o == "min_shots" ? round(Int, sum(sol[:shotsN])) : (o == "probe_int_shots" ? r.probe_shots : missing)
            asp = disp = missing
            if o == "min_shots" && fam == :large_vessel
                asp, disp = compiled_dispenses(r.pc)
            end
            row = (instance=inst.name, objective=o, status=r.obj_status[1], build_s=round(r.build_s, digits=2), plan_s=round(r.plan_s, digits=2),
                   sched_s=round(r.obj_s[1], digits=2), routes=counts.sched_routes, shots_planner=shotsN, shots_effective=counts.shots_compiler,
                   compiled_aspirate=asp, compiled_dispense=disp)
            push!(rows, row)
            println(row); flush(stdout)
            CSV.write(joinpath(@__DIR__, "results", "min_shots_gurobi.csv"), DataFrame(rows))
        end
    end
end

main()
