# Compiled versus scheduled shot counts after the compile fix (each source-target pair written to one protocol).
#
# Tempest cells: schedules `min_shots`, compiles, and counts the nonzero volumes in the .dl.txt files. The Tempest
# compiler writes one volume per source-target well pair, so that count is the number of dispenses; the scheduler
# counts one shot per route under its 100 mL piston limit.
# Large vessel cell: counts the Dispense rows of the compiled Nimbus protocols.
#
# Usage (from the CHESS repo root):
#   julia --project=Pourfecto Pourfecto/benchmarks/min_shots_check/compile_counts.jl [tempest_wells ...] [lv:vessels ...]
#   e.g. ... compile_counts.jl 1000 4000 lv:200

using Pourfecto, CHESSCore, CSV, DataFrames, JuMP, Unitful

include(joinpath(@__DIR__, "..", "shot_count_scale", "generate_instances.jl"))
include(joinpath(@__DIR__, "..", "shot_count_cost", "shot_model.jl"))

function tempest_dispenses(dir)
    n = 0
    for (root, _, files) in walkdir(dir), f in files
        endswith(f, ".dl.txt") || continue
        for line in eachline(joinpath(root, f))
            occursin(':', line) && continue
            n += count(v -> tryparse(Float64, v) !== nothing && parse(Float64, v) > 0, split(strip(line), '\t'))
        end
    end
    return n
end

function nimbus_dispenses(dir)
    n = 0
    for (root, _, files) in walkdir(dir), f in files
        endswith(f, ".csv") || continue
        df = CSV.read(joinpath(root, f), DataFrame)
        "Action" in names(df) && (n += count(==("Dispense"), df.Action))
    end
    return n
end

function main()
    rows = NamedTuple[]
    for arg in ARGS
        inst = startswith(arg, "lv:") ? build_large_vessel_instance(parse(Int, arg[4:end])) : build_tempest_instance(parse(Int, arg))
        r = schedule_timed(inst, ["min_shots"]; solver="Gurobi", timelimit=300)
        counts = schedule_counts(flows(r.pc), r.ctx)
        planned = round(Int, sum(r.pc.model_solution[:shotsN]))
        dir = mktempdir()
        t = @elapsed Pourfecto.compile(dir, r.pc)
        compiled = inst.family == :tempest ? tempest_dispenses(dir) : nimbus_dispenses(dir)
        rm(dir; recursive=true, force=true)
        row = (instance=inst.name, routes=counts.sched_routes, shots_min_shots=planned, shots_from_flows=counts.shots_compiler,
               compiled_dispenses=compiled, compile_s=round(t, digits=1))
        push!(rows, row)
        println(row); flush(stdout)
        CSV.write(joinpath(@__DIR__, "results", "compile_counts.csv"), DataFrame(rows))
    end
end

main()
