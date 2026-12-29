# Location queries at scale: find_locations, descendants, reconstruct_locations and the Containment functions on a
# synthetic lab of N labware (96 wells each) with T churn rounds of ledger history (see generate.jl).
#
# Usage (from the CHESS repo root), one database per process:
#   julia --project=CHESSDatabase CHESSDatabase/benchmarks/location_queries_scale/run.jl N T
#
# Environment (all optional):
#   BENCH_DIR      where the database is built (outside the repository; default a temporary directory). It is deleted
#                  afterwards unless BENCH_KEEP=1
#   BENCH_OUT      results folder (default results/ next to this file); rows are appended to location_queries.csv
#   BENCH_REPS     warm repetitions per shape, the minimum is kept (default 5; fewer for slow calls, see `measure`)
#   BENCH_CAP      seconds: a shape whose first call takes longer is not repeated and is not run at larger N (default 120)
#   BENCH_GROUPS   comma list of groups to run: find, descendants, reconstruct, containment, decompose, plans (default all)
#   BENCH_FULL_REBUILD_MAX  largest N at which rebuild_containment! is also run on an empty table (default 1000)
#
# Each shape is timed cold and warm. Cold: the first call on a freshly opened connection (empty SQLite page cache, the
# operating system's file cache is not dropped). Warm: the minimum of the repetitions after it. Allocation and GC time are
# those of the fastest warm call. Compilation is excluded: every shape is first run once on a small database.

using CHESSCore, CHESSDatabase, CHESSLabConstants, Dates, DataFrames, SQLite, DBInterface, CSV, Printf, Statistics, Random

include(joinpath(@__DIR__,"generate.jl"))

const CDB = CHESSDatabase
const N = parse(Int,ARGS[1])
const T = parse(Int,ARGS[2])
const REPS = parse(Int,get(ENV,"BENCH_REPS","5"))
const CAP = parse(Float64,get(ENV,"BENCH_CAP","120"))
const GROUPS = Set(split(get(ENV,"BENCH_GROUPS","find,descendants,reconstruct,containment,decompose,plans"),","))
const FULL_REBUILD_MAX = parse(Int,get(ENV,"BENCH_FULL_REBUILD_MAX","1000"))
const OUT = get(ENV,"BENCH_OUT",joinpath(@__DIR__,"results"))
const DIR = get(ENV,"BENCH_DIR",mktempdir())
const CSV_PATH = joinpath(OUT,"location_queries.csv")
mkpath(OUT)

reconnect(path) = (try DBInterface.close!(CDB._current_db[]) catch end; CDB.connect_SQLite(path))

nrows(v::DataFrame) = nrow(v)
nrows(v::AbstractVector) = length(v)
nrows(v::AbstractDict) = length(v)
nrows(v) = missing

# earlier rows of the same shape that were already too slow to repeat; they stop larger N from running it
function too_slow_before(shape,depth)
    isfile(CSV_PATH) || return false
    df = CSV.read(CSV_PATH,DataFrame)
    hit = df[(df.shape .== shape) .& (df.depth .== depth) .& (df.scale .< N) .& .!ismissing.(df.cold_s),:]
    return !isempty(hit) && any(x -> x > CAP,skipmissing(hit.cold_s))
end

mutable struct Recorder
    path::String
    rows::Vector{NamedTuple}
    record::Bool
end

