# Slot recording: where a labware sits in its parent (slot, anchor cell, rotation, stack end) is stored with every
# movement, observed parent and encumbered movement, restored by reconstruction (from the ledger and from a cache), and
# a location row records its product by name and content hash, a well's capacity as a value and an instrument's configuration.

# the products come from product_fixtures.jl, included by build_test_database.jl

pl_slot(id) = (r=query_db("SELECT Slot FROM Movements WHERE Child = ? ORDER BY ID DESC LIMIT 1",(id,)); nrow(r) == 0 ? nothing : r.Slot[1])
pl_ids(locs) = location_id.(locs)

@testset "location rows: product, hash, capacity and configuration" begin
    tube=generate_location(DbTestTube,"pl row tube")
    row=query_db("SELECT * FROM Locations WHERE ID = ?",(location_id(tube),))[1,:]
    @test row.Type == "DbTestTube"
    @test row.TypeHash == content_hash(DbTestTube)
    @test ismissing(row.Capacity) && ismissing(row.ConfigurationName)

    well=query_db("SELECT * FROM Locations WHERE ID = ?",(location_id(tube[1,1]),))[1,:]
    @test well.Type == "Well:1000.0"
    @test well.Capacity == 1000.0 && well.CapacityUnit == "µL"
    @test ismissing(well.TypeHash)

    room=generate_location("pl row room")
    row=query_db("SELECT * FROM Locations WHERE ID = ?",(location_id(room),))[1,:]
    @test row.Type == "GenericLocation" && ismissing(row.TypeHash) && ismissing(row.Capacity)

    cfg=test_fixture_entry(InstrumentConfiguration,"db_test_reader","description = \"test configuration\"\ninstrument = \"PlateReaderModelX\"\n")
    cobra=generate_location(cfg,"pl row cobra")
    row=query_db("SELECT * FROM Locations WHERE ID = ?",(location_id(cobra),))[1,:]
    @test row.ConfigurationName == "db_test_reader" && row.ConfigurationHash == content_hash(cfg)
    back=reconstruct_location(location_id(cobra))
    @test CHESSCore.configuration(back) === CHESSCore.configuration(cobra)
    @test is_capable(back) == is_capable(cobra)
end

@testset "a product that changed since a location was recorded is reported" begin
    tube=generate_location(DbTestTube,"pl changed tube")
    execute_db("UPDATE Locations SET TypeHash = ? WHERE ID = ?",("0"^64,location_id(tube)))
    empty!(CHESSDatabase._changed_entries_warned)
    @test_logs (:warn,r"has changed since a location was recorded") reconstruct_location(location_id(tube))
    @test_logs reconstruct_location(location_id(tube)) # reported once
end

@testset "a movement into an open slot records the slot and placement" begin
    rack=generate_location(DbTestRack,"pl rack")
    t1=generate_location(DbTestTube,"pl rack tube 1")
    t2=generate_location(DbTestTube,"pl rack tube 2")
    upload(move_into!,rack,t1;slot="A2")
    upload(move_into!,rack,t2)  # the first open slot that fits
    r1=query_db("SELECT * FROM Movements WHERE Child = ?",(location_id(t1),))[1,:]
    @test r1.Slot == "A2" && r1.AnchorRow == 1 && r1.AnchorCol == 1 && r1.Rotation == 0 && r1.StackEnd == "top"
    @test pl_slot(location_id(t2)) == "A1"

    p=reconstruct_parent(location_id(t1))
    @test location_id(CHESSCore.parent(p)) == location_id(rack)
    @test CHESSCore.slot(p) == "A2" && CHESSCore.placement(p) == CHESSCore.Placement()

    rc=reconstruct_children(location_id(rack))
    occupants=[c for c in children(rc) if c isa Labware]
    @test Set(pl_ids(occupants)) == Set(pl_ids([t1,t2]))
    @test Dict(location_id(c)=>CHESSCore.slot(c) for c in occupants) == Dict(location_id(t1)=>"A2",location_id(t2)=>"A1")
    @test all(c -> CHESSCore.parent(c) === rc,occupants)

    # leaving the slot, into a location with no slots and then nowhere, clears the placement
    room=generate_location("pl rack room")
    upload(move_into!,room,t1)
    @test ismissing(pl_slot(location_id(t1)))
    @test CHESSCore.slot(reconstruct_parent(location_id(t1))) === nothing
    @test pl_ids([c for c in children(reconstruct_children(location_id(rack))) if c isa Labware]) == [location_id(t2)]
    upload(remove_from_parent!,t2)
    @test ismissing(pl_slot(location_id(t2)))
    @test isempty([c for c in children(reconstruct_children(location_id(rack))) if c isa Labware])
