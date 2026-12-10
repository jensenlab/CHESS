# Checks the generated fixture against the library's own writers: builds a small lab (N labware, T churn rounds) twice,
# once by `generate_lq` (SQL) and once by replaying the same event schedule through the real API (`generate_location`,
# `move_into!`, `rename!`, `assign_barcode!`, ...), and compares the two databases table by table, then compares
# `find_locations` with the state the schedule predicts.
#
#   julia --project=CHESSDatabase CHESSDatabase/benchmarks/location_queries_scale/validate.jl [N] [T]

using CHESSCore, CHESSDatabase, CHESSLabConstants, Dates, DataFrames, SQLite, DBInterface, Test

include(joinpath(@__DIR__,"generate.jl"))

function replay_api!(path,N,T)
    isfile(path) && rm(path)
    create_db(path); connect_SQLite(path)
    lay = lq_layout(N)
    rooms = [generate_location(loc"Room","Room $r") for r in lay.rooms]
    shelves = [generate_location(loc"Shelf","Shelf $s") for s in 1:lay.S]
    plates = [generate_location(loc"WP96",lq_initial_name(k)) for k in 1:N]
    codes = Dict{Int,Barcode}()
    for e in lq_events(N,T)
        if e.op === :shelf
            upload(move_into!,rooms[e.arg],shelves[e.k])
        elseif e.op === :place || e.op === :move
            upload(move_into!,shelves[e.arg],plates[e.k])
        elseif e.op === :rename
            upload(rename!,plates[e.k],e.arg)
        elseif e.op === :deactivate
            upload(deactivate!,plates[e.k])
        elseif e.op === :activate
            upload(activate!,plates[e.k])
        elseif e.op === :attach
            if haskey(codes,e.k)
                upload(assign_barcode!,codes[e.k],plates[e.k])
            else
                codes[e.k] = Barcode(lq_barcode(e.k),"barcode $(e.k)")
                upload_barcode(codes[e.k])
                upload(assign_barcode!,codes[e.k],plates[e.k])
            end
        elseif e.op === :detach
            detach_barcode!(codes[e.k])
        end
    end
end

# rows of a table without ids and times, in a fixed order
function dump(path,sql)
    db = SQLite.DB(path)
    df = DataFrame(DBInterface.execute(db,sql))
    DBInterface.close!(db)
    return df
end

function main(N,T)
    dir = mktempdir()
    a, b = joinpath(dir,"sql.db"), joinpath(dir,"api.db")
    generate_lq(a,N,T)
    replay_api!(b,N,T)
    queries = Dict(
        "Locations" => "SELECT ID,Name,Type FROM Locations ORDER BY ID",
        "Ledger" => "SELECT ID,SequenceID FROM Ledger ORDER BY ID",
        "Movements" => "SELECT LedgerID,Parent,Child FROM Movements ORDER BY LedgerID",
        "Names" => "SELECT LedgerID,LocationID,Name FROM Names ORDER BY LedgerID",
        "Activity" => "SELECT LedgerID,LocationID,IsActive FROM Activity ORDER BY LedgerID",
        "BarcodeEvents" => "SELECT LedgerID,Barcode,LocationID,Kind FROM BarcodeEvents ORDER BY LedgerID",
        "Barcodes" => "SELECT Barcode,LocationID,Name FROM Barcodes ORDER BY Barcode",
        "Containment" => "SELECT * FROM Containment ORDER BY WellID",
        "CachedAncestors" => "SELECT LocationID,ParentID FROM CachedAncestors ORDER BY LocationID",
        "CachedChildren" => "SELECT ChildID,RowIdx,ColIdx FROM CachedChildren ORDER BY ChildID",
        "CachedLockActivity" => "SELECT LocationID,IsLocked,IsActive FROM CachedLockActivity ORDER BY LocationID",
        "CachedContents" => "SELECT LocationID,StockID FROM CachedContents ORDER BY LocationID")
    @testset "SQL fixture equals the API replay (N=$N, T=$T)" begin
        for (t,q) in sort!(collect(queries);by=first)
            @testset "$t" begin
                @test isequal(dump(a,q),dump(b,q))
            end
        end
    end
    @testset "find_locations agrees with the schedule" begin
        for p in (a,b)
            connect_SQLite(p)
            ev = lq_events(N,T); lay = lq_layout(N)
            for upto in (length(ev) ÷ 2, length(ev))
                exp = lq_expected(N,ev,upto)
                got = find_locations(sequence_id=upto+1)
                @test nrow(got) == lay.n_loc
                @test got.Name == exp.name
                @test isequal(got.ParentID,exp.parent)
                @test got.IsActive == exp.active
            end
        end
    end
    return nothing
end

main(parse(Int,get(ARGS,1,"20")),parse(Int,get(ARGS,2,"2")))