"""
    measure(rec, group, shape, f; route="", check=nothing, setup=nothing)

Run `f()` on a fresh connection (cold), then repeat it for the warm minimum. `check(result)` returns whether the result is
the expected one. `setup()` runs before every call and is not timed. A call that throws is recorded with its error.
"""
function measure(rec::Recorder,group,shape,f;route="",check=nothing,setup=nothing,depth=T)
    if rec.record && too_slow_before(shape,depth)
        push!(rec.rows,(; scale=N,depth,ledger_rows=0,group,shape,route,rows=missing,cold_s=missing,warm_min_s=missing,warm_reps=0,alloc_MiB=missing,gc_s=missing,ok=missing,note="skipped: over $(CAP) s at a smaller scale"))
        println("  [$group] $shape: skipped (too slow at a smaller scale)"); return nothing
    end
    note = ""; ok = missing; cold = nothing; best = nothing; reps = 0; nr = missing
    try
        reconnect(rec.path); isnothing(setup) || setup(); GC.gc()
        cold = @timed f()
        nr = nrows(cold.value)
        isnothing(check) || (ok = check(cold.value))
        n = !rec.record ? 0 : cold.time > CAP ? 0 : cold.time > 30 ? 1 : cold.time > 5 ? 3 : REPS
        for _ in 1:n
            isnothing(setup) || setup()
            GC.gc()
            s = @timed f()
            reps += 1
            (best === nothing || s.time < best.time) && (best = s)
        end
    catch err
        note = "error: " * first(split(sprint(showerror,err),'\n'))
    end
    row = (; scale=N,depth,ledger_rows=0,group,shape,route,rows=nr,
        cold_s = cold === nothing ? missing : cold.time, warm_min_s = best === nothing ? missing : best.time, warm_reps=reps,
        alloc_MiB = best === nothing ? (cold === nothing ? missing : cold.bytes/2^20) : best.bytes/2^20,
        gc_s = best === nothing ? (cold === nothing ? missing : cold.gctime) : best.gctime, ok, note)
    rec.record && push!(rec.rows,row)
    println(@sprintf("  [%s] %s: cold %s s, warm %s s (%d reps), %s MiB, rows %s %s %s",group,shape,
        ismissing(row.cold_s) ? "-" : @sprintf("%.4g",row.cold_s), ismissing(row.warm_min_s) ? "-" : @sprintf("%.4g",row.warm_min_s),
        reps,ismissing(row.alloc_MiB) ? "-" : @sprintf("%.1f",row.alloc_MiB),nr,route,note))
    flush(stdout)
    return row
end

# route find_locations takes for these filters: the filter-first path with its candidate count, or the one-pass query
function route_of(; kind=nothing,name=nothing,parent=missing,barcode=nothing,ignorecase=false,kw...)
    CDB.reconstruction_mode[] === :legacy && return "global"
    ids = CDB._location_candidates(kind,name,parent,barcode,ignorecase)
    return ids === nothing ? "global" : "filter-first(candidates=$(length(ids)))"
end

function plan_lines(sql,params=())
    df = CDB.query_db("EXPLAIN QUERY PLAN " * sql,params)
    return String[string(r.detail) for r in eachrow(df)]
end

# the pieces of the state CTE, each prefixed so that `WITH <first i pieces> SELECT ... FROM <name of piece i>` is valid
function cte_pieces()
    parts = split(CDB._location_state_cte,"),\n    ")
    defs = [i < length(parts) ? strip(parts[i]) * ")" : strip(parts[i]) for i in eachindex(parts)]
    names = ["ledger_subset","last_move","last_activity","last_name","state"]
    return defs, names
end