end

@testset "a cell-grid slot records the anchor cell and rotation" begin
    block=generate_location(DbTestBlock,"pl block")
    t1=generate_location(DbTestTube,"pl block tube 1")
    t2=generate_location(DbTestTube,"pl block tube 2")
    upload(move_into!,block,t1;slot="block",placement=CHESSCore.Placement(;anchor=(1,2)))
    upload(move_into!,block,t2;slot="block",placement=CHESSCore.Placement(;anchor=(2,3),rotation=180))
    r2=query_db("SELECT * FROM Movements WHERE Child = ?",(location_id(t2),))[1,:]
    @test (r2.AnchorRow,r2.AnchorCol,r2.Rotation) == (2,3,180)

    for loc in (reconstruct_parent(location_id(t2)),)
        @test CHESSCore.placement(loc) == CHESSCore.Placement(;anchor=(2,3),rotation=180)
    end
    got=Dict(location_id(c)=>CHESSCore.placement(c) for c in children(reconstruct_children(location_id(block))) if c isa Labware)
    @test got[location_id(t1)] == CHESSCore.Placement(;anchor=(1,2))
    @test got[location_id(t2)] == CHESSCore.Placement(;anchor=(2,3),rotation=180)

    # the move is validated when it is made: the cell is taken and a quarter turn is not allowed
    t3=generate_location(DbTestTube,"pl block tube 3")
    @test_throws PlacementError upload(move_into!,block,t3;slot="block",placement=CHESSCore.Placement(;anchor=(1,2)))
    @test_throws PlacementError upload(move_into!,block,t3;slot="block",placement=CHESSCore.Placement(;anchor=(1,1),rotation=90))
    @test nrow(query_db("SELECT 1 FROM Movements WHERE Child = ?",(location_id(t3),))) == 0
end

@testset "a stack records the end an occupant went in at, and reconstruction replays the order" begin
    mag=generate_location(DbTestMagazine,"pl magazine")
    plates=[generate_location(DbTestPlate,"pl stack plate $i") for i in 1:4]
    order(m) = pl_ids([c for c in children(m) if c isa Labware])
    upload(move_into!,mag,plates[1];placement=CHESSCore.Placement(;stack_end=:top))
    upload(move_into!,mag,plates[2];placement=CHESSCore.Placement(;stack_end=:top))
    upload(move_into!,mag,plates[3];placement=CHESSCore.Placement(;stack_end=:bottom))
    @test query_db("SELECT StackEnd FROM Movements WHERE Child = ?",(location_id(plates[3]),)).StackEnd == ["bottom"]
    expected=pl_ids(plates[[3,1,2]])
    @test order(mag) == expected
    @test order(reconstruct_children(location_id(mag))) == expected

    @test_throws CHESSCore.PlacementError upload(move_into!,mag,plates[4]) # full
    # only an end can be taken out
    @test_throws CHESSCore.FixedMembershipError upload(move_into!,generate_location("pl stack room"),plates[1])
    upload(move_into!,generate_location("pl stack room 2"),plates[2]) # the top
    @test order(reconstruct_children(location_id(mag))) == pl_ids(plates[[3,1]])
    upload(move_into!,mag,plates[2];placement=CHESSCore.Placement(;stack_end=:bottom))
    @test order(reconstruct_children(location_id(mag))) == pl_ids(plates[[2,3,1]])

    # a cache keeps the occupants, their slots and the order; later movements replay on top of it
    cache(mag)
    @test order(reconstruct_children(location_id(mag))) == pl_ids(plates[[2,3,1]])
    cached=query_db("SELECT c.ChildID,c.Slot,c.StackEnd FROM CachedChildren c WHERE c.CachedChildSetID = (SELECT ChildSetID FROM CachedDescendants WHERE LocationID = ? ORDER BY ID DESC LIMIT 1) ORDER BY c.ID",(location_id(mag),))
    @test cached.ChildID == pl_ids(plates[[2,3,1]]) && all(==("stack"),cached.Slot) && cached.StackEnd == ["bottom","bottom","top"]
    upload(move_into!,generate_location("pl stack room 3"),plates[1]) # the top
    @test order(reconstruct_children(location_id(mag))) == pl_ids(plates[[2,3]])
    @test order(reconstruct_location(location_id(mag))) == pl_ids(plates[[2,3]])
