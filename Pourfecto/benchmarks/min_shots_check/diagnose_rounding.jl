# Why do compiled Nimbus dispenses exceed the shots min_shots counted? Compares, per route, the shots needed by the
# raw flow Q, by Q rounded to 0.1 uL (what flows() returns and the compiler sees), and the compiler's Dispense rows.
#
# Usage (from the CHESS repo root):
#   julia --project=Pourfecto Pourfecto/benchmarks/min_shots_check/diagnose_rounding.jl [vessels]

using Pourfecto, CHESSCore, CSV, DataFrames, JuMP, Unitful

include(joinpath(@__DIR__, "..", "shot_count_scale", "generate_instances.jl"))
include(joinpath(@__DIR__, "..", "shot_count_cost", "shot_model.jl"))

function main()
    n = length(ARGS) >= 1 ? parse(Int, ARGS[1]) : 50
    inst = build_large_vessel_instance(n)
    r = schedule_timed(inst, ["min_shots"]; solver="Gurobi", timelimit=300)
    Q = Matrix(r.pc.model_solution[:Q])
    kappa = r.ctx.kappa_compiler
    model_shots = round(Int, sum(r.pc.model_solution[:shotsN]))
    raw = [(Q[a, d] > 1e-6) ? ceil(Int, Q[a, d] / kappa[a, d] - 1e-6) : 0 for a in 1:r.ctx.A, d in 1:r.ctx.D]
    Qr = round.(Q; digits=1)
    rounded = [(Qr[a, d] > 0.05) ? ceil(Int, Qr[a, d] / kappa[a, d] - 1e-9) : 0 for a in 1:r.ctx.A, d in 1:r.ctx.D]
    println("model optimum (sum shotsN): $model_shots")
    println("raw Q, tolerance 1e-6:       $(sum(raw))")
    println("Q rounded to 0.1:            $(sum(rounded))")
    tipped = [(a, d) for a in 1:r.ctx.A, d in 1:r.ctx.D if rounded[a, d] > raw[a, d]]
    println("routes tipped over by rounding: $(length(tipped))")
    for (a, d) in first(tipped, 5)
        println("  route ($a,$d): raw Q = $(Q[a, d]), rounded = $(Qr[a, d]), kappa = $(kappa[a, d]), k*kappa = $(raw[a, d] * kappa[a, d])")
    end
    tiny = count(a_d -> 0 < Q[a_d] <= 0.05, CartesianIndices(Q))
    println("routes with 0 < Q <= 0.05 (counted by the model, dropped by the recount): $tiny")
    asp, disp = compiled_dispenses_of(r.pc)
    println("compiled dispenses: $disp (aspirates $asp)")
end

function compiled_dispenses_of(pc)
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

main()