function run_database(path,rec::Recorder,lay,ev,exp_final,exp_mid,mid_seq,mid_time,T)
    N = lay.N     # the size of this database (the warm-up database is a small one)
    reconnect(path)
    n_ledger = CDB.query_db("SELECT COUNT(*) AS n FROM Ledger").n[1]
    function fill_ledger_rows!(from)
        for i in from:length(rec.rows)
            rec.rows[i] = merge(rec.rows[i],(; ledger_rows=n_ledger))
        end
    end
    first_row = length(rec.rows) + 1

    R, S = lay.R, lay.S
    # probe labware: one that is placed, not in the shared-name group, and still has its barcode
    kp = something(findfirst(k -> k >= round(Int,0.37N) && k % 10 != 0 && k % 100 != 0 && exp_final.barcode_on[k] && exp_mid.barcode_on[k],1:N),1)
    id_kp = lay.labware_id(kp)
    name_kp = exp_final.name[id_kp]
    name_mid = exp_mid.name[id_kp]
    stale = lq_initial_name(kp)        # the name it was created with
    bc = lq_barcode(kp)
    shelf = R + max(1,S ÷ 2)
    room = 1
    well_kp = id_kp + 17
    ids50 = [lay.labware_id(k) for k in round.(Int,range(1,N;length=min(50,N)))]
    ids200 = [lay.labware_id(k) for k in round.(Int,range(1,N;length=min(200,N)))]
    wells_probe = [id_kp + j for j in 1:LQ_WELLS]
    wells_1k = [lay.labware_id(k) + j for k in round.(Int,range(1,N;length=min(N,max(1,cld(1000,LQ_WELLS))))) for j in 1:LQ_WELLS][1:min(1000,N*LQ_WELLS)]
    wells_10k = [lay.labware_id(k) + j for k in round.(Int,range(1,N;length=min(N,cld(10_000,LQ_WELLS)))) for j in 1:LQ_WELLS][1:min(10_000,N*LQ_WELLS)]
    rng = MersenneTwister(1)
    well_ids_random = [lay.labware_id(rand(rng,1:N)) + rand(rng,1:LQ_WELLS) for _ in 1:1000]
    labware_random = [lay.labware_id(rand(rng,1:N)) for _ in 1:200]
    offset_deep = max(0,N ÷ 2 - 25)

    # ------------------------------------------------------------------------------------------ find_locations
    if "find" in GROUPS
        labware_ok(df;seq=:final) = begin
            e = seq === :final ? exp_final : exp_mid
            ids = lay.labware_id.(1:N)
            nrow(df) == N && df.ID == ids && df.Name == e.name[ids] && isequal(df.ParentID,e.parent[ids]) && df.IsActive == e.active[ids]
        end
        shapes = Tuple{String,NamedTuple,Any}[
            ("kind+name (current name)",(kind=:WP96,name=name_kp),df->nrow(df)==1 && df.ID[1]==id_kp),
            ("name only",(name=name_kp,),df->nrow(df)==1 && df.ID[1]==id_kp),
            ("kind+name (name renamed away)",(kind=:WP96,name=stale),T == 0 ? (df->nrow(df)==1) : (df->nrow(df)==0)),
            ("kind+name ignorecase",(kind=:WP96,name=lowercase(name_kp),ignorecase=true),df->nrow(df)==1 && df.ID[1]==id_kp),
            ("kind+name shared name (N/100 rows), limit 50",(kind=:WP96,name="Standards plate",limit=50),nothing),
            ("barcode",(barcode=bc,),df->nrow(df)==1 && df.ID[1]==id_kp),
            ("kind+barcode",(kind=:WP96,barcode=bc),df->nrow(df)==1 && df.ID[1]==id_kp),
            ("kind limit 50",(kind=:WP96,limit=50),df->nrow(df)==min(50,N) && df.ID==lay.labware_id.(1:min(50,N))),
            ("kind limit 200",(kind=:WP96,limit=200),df->nrow(df)==min(200,N)),
            ("kind limit 50 offset N/2",(kind=:WP96,limit=50,offset=offset_deep),df->nrow(df)==min(50,N-offset_deep)),
            ("kind active=false limit 50",(kind=:WP96,active=false,limit=50),nothing),
            ("kind parent=shelf limit 50",(kind=:WP96,parent=shelf,limit=50),nothing),
            ("parent=shelf",(parent=shelf,),nothing),
            ("parent=labware (its wells)",(parent=id_kp,),df->nrow(df)==LQ_WELLS),
            ("kind parent=nothing limit 50",(kind=:WP96,parent=nothing,limit=50),nothing),
            ("kind=Shelf limit 50",(kind=:Shelf,limit=50),df->nrow(df)==min(50,S)),
            ("kind=Room",(kind=:Room,),df->nrow(df)==R),
            ("no filter limit 50",(limit=50,),df->nrow(df)==50),
            ("kind=Well400 limit 50",(kind=:Well400,limit=50),df->nrow(df)==50),
            ("kind (all labware, no limit)",(kind=:WP96,),labware_ok),
            ("as-of sequence_id: kind limit 50",(kind=:WP96,limit=50,sequence_id=mid_seq),nothing),
            ("as-of time: kind limit 50",(kind=:WP96,limit=50,time=mid_time),nothing),
            ("as-of sequence_id: kind+name",(kind=:WP96,name=name_mid,sequence_id=mid_seq),df->nrow(df)==1 && df.ID[1]==id_kp),
            ("as-of time: kind+name",(kind=:WP96,name=name_mid,time=mid_time),df->nrow(df)==1 && df.ID[1]==id_kp),
            ("as-of sequence_id: barcode",(barcode=bc,sequence_id=mid_seq),df->nrow(df)==1),
            ("as-of both: kind parent=shelf limit 50",(kind=:WP96,parent=shelf,limit=50,sequence_id=mid_seq,time=mid_time),nothing),
            ("as-of sequence_id: kind (all labware)",(kind=:WP96,sequence_id=mid_seq),df->labware_ok(df;seq=:mid)),
        ]
        for (label,kw,check) in shapes
            r = route_of(;kw...)
            measure(rec,"find_locations",label,() -> find_locations(;kw...);route=r,check)
            # the one-pass query on its own, where the call took the filter-first path
            startswith(r,"filter-first") && measure(rec,"find_locations",label * " [forced one-pass]",() -> CDB._find_locations_global(;kw...);route="global",check)
        end
    end

    # ------------------------------------------------------------------------------------------ descendants
    if "descendants" in GROUPS
        dshapes = [
            ("shelf (labware and wells)",(shelf,),(;)),
            ("shelf max_depth=1",(shelf,),(max_depth=1,)),
            ("shelf kinds=WP96",(shelf,),(kinds=[:WP96],)),
            ("room max_depth=2",(room,),(max_depth=2,)),
            ("room kinds=WP96",(room,),(kinds=[:WP96],)),
            ("room (everything below)",(room,),(;)),
            ("labware (its wells)",(id_kp,),(;)),
            ("well (nothing below)",(well_kp,),(;)),
            ("as-of sequence_id: shelf max_depth=1",(shelf,),(max_depth=1,sequence_id=mid_seq)),
            ("as-of time: shelf max_depth=1",(shelf,),(max_depth=1,time=mid_time)),
        ]
        for (label,args,kw) in dshapes
            measure(rec,"descendants",label,() -> descendants(args...;kw...);route="filter-first")
            # the one-pass query through every well of a room runs for hours (the same query took about 70 s for one shelf at 1,000 labware), so it is not run for the room-wide shapes
            label in ("room kinds=WP96","room (everything below)") && continue
            measure(rec,"descendants",label * " [forced one-pass]",() -> CDB._descendants_global(args...;kw...);route="global")
        end
    end

    # ------------------------------------------------------------------------------------------ reconstruct_locations
    if "reconstruct" in GROUPS
        name_ok(ids) = locs -> length(locs) == length(ids) && all(i -> name(locs[i]) == exp_final.name[ids[i]],eachindex(ids))
        measure(rec,"reconstruct_locations","1 labware (reconstruct_location)",() -> reconstruct_location(id_kp);route="loop")
        measure(rec,"reconstruct_locations","50 labware",() -> reconstruct_locations(ids50);route="loop",check=name_ok(ids50))
        measure(rec,"reconstruct_locations","200 labware",() -> reconstruct_locations(ids200);route="loop",check=name_ok(ids200))
        shelf_ids = [R + s for s in round.(Int,range(1,S;length=min(50,S)))]
        measure(rec,"reconstruct_locations","50 shelves",() -> reconstruct_locations(shelf_ids);route="loop")
        # the same 50 labware by find_locations on their shelf, for comparison: one query for the name, kind, parent and activity
        measure(rec,"reconstruct_locations","50 labware via find_locations(parent=shelf, limit 50)",() -> find_locations(parent=shelf,limit=50);route=route_of(parent=shelf))
    end

    # ------------------------------------------------------------------------------------------ Containment
    if "containment" in GROUPS && T == 0
        measure(rec,"containment","well_container x1000 (one call each)",() -> [CDB.well_container(w) for w in well_ids_random];route="primary key",check=v->length(v)==1000 && all(!isnothing,v))
        measure(rec,"containment","well_containers 96 ids",() -> well_containers(wells_probe);route="primary key",check=d->length(d)==LQ_WELLS)
        measure(rec,"containment","well_containers 1000 ids",() -> well_containers(wells_1k);route="primary key",check=d->length(d)==length(wells_1k))
        measure(rec,"containment","well_containers 10000 ids",() -> well_containers(wells_10k);route="primary key",check=d->length(d)==length(wells_10k))
        measure(rec,"containment","container_wells x200 (one call each)",() -> [container_wells(c) for c in labware_random];route="idx_containment_container",check=v->all(d->nrow(d)==LQ_WELLS,v))
        measure(rec,"containment","rebuild_containment! (nothing to add)",() -> rebuild_containment!();route="scan",check=n->n==0)
        for K in (2,20)
            K <= N || continue
            first_wells = lay.labware_id(1) + 1
            last_wells = lay.labware_id(K) + LQ_WELLS
            delete_k() = CDB.execute_db("DELETE FROM Containment WHERE WellID BETWEEN ? AND ?",(first_wells,last_wells))
            measure(rec,"containment","rebuild_containment! refilling $K labware ($(K*LQ_WELLS) rows)",() -> rebuild_containment!();route="scan+per-row",setup=delete_k,check=n->n==K*LQ_WELLS)
        end
        if N <= FULL_REBUILD_MAX
            measure(rec,"containment","rebuild_containment! on an empty table ($(N*LQ_WELLS) rows)",() -> rebuild_containment!();route="scan+per-row",
                setup=()->CDB.execute_db("DELETE FROM Containment"),check=n->n==N*LQ_WELLS)
        end
        # the table must be whole again for later shapes
        reconnect(path)
        CDB.query_db("SELECT COUNT(*) AS n FROM Containment").n[1] == N*LQ_WELLS || (CDB.rebuild_containment!(); @warn "Containment was refilled")
    end

    # ------------------------------------------------------------------------------------------ decomposition of the state CTE
    if "decompose" in GROUPS
        defs, names = cte_pieces()
        params = (CDB.db_time(Dates.now()),CDB.get_last_sequence_id())
        with_upto(i) = "WITH " * join(defs[1:i],",\n")
        sums = Dict(
            1 => "SELECT COUNT(*) AS n, SUM(ID) AS s FROM ledger_subset",
            2 => "SELECT COUNT(*) AS n, SUM(Child) AS s, SUM(Parent) AS p FROM last_move",
            3 => "SELECT COUNT(*) AS n, SUM(LocationID) AS s, SUM(IsActive) AS p FROM last_activity",
            4 => "SELECT COUNT(*) AS n, SUM(LocationID) AS s, SUM(LENGTH(Name)) AS p FROM last_name",
            5 => "SELECT COUNT(*) AS n, SUM(ID) AS s, SUM(COALESCE(ParentID,0)) AS p, SUM(IsActive) AS a, SUM(LENGTH(Name)) AS l FROM state")
        for i in 1:5
            # pieces are not cumulative: piece i needs the ones it reads, so run it with all earlier pieces
            sql = with_upto(i) * "\n" * sums[i]
            measure(rec,"state CTE pieces","piece $i: $(names[i])" * (i==5 ? " (all columns, all rows)" : ""),() -> CDB.query_db(sql,params);route="sql")
        end
        measure(rec,"state CTE pieces","Locations LEFT JOIN Containment only (no ledger)",
            () -> CDB.query_db("SELECT COUNT(*) AS n, SUM(loc.ID) AS s, SUM(COALESCE(c.ContainerID,0)) AS p, SUM(LENGTH(loc.Name)) AS l FROM Locations loc LEFT JOIN Containment c ON c.WellID = loc.ID");route="sql")
        measure(rec,"state CTE pieces","get_last_sequence_id()",() -> get_last_sequence_id();route="sql")
    end

    # ------------------------------------------------------------------------------------------ query plans
    if "plans" in GROUPS
        defs, names = cte_pieces()
        t_now, seq = CDB.db_time(Dates.now()), CDB.get_last_sequence_id()
        cte = CDB._location_state_cte
        plan_sets = [
            ("find_locations one-pass, kind=WP96 limit 50 (the list page)", "WITH $cte SELECT * FROM state WHERE Kind = ? ORDER BY ID LIMIT ? OFFSET ?",(t_now,seq,"WP96",50,0)),
            ("find_locations one-pass, kind+name",  "WITH $cte SELECT * FROM state WHERE Kind = ? AND Name = ? ORDER BY ID",(t_now,seq,"WP96",name_kp)),
            ("find_locations one-pass, barcode", "WITH $cte SELECT * FROM state WHERE ID IN (SELECT LocationID FROM Barcodes WHERE Barcode = ?) ORDER BY ID",(t_now,seq,bc)),
            ("find_locations one-pass, parent=shelf limit 50", "WITH $cte SELECT * FROM state WHERE ParentID = ? ORDER BY ID LIMIT ? OFFSET ?",(t_now,seq,shelf,50,0)),
            ("find_locations candidates: barcode", "SELECT LocationID FROM Barcodes WHERE Barcode = ?",(bc,)),
            ("find_locations candidates: name", "SELECT ID FROM Locations WHERE Name = ? UNION SELECT LocationID FROM Names WHERE Name = ?",(name_kp,name_kp)),
            ("find_locations candidates: children (movements)", "SELECT DISTINCT Child FROM Movements WHERE Parent IN (?)",(shelf,)),
            ("find_locations candidates: children (wells)", "SELECT WellID FROM Containment WHERE ContainerID IN (?)",(id_kp,)),
            ("find_locations candidates: kind count", "SELECT COUNT(*) AS n FROM Locations WHERE Type = ?",("WP96",)),
            ("descendants one-pass, shelf", "WITH $cte, tree (ID,Depth) AS (SELECT ID, 1 FROM state WHERE ParentID = ? UNION ALL SELECT s.ID, t.Depth + 1 FROM state s INNER JOIN tree t ON s.ParentID = t.ID WHERE t.Depth < ?) SELECT state.*, tree.Depth FROM tree INNER JOIN state ON state.ID = tree.ID ORDER BY tree.Depth, state.ID",(t_now,seq,shelf,10)),
            ("well_container", "SELECT ContainerID FROM Containment WHERE WellID = ?",(well_kp,)),
            ("well_containers chunk", "SELECT WellID, ContainerID FROM Containment WHERE WellID IN (?,?,?)",(well_kp,well_kp+1,well_kp+2)),
            ("container_wells", "SELECT WellID, RowIdx, ColIdx FROM Containment WHERE ContainerID = ? ORDER BY ColIdx, RowIdx, WellID",(id_kp,)),
            ("rebuild_containment! first query", "SELECT a.LocationID AS WellID, a.ParentID AS ContainerID, w.Type AS WellType, p.Type AS ContainerType FROM CachedAncestors a INNER JOIN Locations w ON w.ID = a.LocationID INNER JOIN Locations p ON p.ID = a.ParentID WHERE a.ID IN (SELECT MIN(ID) FROM CachedAncestors WHERE ParentID IS NOT NULL GROUP BY LocationID) AND a.LocationID NOT IN (SELECT WellID FROM Containment)",()),
            ("rebuild_containment! per-row position query", "SELECT RowIdx, ColIdx FROM CachedChildren WHERE ChildID = ? ORDER BY ID LIMIT 1",(well_kp,)),
        ]
        open(joinpath(OUT,"plans_$(N)_$(T).txt"),"w") do io
            for (label,sql,params) in plan_sets
                println(io,"== ",label)
                try
                    for l in plan_lines(sql,params); println(io,"   ",l); end
                catch err
                    println(io,"   error: ",first(split(sprint(showerror,err),'\n')))
                end
                println(io)
            end
        end
    end
    fill_ledger_rows!(first_row)
    return nothing
