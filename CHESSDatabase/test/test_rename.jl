# Ledgered rename. Every location is new (prefixed `rn`).

rn_room = generate_location(Room,"rn room")
rn_bench = generate_location(Bench,"rn bench")
rn_sib = generate_location(Bottle1L,"rn sibling")
rn_bottle = generate_location(Bottle1L,"rn bottle typo")
rn_plate = generate_location(WP96,"rn plate")
upload(move_into!,rn_room,rn_bench)
upload(move_into!,rn_bench,rn_sib)
upload(move_into!,rn_bench,rn_bottle)
upload(move_into!,rn_bench,rn_plate)

@testset "rename!: reconstruction before and after" begin
    seq_before = get_last_sequence_id()
    l_id = upload(rename!,rn_bottle,"rn bottle")
    seq_rename = get_sequence_id(l_id)
    @test name(rn_bottle) == "rn bottle"
    @test seq_rename == seq_before + 1
    id = location_id(rn_bottle)
    @test name(reconstruct_location(id)) == "rn bottle"
    @test name(reconstruct_location(id,seq_rename)) == "rn bottle"
    @test name(reconstruct_location(id,seq_rename-1)) == "rn bottle typo"
    for depth in (0,1,3)
        @test name(reconstruct_location(id,seq_rename-1;depth=depth)) == "rn bottle typo"
        @test name(reconstruct_location(id,seq_rename;depth=depth)) == "rn bottle"
    end
    @test location_name(id) == "rn bottle"
    @test location_name(id,seq_rename-1) == "rn bottle typo"
    @test get_location_info(id)[1] == "rn bottle"
    @test get_location_info(id;sequence_id=seq_rename-1)[1] == "rn bottle typo"
    # the row of Locations keeps the name it was created with
    @test query_db("SELECT Name FROM Locations WHERE ID = ?",(id,)).Name[1] == "rn bottle typo"

    # a second rename wins; the first is still there as of its own sequence
    l2 = upload(rename!,rn_bottle,"rn bottle two")
    @test name(reconstruct_location(id)) == "rn bottle two"
    @test name(reconstruct_location(id,get_sequence_id(l2)-1)) == "rn bottle"
    @test name(reconstruct_location(id,seq_rename-1)) == "rn bottle typo"
end

@testset "rename!: neighbours see the name as of the sequence" begin
    id = location_id(rn_bottle)
    seq_now = get_last_sequence_id()
    seq_old = get_sequence_id(upload(rename!,rn_bench,"rn bench renamed")) - 1
    # a renamed parent and a renamed child, seen from the other end
    bottle = reconstruct_location(id)
    @test name(CHESSCore.parent(bottle)) == "rn bench renamed"
    @test name(CHESSCore.parent(reconstruct_location(id,seq_old))) == "rn bench"
    bench = reconstruct_location(location_id(rn_bench))
    @test "rn bottle two" in name.(children(bench))
    bench_old = reconstruct_location(location_id(rn_bench),seq_now)
    @test name(bench_old) == "rn bench"
    @test "rn bottle two" in name.(children(bench_old))
    @test name(reconstruct_children(location_id(rn_bench),seq_old)) == "rn bench"
    @test "rn bottle two" in name.(children(reconstruct_children(location_id(rn_bench))))
    @test name(CHESSCore.parent(reconstruct_parent(id,seq_old))) == "rn bench"
    @test name(CHESSCore.parent(reconstruct_parent(id))) == "rn bench renamed"
    # reconstruct_location! moves an object back to the name of the earlier point
    live = reconstruct_location(location_id(rn_bench))
    reconstruct_location!(live,seq_old)
    @test name(live) == "rn bench"
end

@testset "rename!: find_locations by current and as-of name" begin
    id = location_id(rn_bottle)
    @test location_id(rn_bottle) in find_locations(name="rn bottle two").ID
    @test !(id in find_locations(name="rn bottle typo").ID)
    @test !(id in find_locations(name="rn bottle").ID)
    # as of before the first rename
    first_rename = minimum(query_db("SELECT l.SequenceID AS s FROM Names n INNER JOIN Ledger l ON n.LedgerID = l.ID WHERE n.LocationID = ?",(id,)).s)
    @test id in find_locations(name="rn bottle typo",sequence_id=first_rename-1).ID
    @test !(id in find_locations(name="rn bottle two",sequence_id=first_rename-1).ID)
    @test id in find_locations(name="rn bottle",sequence_id=first_rename).ID
    @test id in find_locations(name="RN BOTTLE TWO",ignorecase=true).ID
    @test find_locations(name="rn bottle two").Name == ["rn bottle two"]
    @test find_locations(parent=location_id(rn_bench),sequence_id=first_rename-1).Name[
        findfirst(==(id),find_locations(parent=location_id(rn_bench),sequence_id=first_rename-1).ID)] == "rn bottle typo"
    # the one-pass query (the legacy mode never filters first) agrees with the filter-first one
    old_rm = CHESSDatabase.reconstruction_mode[]
    try
        CHESSDatabase.reconstruction_mode[] = :legacy
        @test id in find_locations(name="rn bottle two").ID
        @test id in find_locations(name="rn bottle typo",sequence_id=first_rename-1).ID
        @test !(id in find_locations(name="rn bottle typo").ID)
        kids = find_locations(parent=location_id(rn_bench))
        @test kids.Name[findfirst(==(id),kids.ID)] == "rn bottle two"
        kids_old = find_locations(parent=location_id(rn_bench),sequence_id=first_rename-1)
        @test kids_old.Name[findfirst(==(id),kids_old.ID)] == "rn bottle typo"
    finally
        CHESSDatabase.reconstruction_mode[] = old_rm
    end
