# Reads results/scale_results_<solver>.csv and prints markdown tables for RESULTS.md; writes results/summary_time.csv.
using CSV, DataFrames, Printf

dir = joinpath(@__DIR__, "results")
files = filter(f -> startswith(f, "scale_results_") && endswith(f, ".csv"), readdir(dir))
df = reduce(vcat, [CSV.read(joinpath(dir, f), DataFrame; types=Dict(:probe_shots => Union{Missing,Float64})) for f in files]; cols=:union)

fmt(r) = startswith(r.status, "skipped") ? "skip" :
         startswith(r.status, "no ") || startswith(r.status, "build") ? "FAIL" :
         (s = @sprintf("%.1f", r.total_s); r.status == "OPTIMAL" && r.plan_status == "OPTIMAL" ? s : s * "*")

for solver in unique(df.solver), fam in unique(df.family)
    sub = df[(df.solver .== solver) .& (df.family .== fam), :]
    nrow(sub) == 0 && continue
    println("\n### $solver, $fam: total seconds (build + plan + objective); * = time limit or non-optimal; skip = not run\n")
    sizes = sort(unique(sub.size))
    println("| Objective | ", join(string.(sizes), " | "), " |")
    println("| --- |", repeat(" --- |", length(sizes)))
    for o in unique(sub.objective)
        cells = String[]
        for n in sizes
            r = sub[(sub.objective .== o) .& (sub.size .== n), :]
            push!(cells, nrow(r) == 0 ? "" : fmt(r[1, :]))
        end
        println("| $o | ", join(cells, " | "), " |")
    end
    println("\nPhases for the largest size run (build / plan / objective seconds):\n")
    done = sub[.!startswith.(sub.status, "skipped"), :]
    if nrow(done) > 0
        nmax = maximum(done.size)
        for r in eachrow(done[done.size .== nmax, :])
            println("- $(r.objective): $(r.build_s) / $(r.plan_s) / $(r.sched_s), status $(r.status), plan $(r.plan_status), gap $(r.gap), A=$(r.A) D=$(r.D) valid routes=$(r.routes_valid), vars=$(r.n_vars)")
        end
    end
end
CSV.write(joinpath(dir, "summary_all.csv"), select(df, :solver, :instance, :family, :size, :objective, :status, :plan_status, :build_s, :plan_s, :sched_s, :total_s, :gap, :n_vars, :A, :D, :routes_valid))