end

function main()
    println("== N=$N labware, T=$T churn rounds, $(N*LQ_WELLS) wells")
    lay = lq_layout(N)
    ev = lq_events(N,T)
    exp_final = lq_expected(N,ev)
    mid_n = length(ev) ÷ 2
    exp_mid = lq_expected(N,ev,mid_n)
    mid_seq = mid_n + 1
    mid_time = Dates.unix2datetime(LQ_ORIGIN + mid_seq*LQ_SLOT_SECONDS)

    # compile everything once on a small database
    warm_path = joinpath(DIR,"lq_warm.db")
    wl = lq_layout(100); wev = lq_events(100,2)
    generate_lq(warm_path,100,2)
    rec = Recorder(warm_path,NamedTuple[],false)
    run_warm = () -> run_database(warm_path,rec,wl,wev,lq_expected(100,wev),lq_expected(100,wev,length(wev)÷2),length(wev)÷2+1,
        Dates.unix2datetime(LQ_ORIGIN + (length(wev)÷2+1)*LQ_SLOT_SECONDS),2)
    println("-- warm-up on a small database")
    redirect_stdout(devnull) do
        run_warm()
    end
    rm(warm_path;force=true)

    path = joinpath(DIR,"lq_$(N)_$(T).db")
    t_gen = @elapsed info = generate_lq(path,N,T)
    flush(stdout); println("-- generated in $(round(t_gen;digits=1)) s: ",info)
    println("   file size: ",round(filesize(path)/2^20;digits=0)," MiB")
    # connection cost on the finished database
    t_conn = @elapsed reconnect(path)
    println("   connect_SQLite: ",round(t_conn;digits=3)," s")

    rec = Recorder(path,NamedTuple[],true)
    run_database(path,rec,lay,ev,exp_final,exp_mid,mid_seq,mid_time,T)

    df = DataFrame(rec.rows)
    CSV.write(CSV_PATH,df;append=isfile(CSV_PATH))
    # facts of this database
    meta = DataFrame([(; scale=N,depth=T,labware=N,wells=N*LQ_WELLS,locations=info.Locations,ledger_rows=info.Ledger,movements=info.Movements,names=info.Names,
        barcode_events=info.BarcodeEvents,activity=info.Activity,containment=info.Containment,file_MiB=round(filesize(path)/2^20;digits=0),generate_s=round(t_gen;digits=1),connect_s=round(t_conn;digits=3))])
    meta_path = joinpath(OUT,"databases.csv")
    CSV.write(meta_path,meta;append=isfile(meta_path))
    try DBInterface.close!(CDB._current_db[]) catch end
    get(ENV,"BENCH_KEEP","0") == "1" || rm(path;force=true)
    return nothing
end

main()
