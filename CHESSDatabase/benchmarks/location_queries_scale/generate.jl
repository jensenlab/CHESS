# Synthetic lab of N labware (96 wells each) on CHESS's real schema, for the location-query benchmark.
#
# The locations, containment and cache rows are written by SQL into a database made by `create_db`; the ledger
# events (placements, renames, barcode events, activity changes) are written from one schedule (`lq_events`) that is also
# replayed through the real API (`lq_replay_api!`) in `validate.jl` to show that the rows mean what the library's own
# writers produce. The same schedule gives the expected final state (`lq_expected`), which `run.jl` compares with
# `find_locations`.
#
#   ids        rooms 1..R, shelves R+1..R+S, then for labware k: the labware, then its 96 wells (97 ids per labware)
#   kinds      Room, Shelf, WP96, Well400
#   names      "Plate k" (labware k % 100 == 0 are all named "Standards plate"); wells "A1" ... "H12"
#   barcodes   "BC<k>" on every labware
#   ledger     slot 1 holds the caches (as in a database filled through `generate_location`), then one slot per event, Time = origin + 60 s per slot
#     setup    each shelf is placed in a room
#     base     every labware not divisible by 10 is placed on a shelf; every labware gets its barcode attached
#     churn t  (t = 1..T) renames (k+t) % 3 == 0, moves (k+t) % 4 == 0, deactivates (t odd) or reactivates (t even) the
#              labware with k % 5 == 0, detaches (t odd) or reattaches (t even) the barcode of one in four labware
#   depth      T = 0, 2, 6 churn rounds: about 1.9 N, 3.4 N and 7.3 N ledger rows
#
# generate_lq(path, N, T; well_caches) -> NamedTuple (layout and row counts)

using SQLite, DBInterface, DataFrames, CHESSDatabase, Dates

const LQ_ORIGIN = Dates.datetime2unix(DateTime(2026,1,1))
const LQ_SLOT_SECONDS = 60.0
const LQ_WELLS = 96

"""
    lq_layout(N) -> NamedTuple

Ids of the generated lab: `R` rooms, `S` shelves, `N` labware, labware `k` has id `labware_id(k)`.
"""
function lq_layout(N::Integer)
    R = max(2,N ÷ 500); S = 10R
    base = R + S
    return (; N, R, S, base, n_loc = base + N*(LQ_WELLS+1), n_wells = N*LQ_WELLS,
        rooms = 1:R, shelves = R+1:R+S, labware_id = k -> base + (k-1)*(LQ_WELLS+1) + 1)
end

lq_barcode(k) = "BC" * lpad(k,7,'0')
lq_initial_name(k) = k % 100 == 0 ? "Standards plate" : "Plate $k"
lq_shelf_of(S,k,t=0) = ((k + k ÷ 10 + 7t) % S) + 1       # index into 1..S; the k ÷ 10 term keeps shelves whose index is a multiple of 10 from receiving only the unplaced labware

"""
    lq_events(N, T) -> Vector{NamedTuple}

The ledger of the lab in order; slot `i` is element `i`. Fields: `op` (`:shelf`, `:place`, `:attach`, `:rename`, `:move`,
`:deactivate`, `:activate`, `:detach`), `k` (labware or shelf number) and `arg` (shelf number, name or nothing).
"""
function lq_events(N::Integer,T::Integer)
    lay = lq_layout(N)
    ev = NamedTuple{(:op,:k,:arg),Tuple{Symbol,Int,Any}}[]
    for s in 1:lay.S
        push!(ev,(op=:shelf,k=s,arg=((s-1) % lay.R)+1))
    end
    for k in 1:N
        k % 10 == 0 || push!(ev,(op=:place,k=k,arg=lq_shelf_of(lay.S,k)))
    end
    for k in 1:N
        push!(ev,(op=:attach,k=k,arg=nothing))
    end
    for t in 1:T
        for k in 1:N
            (k + t) % 3 == 0 && k % 100 != 0 && push!(ev,(op=:rename,k=k,arg="Plate $k r$t"))
        end
        for k in 1:N
            (k + t) % 4 == 0 && push!(ev,(op=:move,k=k,arg=lq_shelf_of(lay.S,k,t)))
        end
        for k in 1:N
            k % 5 == 0 && push!(ev,(op=iseven(t) ? :activate : :deactivate,k=k,arg=nothing))
        end
        for k in 1:N
            if isodd(t)
                k % 4 == t % 4 && push!(ev,(op=:detach,k=k,arg=nothing))
            else
                k % 4 == (t-1) % 4 && push!(ev,(op=:attach,k=k,arg=nothing))
            end
        end
    end
    return ev
end

