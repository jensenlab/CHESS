# Shot-count scale benchmark (see README.md).
#
# Usage (from the CHESS repo root):
#   julia --project=Pourfecto Pourfecto/benchmarks/shot_count_scale/run_benchmark.jl SOLVER [budget_hours] [smoke]
#
# SOLVER is Gurobi, SCIP or HiGHS. One invocation sweeps every instance and objective for one solver and writes
# results/scale_results_<SOLVER>.csv (rewritten after each cell). `budget_hours` (default 3) caps the sweep: when it is
# spent, every remaining cell is recorded as skipped. Time limit per solve is 300 s.
#
# Skip rules (every skipped cell is written to the CSV with its reason):
#   - a cell (family, objective) that hit the time limit, or failed, at size n is skipped at every larger size
#   - when planning produced no solution for an instance, that instance's remaining objectives are skipped
#   - HiGHS skips the objectives that use indicator constraints (it cannot solve them)

using Pourfecto, CHESSCore, CSV, DataFrames, JuMP, Unitful

include(joinpath(@__DIR__, "generate_instances.jl"))
include(joinpath(@__DIR__, "..", "shot_count_cost", "shot_model.jl")) # probes, schedule_counts, node_context, OPTIMIZERS

const TIMELIMIT = parse(Float64, get(ENV, "TIMELIMIT", "300")) # HiGHS is run with a shorter limit, see README.md
const OBJECTIVES = [["min_cost_flow"], ["min_active_flow"], ["min_aspirations"], ["probe_weighted"], ["probe_int_shots"]]
const COMPILE_MAX = Dict(:tempest => 384, :large_vessel => 200) # largest size at which a compile is attempted

function compiled_counts(pc)
    dir = mktempdir()
    t = @elapsed PourfectoCore.compile(dir, pc)
    aspirate = dispense = table_rows = 0
    for (root, _, files) in walkdir(dir), f in files
        if endswith(f, ".dl.txt")
            # Tempest: one dispense-list matrix per reagent pass (counted as an aspirate); every nonzero matrix entry is one dispense
            aspirate += 1
            for line in eachline(joinpath(root, f))
                cells = split(line, '\t')
                length(cells) >= 24 && all(c -> tryparse(Float64, c) !== nothing, cells) && (dispense += count(c -> parse(Float64, c) > 0, cells))
            end
            continue
        end
        endswith(f, ".csv") || continue
        df = CSV.read(joinpath(root, f), DataFrame)
        if f == "transfer_table.csv"
            table_rows += nrow(df)
        elseif "Action" in names(df)
            aspirate += count(==("Aspirate"), df.Action)
            dispense += count(==("Dispense"), df.Action)
        end
    end
    rm(dir; recursive=true, force=true)
    return (compiled_aspirate=aspirate, compiled_dispense=dispense, compiled_table_rows=table_rows, compile_s=round(t, digits=2), compile_error="")
end

const NO_COUNTS = (sched_routes=-1, sched_aspirations=-1, asp_load_bound=-1, shots_piston=-1, shots_compiler=-1)
const NO_COMPILE = (compiled_aspirate=-1, compiled_dispense=-1, compiled_table_rows=-1, compile_s=NaN, compile_error="")

short(e) = first(replace(sprint(showerror, e), '\n' => ' '), 200)

function gap_of(mdl)
    try
        return round(JuMP.relative_gap(mdl), sigdigits=4)
    catch
        return NaN
    end
end

"""
    run_cell(inst, objectives, solver) -> (row, plan_ok)

One cold build, planning solve and scheduling objective with the same steps as `PourfectoCore.scheduler`, timed per phase.
`plan_ok` is false when planning produced no solution.
"""
function run_cell(inst, objectives, solver, do_compile)
    base = (instance=inst.name, family=string(inst.family), size=inst.size, solver=solver, objective=join(objectives, "+"))
    optimizer = OPTIMIZERS[solver]
    kw = (; optimizer, quiet=true, solver_timelimit=TIMELIMIT, enforce_minimum_shot=false, objective=objectives)
    params = PourfectoCore.ParameterDict()
    PourfectoCore.pourfecto_version_metadata!(params)
    params[:allow_in_place] = false
    t0 = time()
    local mdl, sources, targets
    try
        (mdl, params, sources, targets) = PourfectoCore.build_scheduling_model(inst.sources, inst.targets, inst.configs, params; kw...)
    catch e
        return merge(base, (status="build error: $(short(e))", plan_status="", build_s=round(time() - t0, digits=2),
                            plan_s=NaN, sched_s=NaN, total_s=NaN, gap=NaN, n_vars=-1, A=-1, D=-1, routes_valid=-1, probe_shots=missing, plan_error=NaN), NO_COUNTS, NO_COMPILE), false
    end
    build_s = time() - t0
    ctx = node_context(inst.sources, inst.targets, inst.configs)
    n_vars = num_variables(mdl)
    routes_valid = count(ctx.valid)
    common = (build_s=round(build_s, digits=2), n_vars=n_vars, A=ctx.A, D=ctx.D, routes_valid=routes_valid)

    t1 = time()
    plan_status = ""
    try
        PourfectoCore.solve_planning_model(mdl, sources, targets, params; kw...)
        plan_status = string(termination_status(mdl))
    catch e
        return merge(base, (status="no plan: $(short(e))", plan_status="NO_SOLUTION", plan_s=round(time() - t1, digits=2), sched_s=NaN,
                            total_s=round(time() - t0, digits=2), gap=NaN, probe_shots=missing, plan_error=NaN), common, NO_COUNTS, NO_COMPILE), false
    end
    plan_s = time() - t1
    Vstar = copy(JuMP.value.(mdl[:V]))
    PROBE_CTX[] = merge(ctx, (Vstar=Vstar,))

    params[:objective] = objectives
    t2 = time()
    status = ""
    gap = NaN
    try
        PourfectoCore.objectives[objectives[1]](mdl, params; kw...)
        optimize!(mdl)
        status = string(termination_status(mdl))
        gap = gap_of(mdl)
        PourfectoCore.check_solve_status!(mdl, "scheduling")
    catch e
        sched_s = time() - t2
        return merge(base, (status="no schedule: $(short(e))", plan_status=plan_status, plan_s=round(plan_s, digits=2), sched_s=round(sched_s, digits=2),
                            total_s=round(time() - t0, digits=2), gap=gap, probe_shots=missing, plan_error=NaN), common, NO_COUNTS, NO_COMPILE), true
    end
    sched_s = time() - t2

    sol = PourfectoCore.pourfecto_model_solution(mdl)
    probe_shots = haskey(sol, :probe_n) ? sum(values(sol[:probe_n].data)) : missing
    delete!(sol, :probe_n)
    pc = PourfectoCore.Pourcast(sources, targets, inst.sources, inst.targets, inst.configs, params, sol, objective_value(mdl))
    Q = flows(pc)
    counts = schedule_counts(Q, ctx)
    comp = NO_COMPILE
    if do_compile
        comp = try
            compiled_counts(pc)
        catch e
            merge(NO_COMPILE, (compile_error=short(e),))
        end
    end
    requested = sum(PourfectoCore.stock_quantity.(target_stocks(pc)))
    return merge(base, (status=status, plan_status=plan_status, plan_s=round(plan_s, digits=2), sched_s=round(sched_s, digits=2),
                        total_s=round(time() - t0, digits=2), gap=gap, probe_shots=probe_shots), common, counts, comp,
                 (plan_error=round((sum(Q) - requested) / requested, digits=4),)), true
