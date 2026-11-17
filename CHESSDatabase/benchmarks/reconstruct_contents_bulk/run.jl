# Bulk `reconstruct_contents` (vector method) with and without `encumbrances=true`.
#
# Usage (from the CHESS repo root):
#   julia --project=CHESSDatabase CHESSDatabase/benchmarks/reconstruct_contents_bulk/run.jl [results_dir]
#
# Environment (all optional):
#   BENCH_NS   comma-separated request sizes N              (default 10,100,1000,10000)
#   BENCH_ES   comma-separated encumbrance counts E         (default 0,100,1000,10000)
#   BENCH_REPS repetitions per cell, the minimum is kept    (default 3; cells slower than 20 s run once)
#   BENCH_CAP  seconds after which a cell stops further growth of N for that E (default 300)
#
# One ledger is built once: 20 reagent bottles and max(N) target wells, each target well receiving one recorded
# transfer (2 uL) from a bottle chosen round robin. Planned transfers (3 uL, bottle -> target well) are then added
# in blocks, and after each block every (N, mode) cell is timed, so the ledger of the encumbrance-free column is the
# same ledger the later columns start from. The N requested wells are the first N target wells; the E planned transfers
# land round robin on the first min(E,1000) target wells (a well gets E/1000 of them once E > 1000).
#
# Output: results_dir/bulk_contents.csv (one row per cell), results_dir/breakdown.txt (where the time goes at the
# largest N and E), results_dir/profile.txt (sampling profile of the same call).

using CHESSCore, CHESSDatabase, CHESSLabConstants, Unitful, Dates, DataFrames, CSV, Profile, Printf

include(joinpath(@__DIR__, "..", "common", "lab_simulator.jl"))

const NS = parse.(Int, split(get(ENV, "BENCH_NS", "10,100,1000,10000"), ","))
const ES = parse.(Int, split(get(ENV, "BENCH_ES", "0,100,1000,10000"), ","))
const REPS = parse(Int, get(ENV, "BENCH_REPS", "3"))
const CAP_S = parse(Float64, get(ENV, "BENCH_CAP", "300"))
const N_BOTTLES = 20
const RESULTS_DIR = length(ARGS) >= 1 ? ARGS[1] : joinpath(@__DIR__, "results")
const SCRATCH = mktempdir()

"""
    build_ledger(n_wells) -> (bottles, wells)

Bottles and target wells, each target well filled once from a bottle by a recorded transfer.
"""
function build_ledger(n_wells::Int)
    lab = generate_location(loc"Lab", "Bulk Lab")
    room = generate_location(loc"Room", "Bulk Room")
    upload(move_into!, lab, room)
    bottles = CHESSCore.Well[]
    for i in 1:N_BOTTLES
        b = generate_location(loc"Bottle1L", "Bulk Bottle $i")
        upload(move_into!, room, b)
        push!(bottles, b[1, 1])
    end
    wells = CHESSCore.Well[]
    for p in 1:cld(n_wells, 96)
        plate = generate_location(loc"WP96", "Bulk Plate $p")
        upload(move_into!, room, plate)
        append!(wells, vec(children(plate)))
    end
    wells = wells[1:n_wells]
    # bottles are cached last, after everything exists (see build_realistic_lab)
    for b in bottles
        deposit!(b, 500_000u"µL" * CHESSLabConstants.water)
    end
    cache.(bottles)
    for (i, w) in enumerate(wells)
        upload(transfer!, bottles[mod1(i, N_BOTTLES)], w, 2.0u"µL")
    end
    return bottles, wells
end

# add planned transfers number `from+1 .. to`
function add_encumbrances!(pid, bottles, wells, from, to)
    for k in from+1:to
        encumber(pid, transfer!, bottles[mod1(k, N_BOTTLES)], wells[mod1(k, min(1000, length(wells)))], 3.0u"µL")
    end
end

# time one call of the vector method: (seconds, bytes, gc seconds), minimum seconds over the repetitions (the first
# repetition also absorbs compilation)
function time_cell(ids, enc)
    best = nothing
    for r in 1:REPS
        GC.gc()
        s = @timed reconstruct_contents(ids; encumbrances=enc)
        if best === nothing || s.time < best.time
            best = (time=s.time, bytes=s.bytes, gctime=s.gctime, value=s.value)
        end
        s.time > 20 && break
    end
    return best
end