"""
    lq_expected(N, events, upto) -> NamedTuple

Name, parent location id, activity and barcode owner of every room, shelf and labware after the first `upto` events,
as vectors indexed by location id (`missing` parent for none; `barcode_owner[k]` is true while labware k carries its barcode).
"""
function lq_expected(N::Integer,events,upto::Integer=length(events))
    lay = lq_layout(N)
    name = Vector{String}(undef,lay.base + N*(LQ_WELLS+1))
    parent = Vector{Union{Missing,Int}}(missing,length(name))
    active = trues(length(name))
    for r in lay.rooms; name[r] = "Room $r"; end
    for s in 1:lay.S; name[lay.R+s] = "Shelf $s"; end
    for k in 1:N; name[lay.labware_id(k)] = lq_initial_name(k); end
    for k in 1:N, j in 1:LQ_WELLS
        id = lay.labware_id(k) + j
        name[id] = string(Char('A' + (j-1) % 8), (j-1) ÷ 8 + 1)
        parent[id] = lay.labware_id(k)
    end
    barcode_on = falses(N)
    for e in @view events[1:upto]
        if e.op === :shelf
            parent[lay.R+e.k] = e.arg
        elseif e.op === :place || e.op === :move
            parent[lay.labware_id(e.k)] = lay.R + e.arg
        elseif e.op === :rename
            name[lay.labware_id(e.k)] = e.arg
        elseif e.op === :deactivate
            active[lay.labware_id(e.k)] = false
        elseif e.op === :activate
            active[lay.labware_id(e.k)] = true
        elseif e.op === :attach
            barcode_on[e.k] = true
        elseif e.op === :detach
            barcode_on[e.k] = false
        end
    end
    return (; name, parent, active, barcode_on)
end