end

function skipped(inst, objectives, solver, reason)
    return (instance=inst.name, family=string(inst.family), size=inst.size, solver=solver, objective=join(objectives, "+"),
            status="skipped: $reason", plan_status="", build_s=NaN, plan_s=NaN, sched_s=NaN, total_s=NaN, gap=NaN, n_vars=-1, A=-1, D=-1,
            routes_valid=-1, probe_shots=missing, NO_COUNTS..., NO_COMPILE..., plan_error=NaN)
end

# a cell is finished cleanly only when the solver proved optimality
clean(row) = row.status == "OPTIMAL" && row.plan_status == "OPTIMAL"

function main()
    solver = ARGS[1]
    budget_s = (length(ARGS) >= 2 && !startswith(ARGS[2], "smoke") ? parse(Float64, ARGS[2]) : 3.0) * 3600
    smoke = "smoke" in ARGS
    # ONLY=family:size,size (e.g. tempest:1000,4000) restricts the sweep and writes scale_results_<solver>_<family>.csv; used to rerun the tail of an interrupted sweep
    only = get(ENV, "ONLY", "")
    out_csv = joinpath(@__DIR__, "results", isempty(only) ? "scale_results_$solver.csv" : "scale_results_$(solver)_$(split(only, ':')[1]).csv")
    mkpath(dirname(out_csv))

    # untimed warm-up so JIT and solver start-up do not inflate the first cells
    warm = build_large_vessel_instance(8)
    for o in (solver == "HiGHS" ? [] : [["min_cost_flow"], ["probe_int_shots"]])
        solver_ok(solver, o, false) && run_cell(warm, o, solver, false)
    end

    families = [(:large_vessel, build_large_vessel_instance, smoke ? [8] : large_vessel_sizes()),
                (:tempest, build_tempest_instance, smoke ? [96] : tempest_sizes())]
    if !isempty(only)
        fam_only, sz = split(only, ':')
        sizes_only = parse.(Int, split(sz, ','))
        families = [(f, b, filter(in(sizes_only), ss)) for (f, b, ss) in families if string(f) == fam_only]
    end
    start = time()
    rows = NamedTuple[]
    blocked = Dict{Tuple{Symbol,String},Int}() # (family, objective) => smallest size that timed out or failed
    for (fam, build, sizes) in families, n in sizes
        inst = build(n)
        plan_dead = false
        for objs in OBJECTIVES
            o = objs[1]
            reason = nothing
            if time() - start > budget_s
                reason = "sweep budget spent"
            elseif !solver_ok(solver, objs, false)
                reason = "$solver has no indicator constraints"
            elseif haskey(blocked, (fam, o)) && n > blocked[(fam, o)]
                reason = "smaller size ($(blocked[(fam, o)])) timed out or failed"
            elseif plan_dead
                reason = "planning produced no solution"
            end
            if reason !== nothing
                push!(rows, skipped(inst, objs, solver, reason))
            else
                do_compile = n <= COMPILE_MAX[fam]
                row, plan_ok = run_cell(inst, objs, solver, do_compile)
                plan_ok || (plan_dead = true)
                clean(row) || (blocked[(fam, o)] = min(n, get(blocked, (fam, o), typemax(Int))))
                push!(rows, row)
                println("$(row.instance) $solver $(row.objective): $(row.status) plan=$(row.plan_status) build=$(row.build_s)s plan=$(row.plan_s)s sched=$(row.sched_s)s gap=$(row.gap) routes=$(row.sched_routes) shots=$(row.shots_compiler)")
                flush(stdout)
            end
            CSV.write(out_csv, DataFrame(rows))
            GC.gc()
        end
    end
    println("wrote ", relpath(out_csv))
end

main()