end

@testset "a cache of a labware keeps the slots of its occupants" begin
    rack=generate_location(DbTestRack,"pl cached rack")
    t1=generate_location(DbTestTube,"pl cached tube 1")
    t2=generate_location(DbTestTube,"pl cached tube 2")
    upload(move_into!,rack,t1;slot="A2")
    cache(rack)
    upload(move_into!,rack,t2;slot="A1")
    rc=reconstruct_children(location_id(rack))
    @test Dict(location_id(c)=>CHESSCore.slot(c) for c in children(rc) if c isa Labware) == Dict(location_id(t1)=>"A2",location_id(t2)=>"A1")
    # the same occupants in other slots are a different child set from the same occupants in these slots
    cache(rack)
    sets(r)=unique(query_db("SELECT ChildSetID FROM CachedDescendants WHERE LocationID = ? ORDER BY ID",(location_id(r),)).ChildSetID)
    @test length(sets(rack)) == 3 # empty, t1, t1 and t2
    r2=generate_location(DbTestRack,"pl cached rack 2")
    upload(move_into!,r2,t1;slot="A1") # t1 has moved: the same occupants in another slot
    cache(r2)
    @test CHESSCore.slot(only(c for c in children(reconstruct_children(location_id(r2))) if c isa Labware)) == "A1"
end

@testset "an observed parent records the slot" begin
    rack=generate_location(DbTestRack,"pl observed rack")
    t=generate_location(DbTestTube,"pl observed tube")
    upload(observe!,t,rack;slot="A2")
    row=query_db("SELECT * FROM ObservedParents WHERE Child = ?",(location_id(t),))[1,:]
    @test row.Slot == "A2" && row.AnchorRow == 1 && row.Rotation == 0 && row.StackEnd == "top"
    @test CHESSCore.slot(reconstruct_parent(location_id(t))) == "A2"
    @test Dict(location_id(c)=>CHESSCore.slot(c) for c in children(reconstruct_children(location_id(rack))) if c isa Labware) == Dict(location_id(t)=>"A2")
    @test observation_discrepancies([location_id(t),location_id(rack)]).Facet == ["parent"] # the tube was predicted to be nowhere
end

@testset "an encumbered movement records the slot" begin
    rack=generate_location(DbTestRack,"pl planned rack")
    t=generate_location(DbTestTube,"pl planned tube")
    exp_id=upload_experiment("pl placements","Ben")
    p_id=upload_protocol(exp_id,"pl placement protocol")
    e_id=encumber(p_id,move_into!,rack,t;slot="A2")
    row=query_db("SELECT * FROM EncumberedMovements WHERE EncumbranceID = ?",(e_id,))[1,:]
    @test row.Slot == "A2" && row.AnchorCol == 1
    planned=reconstruct_parent(location_id(t);encumbrances=true)
    @test location_id(CHESSCore.parent(planned)) == location_id(rack) && CHESSCore.slot(planned) == "A2"
    @test Dict(location_id(c)=>CHESSCore.slot(c) for c in children(reconstruct_children(location_id(rack);encumbrances=true)) if c isa Labware) == Dict(location_id(t)=>"A2")
    @test isempty([c for c in children(reconstruct_children(location_id(rack))) if c isa Labware]) # not yet real
end

@testset "slots in a tick" begin
    rack=generate_location(DbTestRack,"pl tick rack")
    t=generate_location(DbTestTube,"pl tick tube")
    upload_tick((move_into!,rack,t,(slot="A2",)))
    @test pl_slot(location_id(t)) == "A2"
end
