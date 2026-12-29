# Bulk location queries. Every location is new (prefixed `lq`).

lq_room = generate_location("lq room")
lq_bench = generate_location("lq bench")
lq_b1 = generate_location(Bottle1L,"lq bottle 1")
lq_b2 = generate_location(Bottle1L,"LQ Bottle 2")
lq_plate = generate_location(WP96,"lq plate")
upload(move_into!,lq_room,lq_bench)
upload(move_into!,lq_bench,lq_b1)
lq_mv = upload(move_into!,lq_bench,lq_b2)
upload(move_into!,lq_bench,lq_plate)
lq_bc = Barcode(string(UUIDs.uuid4()),"lq barcode")
upload_barcode(lq_bc)
upload(assign_barcode!,lq_bc,lq_b1)

lq_ids(df) = Set(df.ID)

@testset "find_locations: filters" begin
    @test lq_ids(find_locations(name="lq bench")) == Set([location_id(lq_bench)])
    @test isempty(find_locations(name="LQ BENCH"))
    @test lq_ids(find_locations(name="LQ BENCH",ignorecase=true)) == Set([location_id(lq_bench)])
    kids = find_locations(parent=location_id(lq_bench))
    @test lq_ids(kids) == Set(location_id.([lq_b1,lq_b2,lq_plate]))
    @test all(kids.Kind .!= "")
    @test lq_ids(find_locations(parent=location_id(lq_bench),kind=:Bottle1L)) == Set(location_id.([lq_b1,lq_b2]))
    @test lq_ids(find_locations(barcode=barcode(lq_bc))) == Set([location_id(lq_b1)])
    @test location_id(lq_room) in find_locations(parent=nothing,kind=:GenericLocation).ID
    # wells are the children of their labware
    @test nrow(find_locations(parent=location_id(lq_plate))) == 96
    @test lq_ids(find_locations(parent=location_id(lq_plate),limit=5)) |> length == 5
    page1 = find_locations(parent=location_id(lq_plate),limit=40)
    page2 = find_locations(parent=location_id(lq_plate),limit=40,offset=40)
    @test isempty(intersect(page1.ID,page2.ID))
end

@testset "find_locations: as of a sequence, and activity" begin
    seq = get_sequence_id(lq_mv)
    @test !(location_id(lq_b2) in find_locations(parent=location_id(lq_bench),sequence_id=seq-1).ID)
    @test location_id(lq_b2) in find_locations(parent=location_id(lq_bench),sequence_id=seq).ID
    @test location_id(lq_b2) in find_locations(parent=nothing,sequence_id=seq-1).ID
    upload(deactivate!,lq_b2)
    @test !(location_id(lq_b2) in find_locations(active=true,parent=location_id(lq_bench)).ID)
    @test location_id(lq_b2) in find_locations(active=false,parent=location_id(lq_bench)).ID
    # a removal takes it out of the bench
    upload(remove_from_parent!,lq_b2)
    @test !(location_id(lq_b2) in find_locations(parent=location_id(lq_bench)).ID)
    # amending a move changes the answer
    update(move_into!,lq_room,lq_b2;replace=get_sequence_id(lq_mv))
    @test find_locations(name="LQ Bottle 2",sequence_id=get_sequence_id(lq_mv)).ParentID[1] == location_id(lq_room)
end

@testset "descendants" begin
    d = descendants(location_id(lq_room))
    @test Set(d[d.Depth .== 1,:ID]) == Set([location_id(lq_bench)])
    @test Set(d[d.Depth .== 2,:ID]) == Set(location_id.([lq_b1,lq_plate]))
    @test location_id(lq_plate[2,3]) in d[d.Depth .== 3,:ID]
    @test nrow(descendants(location_id(lq_room);max_depth=1)) == 1
    @test lq_ids(descendants(location_id(lq_room);kinds=[:Bottle1L])) == Set([location_id(lq_b1)])
    @test isempty(descendants(location_id(lq_b1[1,1])))
end

@testset "reconstruct_locations equals one-by-one reconstruction" begin
    ids = location_id.([lq_bench,lq_b1,lq_plate])
    locs = reconstruct_locations(ids)
    @test location_id.(locs) == ids
    @test name.(locs) == name.(reconstruct_location.(ids))
end

@testset "find_locations: the routing threshold changes the path, not the rows" begin
    per_entry = CHESSDatabase._CANDIDATES_PER_LEDGER_ENTRY
    old = per_entry[]
    upload(deactivate!,lq_b2)
    for i in 1:12
        upload(move_into!,lq_bench,generate_location(Bottle1L,"lq many $i"))     # more bottles than the minimum limit of 10
    end
    parent = location_id(lq_bench)
    filters = (
        (kind=:Bottle1L,),
        (kind=:Bottle1L,active=true),
        (kind=:Bottle1L,active=false),
        (kind=:WP96,),
        (kind=:GenericLocation,),
        (parent=parent,),
        (parent=parent,kind=:Bottle1L),
        (parent=parent,active=true),
        (parent=nothing,kind=:GenericLocation),
        (name="lq plate",),
        (name="lq plate",kind=:WP96),
        (name="lq bottle 1",ignorecase=true),
        (barcode=barcode(lq_bc),),
        (kind=:Bottle1L,limit=1),
        (kind=:Bottle1L,limit=1,offset=1))
    try
        for f in filters
            per_entry[] = 0.0      # the minimum limit of 10 candidates
            low = find_locations(; f...)
            per_entry[] = 1.0
            high = find_locations(; f...)
            global_rows = CHESSDatabase._find_locations_global(; f...)
            @test isequal(low,high)
            @test isequal(low,global_rows)
        end
        per_entry[] = 0.0
        @test CHESSDatabase._candidate_limit() == 10
        per_entry[] = 1.0
        @test CHESSDatabase._candidate_limit() > 10
        # the routing itself: a kind of more than the limit goes to the one-pass query, a smaller one stays filter-first
        n_bottles = query_db("SELECT COUNT(*) AS n FROM Locations WHERE Type = 'Bottle1L'").n[1]
        @test n_bottles > 10
        per_entry[] = 0.0
        @test CHESSDatabase._location_candidates(:Bottle1L,nothing,missing,nothing,false) === nothing       # over the limit: one pass
        @test CHESSDatabase._location_candidates(nothing,"lq plate",missing,nothing,false) isa Vector{Int}  # under it: filter first
        @test CHESSDatabase._location_candidates(nothing,nothing,parent,nothing,false) === nothing           # 14 children of the bench
        per_entry[] = 1.0
        @test length(CHESSDatabase._location_candidates(:Bottle1L,nothing,missing,nothing,false)) == n_bottles
        per_entry[] = (n_bottles - 1) / get_last_ledger_id()
        @test CHESSDatabase._candidate_limit() == max(10,n_bottles - 1)
    finally
        per_entry[] = old
    end
end
