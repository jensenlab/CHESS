# Ledgered barcode attach/detach. Every location and barcode is new (prefixed `be`).

be_loc1 = generate_location(Bottle1L,"be loc 1")
be_loc2 = generate_location(Bottle1L,"be loc 2")
be_new() = (b=Barcode(string(UUIDs.uuid4()),"be barcode"); upload_barcode(b); b)
be_current(code) = query_db("SELECT LocationID FROM Barcodes WHERE Barcode = ?",(code,))[1,1]

@testset "barcode events: a code attached to one location is refused at a second" begin
    b = be_new()
    upload(assign_barcode!,b,be_loc1)
    @test be_current(barcode(b)) == location_id(be_loc1)
    # a fresh object for the same code carries no location in memory; the database refuses it
    other = Barcode(barcode(b),"be barcode")
    @test ismissing(location_id(other))
    n = nrow(query_db("SELECT 1 FROM BarcodeEvents"))
    @test_throws ErrorException upload(assign_barcode!,other,be_loc2)
    @test be_current(barcode(b)) == location_id(be_loc1)
    @test nrow(query_db("SELECT 1 FROM BarcodeEvents")) == n
    # the same location again is not a new event
    upload(assign_barcode!,Barcode(barcode(b)),be_loc1)
    @test nrow(query_db("SELECT 1 FROM BarcodeEvents")) == n
    @test nrow(barcode_history(b)) == 1
end

@testset "barcode events: detach, then attach elsewhere" begin
    b = be_new()
    upload(assign_barcode!,b,be_loc1)
    @test detach_barcode!(b) == location_id(be_loc1)
    @test ismissing(location_id(b))
    @test ismissing(be_current(barcode(b)))
    @test_throws ErrorException detach_barcode!(b) # no longer attached
    upload(assign_barcode!,b,be_loc2)
    @test be_current(barcode(b)) == location_id(be_loc2)
    h = barcode_history(b)
    @test h.Kind == ["attach","detach","attach"]
    @test h.LocationID == location_id.([be_loc1,be_loc1,be_loc2])
    @test !any(ismissing,h.LedgerID) && allunique(h.LedgerID)
    @test issorted(h.Time)
end

@testset "barcode events: reassign is one ledger entry, and atomic" begin
    b = be_new()
    upload(assign_barcode!,b,be_loc1)
    n_ledger = nrow(query_db("SELECT 1 FROM Ledger"))
    reassign_barcode!(b,be_loc2)
    @test location_id(b) == location_id(be_loc2)
    @test be_current(barcode(b)) == location_id(be_loc2)
    h = barcode_history(b)
    @test h.Kind == ["attach","detach","attach"]
    @test h.LedgerID[2] == h.LedgerID[3]
    @test nrow(query_db("SELECT 1 FROM Ledger")) == n_ledger + 1

    # a location the database does not have makes the attach fail after the detach; the detach must not stay
    be_ghost = Labware(999_999_999,"be ghost",Bottle1L)
    n_events = nrow(query_db("SELECT 1 FROM BarcodeEvents"))
    n_ledger = nrow(query_db("SELECT 1 FROM Ledger"))
    @test_throws Exception reassign_barcode!(b,be_ghost)
    @test be_current(barcode(b)) == location_id(be_loc2)
    @test location_id(b) == location_id(be_loc2)
    @test nrow(query_db("SELECT 1 FROM BarcodeEvents")) == n_events
    @test nrow(query_db("SELECT 1 FROM Ledger")) == n_ledger
    @test_throws ErrorException reassign_barcode!(Barcode("be-unrecorded"),be_loc1)
    @test_throws ErrorException reassign_barcode!(b,build_location(Bottle1L,"be uncommitted")[1,1]) # not committed
end

@testset "barcode events: history order and upload_barcode with a location" begin
    b = be_new()
    for loc in (be_loc1,be_loc2,be_loc1,be_loc2)
        isempty(barcode_history(b)) ? upload(assign_barcode!,b,loc) : reassign_barcode!(b,loc)
    end
    h = barcode_history(barcode(b))
    @test h.Kind == ["attach","detach","attach","detach","attach","detach","attach"]
    @test h.ID == sort(h.ID)
    @test h.LocationID[[1,3,5,7]] == location_id.([be_loc1,be_loc2,be_loc1,be_loc2])
    @test isempty(barcode_history("be-never-recorded"))

    pre = Barcode(string(UUIDs.uuid4()),"be pre",location_id(be_loc1))
    upload_barcode(pre)
    @test barcode_history(pre).Kind == ["attach"]
    upload_barcode(pre) # recorded already: unchanged
    @test nrow(barcode_history(pre)) == 1
end

@testset "barcode events: a database made before the table gains it, with its barcodes backfilled" begin
    previous = CHESSDatabase._current_db[]
    path = tempname()*".db"
    try
        create_db(path)
        connect_SQLite(path)
        l1 = generate_location(Bottle1L,"be old 1")
        a = Barcode("be-old-a","a"); b = Barcode("be-old-b","b")
        upload_barcode(a); upload_barcode(b)
        upload(assign_barcode!,a,l1)
        execute_db("DROP TABLE BarcodeEvents")
        @test !CHESSDatabase._table_exists("BarcodeEvents")
        connect_SQLite(path)
        @test CHESSDatabase._table_exists("BarcodeEvents")
        h = barcode_history("be-old-a")
        @test h.Kind == ["attach"] && h.LocationID == [location_id(l1)]
        @test ismissing(h.LedgerID[1]) && ismissing(h.Time[1])
        @test isempty(barcode_history("be-old-b")) # recorded but unattached: nothing to backfill
        connect_SQLite(path) # again: no duplicate backfill
        @test nrow(barcode_history("be-old-a")) == 1
        reassign_barcode!(Barcode("be-old-a"),generate_location(Bottle1L,"be old 2"))
        @test nrow(barcode_history("be-old-a")) == 3
    finally
        CHESSDatabase._current_db[] = previous
        rm(path;force=true)
    end
end
