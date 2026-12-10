# Repeated timing of min_shots and the probe at 200 large vessels (Gurobi), each run alone and cold in a fresh model.
#
# Usage (from the CHESS repo root):
#   julia --project=Pourfecto Pourfecto/benchmarks/min_shots_check/repeat_timing.jl [repeats]

using Pourfecto, CHESSCore, CSV, DataFrames, JuMP, Statistics

include(joinpath(@__DIR__, "..", "shot_count_scale", "generate_instances.jl"))
include(joinpath(@__DIR__, "..", "shot_count_cost", "shot_model.jl"))

function main()
    reps = length(ARGS) >= 1 ? parse(Int, ARGS[1]) : 3
    inst = build_large_vessel_instance(200)
    for o in ["min_cost_flow", "probe_int_shots", "min_shots"] # untimed warm-up
        schedule_timed(build_large_vessel_instance(8), [o]; solver="Gurobi", timelimit=300)
    end
    rows = NamedTuple[]
    for o in ["probe_int_shots", "min_shots"], k in 1:reps
        r = schedule_timed(inst, [o]; solver="Gurobi", timelimit=300)
        row = (objective=o, run=k, status=r.obj_status[1], sched_s=round(r.obj_s[1], digits=2))
        push!(rows, row); println(row); flush(stdout)
    end
    df = DataFrame(rows)
    for o in unique(df.objective)
        t = df.sched_s[df.objective .== o]
        println("$o: min $(minimum(t)) median $(median(t)) max $(maximum(t))")
    end
    CSV.write(joinpath(@__DIR__, "results", "repeat_timing_lv200.csv"), df)
end

main()