end

@testset "rename!: a sibling's name is allowed" begin
    l = upload(rename!,rn_bottle,name(rn_sib))
    ids = find_locations(name="rn sibling",parent=location_id(rn_bench)).ID
    @test Set(ids) == Set(location_id.([rn_sib,rn_bottle]))
    upload(rename!,rn_bottle,"rn bottle two")
end

l_first_rename(id) = query_db("SELECT LedgerID FROM Names WHERE LocationID = ? ORDER BY ID LIMIT 1",(id,)).LedgerID[1]

@testset "rename!: refused renames leave nothing behind" begin
    id = location_id(rn_bottle)
    n_ledger = get_last_ledger_id()
    n_names = nrow(query_db("SELECT 1 FROM Names"))
    @test_throws ArgumentError upload(rename!,rn_bottle,"")
    @test_throws ArgumentError upload(rename!,rn_bottle,"  ")
    @test_throws ArgumentError upload(rename!,children(rn_plate)[1,1],"B1")
    @test_throws ArgumentError update(rename!,rn_bottle,"";replace=get_sequence_id(l_first_rename(id)))
    @test get_last_ledger_id() == n_ledger
    @test nrow(query_db("SELECT 1 FROM Names")) == n_names
    @test name(rn_bottle) == "rn bottle two"
    @test name(reconstruct_location(id)) == "rn bottle two"
    # an uncommitted location cannot be renamed through the ledger
    @test_throws Exception upload(rename!,build_location(Room,"rn uncommitted"),"x")
end

@testset "rename!: rollback when the upload fails" begin
    id = location_id(rn_bottle)
    n_ledger = get_last_ledger_id()
    n_names = nrow(query_db("SELECT 1 FROM Names"))
    # the writer fails after the operation ran: the ledger slot and any row go with it
    ghost = CHESSCore.GenericLocation(10^9,"rn ghost",CHESSCore.location_kinds[:Room])
    @test_throws Exception upload(rename!,ghost,"rn ghost renamed") # no such location: the foreign key refuses the row
    @test get_last_ledger_id() == n_ledger
    @test nrow(query_db("SELECT 1 FROM Names")) == n_names
    @test name(reconstruct_location(id)) == "rn bottle two"
end

@testset "rename!: amend with update, insert and replace" begin
    id = location_id(rn_bottle)
    l = upload(rename!,rn_bottle,"rn amended")
    seq = get_sequence_id(l)
    update(rename!,rn_bottle,"rn amended again";replace=seq)
    @test name(reconstruct_location(id)) == "rn amended again"
    # as of before the amendment (by time) the first revision shows
    @test name(reconstruct_location(id,seq-1)) == "rn bottle two"
    @test operation_classes(l) == [:rename]
    # a rename cannot replace a different kind of operation
    other = upload(deactivate!,rn_sib)
    @test_throws Exception update(rename!,rn_bottle,"nope";replace=get_sequence_id(other))
    upload(activate!,rn_sib)
    @test name(reconstruct_location(id)) == "rn amended again"
    # inserted before the last rename, which still wins
    ins = update(rename!,rn_bottle,"rn inserted";insert=seq)
    @test name(reconstruct_location(id)) == "rn amended again"
    @test name(reconstruct_location(id,seq)) == "rn inserted"
    @test isempty(audit_ticks())
end

@testset "rename!: a database without the table gains it on connect" begin
    with_scratch_db() do path
        execute_db("DROP TABLE Names")
        @test !CHESSDatabase._table_exists("Names")
        connect_SQLite(path)
        @test CHESSDatabase._table_exists("Names")
        r = generate_location(Room,"rn fresh room")
        upload(rename!,r,"rn fresh room renamed")
        @test name(reconstruct_location(location_id(r))) == "rn fresh room renamed"
    end
end