function main()
    mkpath(RESULTS_DIR)
    fresh_db(joinpath(SCRATCH, "bulk.db"))
    nmax = maximum(NS)
    t_build = @elapsed bottles, wells = build_ledger(nmax)
    @printf("ledger built in %.1fs: %d target wells, %d ledger rows\n", t_build, nmax, get_last_ledger_id()); flush(stdout)
    eid = upload_experiment("bulk benchmark", "bench")
    pid = upload_protocol(eid, "bulk benchmark protocol")
    ids = Int.(location_id.(wells))
    rows = NamedTuple[]
    e_done = 0
    stopped = Set{Tuple{Int,Bool}}()   # (E, mode) whose N sweep exceeded the cap
    for E in sort(ES)
        t_enc = @elapsed add_encumbrances!(pid, bottles, wells, e_done, E)
        e_done = E
        ledger_rows = Int(get_last_ledger_id())
        @printf("E=%d (encumbrance upload %.1fs, %d ledger rows)\n", E, t_enc, ledger_rows); flush(stdout)
        for N in sort(NS), enc in (false, true)
            (E, enc) in stopped && continue
            req = ids[1:N]
            plan = plan_reconstruction(req; kind=:transfers)
            c = time_cell(req, enc)
            # sanity: with encumbrances the first well also holds its planned 3 uL per planned transfer
            q = CHESSCore.quantity(CHESSCore.stock(c.value[1]))
            push!(rows, (N=N, E=E, encumbrances=enc, wall_s=round(c.time, digits=4), alloc_mib=round(c.bytes / 2^20, digits=1),
                gc_s=round(c.gctime, digits=4), ledger_rows=ledger_rows, plan_path=String(plan.path), plan_rows=plan.rows,
                well1_volume_uL=ismissing(q) ? missing : round(ustrip(u"µL", q), digits=3)))
            @printf("  N=%-6d enc=%-5s %9.3fs %10.1f MiB gc=%.2fs path=%s\n", N, enc, c.time, c.bytes / 2^20, c.gctime, plan.path); flush(stdout)
            c.time > CAP_S && push!(stopped, (E, enc))
        end
        CSV.write(joinpath(RESULTS_DIR, "bulk_contents.csv"), DataFrame(rows))
    end
    breakdown(ids, maximum(NS), maximum(ES))
end

# Where the time goes at the largest N and E: the stages of `_reconstruct_contents_index` timed on their own, then a
# sampling profile of the whole call.
function breakdown(ids, N, E)
    req = ids[1:N]
    open(joinpath(RESULTS_DIR, "breakdown.txt"), "w") do io
        for enc in (false, true)
            last = get_last_sequence_id()
            now = Dates.now()
            CHESSDatabase.get_transfer_ancestors(req[1:10], 1, last, now; encumbrances=enc)   # warm
            t_anc = @elapsed anc = CHESSDatabase.get_transfer_ancestors(req, 1, last, now; encumbrances=enc)
            t_obs = @elapsed CHESSDatabase.get_content_observations(req, 1, last, now; encumbrances=enc)
            t_ster = @elapsed CHESSDatabase.get_sterility_observations(req, 1, last, now)
            t_cache = @elapsed for id in req
                CHESSDatabase._fetch_content_cache(id, 0, last, now; encumbrances=enc)
            end
            CHESSDatabase._fetch_content_caches(req[1:10], 0, last, now; encumbrances=enc)   # warm
            t_batch = @elapsed CHESSDatabase._fetch_content_caches(req, 0, last, now; encumbrances=enc)
            t_all = @elapsed reconstruct_contents(req; encumbrances=enc)
            println(io, "N=$N E=$E encumbrances=$enc")
            @printf(io, "  get_transfer_ancestors (one query for all %d wells): %8.3fs  (%d rows)\n", N, t_anc, nrow(anc))
            @printf(io, "  get_content_observations:                           %8.3fs\n", t_obs)
            @printf(io, "  get_sterility_observations:                         %8.3fs\n", t_ster)
            @printf(io, "  _fetch_content_cache, one call per requested well:  %8.3fs\n", t_cache)
            @printf(io, "  _fetch_content_caches, one batched call:            %8.3fs\n", t_batch)
            @printf(io, "  whole reconstruct_contents call:                    %8.3fs\n", t_all)
            @printf(io, "  remainder (replay, bootstrap, bookkeeping):         %8.3fs\n\n", t_all - t_anc - t_obs - t_ster - t_batch)
        end
    end
    print(read(joinpath(RESULTS_DIR, "breakdown.txt"), String))
    for enc in (false, true)
        Profile.clear()
        Profile.init(n=10^7, delay=0.005)
        reconstruct_contents(req; encumbrances=enc)
        Profile.clear()
        Profile.@profile reconstruct_contents(req; encumbrances=enc)
        open(joinpath(RESULTS_DIR, "profile.txt"), enc ? "a" : "w") do io
            println(io, "=== N=$N E=$E encumbrances=$enc: flat profile, sorted by count (inclusive samples) ===")
            Profile.print(IOContext(io, :displaysize => (100, 200)); format=:flat, sortedby=:count, mincount=20, noisefloor=2.0)
            println(io)
        end
    end
end

main()