function generate_lq(path::AbstractString,N::Integer,T::Integer;well_caches::Symbol=:full)
    isfile(path) && rm(path)
    create_db(path)
    db = SQLite.DB(path)
    exec(sql) = SQLite.execute(db,sql)
    # bulk load without the indexes that grow with it; they are rebuilt below, so the finished database has the full set
    dropped = String[]
    for r in eachrow(DataFrame(DBInterface.execute(db,"SELECT name FROM sqlite_master WHERE type='index' AND (name LIKE 'idx\\_chess\\_%' ESCAPE '\\' OR name = 'idx_containment_container')")))
        exec("DROP INDEX $(r.name)"); push!(dropped,r.name)
    end
    exec("PRAGMA journal_mode = OFF"); exec("PRAGMA synchronous = OFF"); exec("PRAGMA temp_store = MEMORY"); exec("PRAGMA cache_size = -2000000")
    exec("DELETE FROM Ledger")

    lay = lq_layout(N)
    events = lq_events(N,T)
    R, S, base, n_loc = lay.R, lay.S, lay.base, lay.n_loc
    stride = LQ_WELLS + 1

    exec("INSERT INTO LocationTypes(Name) VALUES ('Room'),('Shelf'),('WP96'),('Well400')")
    exec("""
    WITH RECURSIVE s(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM s WHERE i < $n_loc)
    INSERT INTO Locations(ID,Name,Type)
    SELECT i,
        CASE WHEN i <= $R THEN 'Room '||i
             WHEN i <= $base THEN 'Shelf '||(i-$R)
             WHEN (i-$base-1) % $stride = 0 THEN CASE WHEN ((i-$base-1)/$stride+1) % 100 = 0 THEN 'Standards plate' ELSE 'Plate '||((i-$base-1)/$stride+1) END
             ELSE char(65 + ((i-$base-1) % $stride - 1) % 8) || (((i-$base-1) % $stride - 1) / 8 + 1) END,
        CASE WHEN i <= $R THEN 'Room' WHEN i <= $base THEN 'Shelf'
             WHEN (i-$base-1) % $stride = 0 THEN 'WP96' ELSE 'Well400' END
    FROM s""")

    exec("""
    WITH RECURSIVE s(i) AS (SELECT $(base+1) UNION ALL SELECT i+1 FROM s WHERE i < $n_loc)
    INSERT INTO Containment(WellID,ContainerID,RowIdx,ColIdx)
    SELECT i, i - (i-$base-1) % $stride, ((i-$base-1) % $stride - 1) % 8 + 1, ((i-$base-1) % $stride - 1) / 8 + 1
    FROM s WHERE (i-$base-1) % $stride <> 0""")

    # caches as `cache` writes them when a location is generated: at ledger slot 1, before any movement
    exec("INSERT INTO CachedStocks(ID,StockHash) VALUES (1, x'0000000000000001')")
    exec("INSERT INTO CachedAttributeSets(ID,AttributeSetHash) VALUES (1, x'0000000000000002')")
    exec("INSERT INTO CachedChildSets(ID,ChildSetHash) VALUES (1, x'0000000000000003'),(2, x'0000000000000004')")
    exec("""
    WITH RECURSIVE s(k) AS (SELECT 1 UNION ALL SELECT k+1 FROM s WHERE k < $N)
    INSERT INTO CachedChildSets(ID,ChildSetHash) SELECT k+2, x'0000000000000005' || CAST(k AS BLOB) FROM s""")
    exec("""
    WITH RECURSIVE s(i) AS (SELECT $(base+1) UNION ALL SELECT i+1 FROM s WHERE i < $n_loc)
    INSERT INTO CachedChildren(CachedChildSetID,ChildID,RowIdx,ColIdx)
    SELECT (i-$base-1)/$stride + 3, i, ((i-$base-1) % $stride - 1) % 8 + 1, ((i-$base-1) % $stride - 1) / 8 + 1
    FROM s WHERE (i-$base-1) % $stride <> 0""")
    cache_where = well_caches === :full ? "" : "WHERE i <= $base OR (i-$base-1) % $stride = 0"
    exec("""
    WITH RECURSIVE s(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM s WHERE i < $n_loc)
    INSERT INTO CachedAncestors(LocationID,ParentID,LedgerID,Time)
    SELECT i, CASE WHEN i > $base AND (i-$base-1) % $stride <> 0 THEN i - (i-$base-1) % $stride END, 1, $LQ_ORIGIN FROM s""")
    for (table,cols,vals) in (
            ("CachedDescendants","LocationID,ChildSetID,LedgerID,Time",
                "i, CASE WHEN i <= $base THEN 1 WHEN (i-$base-1) % $stride = 0 THEN (i-$base-1)/$stride + 3 ELSE 2 END, 1, $LQ_ORIGIN"),
            ("CachedLockActivity","LocationID,IsLocked,IsActive,LedgerID,Time","i, CASE WHEN i > $base AND (i-$base-1) % $stride <> 0 THEN 1 ELSE 0 END, 1, 1, $LQ_ORIGIN"),
            ("CachedEnvironments","LocationID,AttributeSetID,LedgerID,Time","i, 1, 1, $LQ_ORIGIN"))
        exec("""
        WITH RECURSIVE s(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM s WHERE i < $n_loc)
        INSERT INTO $table($cols) SELECT $vals FROM s $cache_where""")
    end
    exec("""
    WITH RECURSIVE s(i) AS (SELECT $(base+1) UNION ALL SELECT i+1 FROM s WHERE i < $n_loc)
    INSERT INTO CachedContents(LocationID,StockID,LedgerID,Time,IsSterile) SELECT i, 1, 1, $LQ_ORIGIN, 0 FROM s
    WHERE (i-$base-1) % $stride <> 0 $(well_caches === :full ? "" : "AND 0")""")

    # the ledger and the events
    exec("BEGIN")
    ins_ledger = DBInterface.prepare(db,"INSERT INTO Ledger(ID,SequenceID,Time) VALUES (?,?,?)")
    ins_move = DBInterface.prepare(db,"INSERT INTO Movements(LedgerID,Parent,Child,Time) VALUES (?,?,?,?)")
    ins_name = DBInterface.prepare(db,"INSERT INTO Names(LedgerID,LocationID,Name,Time) VALUES (?,?,?,?)")
    ins_act = DBInterface.prepare(db,"INSERT INTO Activity(LedgerID,LocationID,IsActive,Time) VALUES (?,?,?,?)")
    ins_bce = DBInterface.prepare(db,"INSERT INTO BarcodeEvents(LedgerID,Barcode,LocationID,Kind,Time) VALUES (?,?,?,?,?)")
    SQLite.execute(ins_ledger,(1,1,LQ_ORIGIN))     # slot 1 holds the caches, as in a database filled through `generate_location`
    for (n,e) in enumerate(events)
        i = n + 1
        t = LQ_ORIGIN + i*LQ_SLOT_SECONDS
        SQLite.execute(ins_ledger,(i,i,t))
        if e.op === :shelf
            SQLite.execute(ins_move,(i,e.arg,R+e.k,t))
        elseif e.op === :place || e.op === :move
            SQLite.execute(ins_move,(i,R+e.arg,lay.labware_id(e.k),t))
        elseif e.op === :rename
            SQLite.execute(ins_name,(i,lay.labware_id(e.k),e.arg,t))
        elseif e.op === :deactivate || e.op === :activate
            SQLite.execute(ins_act,(i,lay.labware_id(e.k),e.op === :activate ? 1 : 0,t))
        elseif e.op === :attach || e.op === :detach
            SQLite.execute(ins_bce,(i,lq_barcode(e.k),lay.labware_id(e.k),e.op === :attach ? "attach" : "detach",t))
        end
    end
    exp = lq_expected(N,events)
    ins_bc = DBInterface.prepare(db,"INSERT INTO Barcodes(Barcode,LocationID,Name) VALUES (?,?,?)")
    for k in 1:N
        SQLite.execute(ins_bc,(lq_barcode(k),exp.barcode_on[k] ? lay.labware_id(k) : missing,"barcode $k"))
    end
    exec("COMMIT")

    # indexes: the ones dropped above come back through the library's own definitions; then statistics, as a database in use has
    DBInterface.close!(db)
    connect_SQLite(path)
    for s in CHESSDatabase._containment_table_statements
        startswith(s,"CREATE INDEX") && CHESSDatabase.execute_db(s)
    end
    CHESSDatabase.execute_db("ANALYZE")
    counts = NamedTuple(Symbol(t) => CHESSDatabase.query_db("SELECT COUNT(*) AS n FROM $t").n[1] for t in
        ("Locations","Ledger","Movements","Names","Barcodes","BarcodeEvents","Activity","Containment"))
    return merge((; N, T, R, S, well_caches, dropped=length(dropped)),counts)
end
