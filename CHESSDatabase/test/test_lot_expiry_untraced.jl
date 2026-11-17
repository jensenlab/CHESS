# Lot expiry and the untraced lot. Every location is new (prefixed `lx`).

lx_share(t,component,lot) = only(filter(r->r.Component==component && isequal(r.Lot,lot),eachrow(t))).Quantity

@testset "a lot's expiry is stored and reconstructed" begin
    bottle = generate_location(Bottle1L,"lx expiry bottle")
    id = location_id(bottle)
    lot = Lot("Lx Supplier","LX-1","LXLOT1";quantity=1u"L",received=Date(2026,10,1),expires=Date(2027,10,1))
    observe(bottle,lot)
    @test reconstruct_lot(id) == lot
    @test reconstruct_lot(id).expires == Date(2027,10,1)
    @test CHESSCore.lot(reconstruct_location(id)).expires == Date(2027,10,1)

    # a lot with no expiry reads back as missing, and is still the same lot as one with an expiry
    plain = Lot("Lx Supplier","LX-1","LXLOT1";quantity=1u"L",received=Date(2026,10,1))
    other = generate_location(Bottle1L,"lx plain bottle")
    observe(other,plain)
    @test ismissing(reconstruct_lot(location_id(other)).expires)
    @test reconstruct_lot(location_id(other)) == plain
    @test plain == lot && isequal(reconstruct_lot(id).expires,Date(2027,10,1)) && !isequal(plain.expires,lot.expires)

    # trace_forward finds a lot by product and lot number, whatever its expiry
    observe(bottle[1,1],rgt"water",500u"mL")
    dest = generate_location(Bottle1L,"lx expiry dest")[1,1]
    upload(transfer!,bottle[1,1],dest,100u"mL")
    @test location_id(dest) in trace_forward(plain).WellID
    @test lx_share(trace_contents(location_id(dest)),rgt"water",lot) ≈ 100u"mL"
end

@testset "a database made before lots could expire gains the column on connecting" begin
    path = joinpath(mktempdir(),"old_expiry.db")
    create_db(path)
    connect_SQLite(path)
    @test CHESSDatabase._column_exists("ObservedLots","Expires")
    execute_db("ALTER TABLE ObservedLots DROP COLUMN Expires")
    @test !CHESSDatabase._column_exists("ObservedLots","Expires")
    connect_SQLite(path)
    @test CHESSDatabase._column_exists("ObservedLots","Expires")
    bottle = generate_location(Bottle1L,"lx migrated bottle")
    observe(bottle,Lot("Lx Supplier","LX-2","LXLOT2";expires=Date(2028,1,2)))
    @test reconstruct_lot(location_id(bottle)).expires == Date(2028,1,2)
    @test isempty(CHESSDatabase._missing_schema_pieces())
    connect_SQLite(file)
end

@testset "the untraced lot is reserved" begin
    @test is_untraced(untraced_lot)
    @test !is_untraced(Lot("Lx Supplier","LX-1","LXLOT1"))
    @test !is_untraced(missing) && !is_untraced(nothing)
    @test untraced_lot == untraced_lot && hash(untraced_lot) == hash(untraced_lot)
    @test_throws ArgumentError Lot("<untraced>","untraced","untraced")
    @test_throws ArgumentError observe(generate_location(Bottle1L,"lx untraced bottle"),untraced_lot)
    @test_throws ArgumentError observe!(build_location(Bottle1L,"lx eph untraced bottle"),untraced_lot)
    @test dict_to_lot(lot_to_dict(untraced_lot)) == untraced_lot
end

@testset "an observed increase is credited to the untraced lot" begin
    lot = Lot("Lx Supplier","LX-3","LXLOT3";quantity=1u"L",cost=10.0)
    src = generate_location(Bottle1L,"lx surplus bottle")
    observe(src,lot)
    observe(src[1,1],rgt"water",500u"mL")
    well = generate_location(Bottle1L,"lx surplus well")[1,1]
    id = location_id(well)
    upload(transfer!,src[1,1],well,100u"mL")
    @test nrow(trace_contents(id)) == 1

    # the well now shows 150 mL: the 50 mL more than the history accounts for is untraced
    before_surplus = get_last_sequence_id()
    observe(well,rgt"water",150u"mL")
    t = trace_contents(id)
    @test nrow(t) == 2
    @test lx_share(t,rgt"water",lot) ≈ 100u"mL"
    @test lx_share(t,rgt"water",untraced_lot) ≈ 50u"mL"
    @test !any(ismissing,t.Lot) # attributed to the marker, not to a missing lot
    @test reconstruct_cost(id) ≈ 1.0 # the untraced share has no cost, the lot's share does
    @test ismissing(reconstruct_cost(id;strict=true))

    # a second increase adds to the same untraced share
    observe(well,rgt"water",170u"mL")
    @test lx_share(trace_contents(id),rgt"water",untraced_lot) ≈ 70u"mL"

    # a decrease takes the same fraction of every share
    observe(well,rgt"water",85u"mL")
    t = trace_contents(id)
    @test lx_share(t,rgt"water",lot) ≈ 50u"mL"
    @test lx_share(t,rgt"water",untraced_lot) ≈ 35u"mL"

    # the same amount observed again changes nothing, whatever its unit
    observe(well,rgt"water",0.085u"L")
    @test lx_share(trace_contents(id),rgt"water",untraced_lot) ≈ 35u"mL"
    @test nrow(trace_contents(id)) == 2

    # transfers carry the untraced share on like any other
    out = generate_location(Bottle1L,"lx surplus out")[1,1]
    upload(transfer!,well,out,CHESSCore.quantity(stock(reconstruct_contents(id)))/2)
    @test lx_share(trace_contents(location_id(out)),rgt"water",untraced_lot) ≈ 17.5u"mL"

    # as of an earlier slot the surplus had not been observed
    @test nrow(trace_contents(id,before_surplus)) == 1
end

@testset "an observation into an empty well is not a surplus" begin
    lot = Lot("Lx Supplier","LX-4","LXLOT4")
    bottle = generate_location(Bottle1L,"lx first bottle")
    observe(bottle,lot)
    observe(bottle[1,1],rgt"water",1u"L")
    @test only(trace_contents(location_id(bottle[1,1]))).Lot == lot # the bottle's lot, as before
    bare = generate_location(Bottle1L,"lx bare bottle")
    observe(bare[1,1],rgt"water",1u"L")
    @test is_untraced(only(trace_contents(location_id(bare[1,1]))).Lot) # no lot to credit, so untraced
    @test !is_untraced(lot)
end

@testset "the untraced material of a well is one row" begin
    well = generate_location(Bottle1L,"lx one row bare")[1,1]
    observe(well,rgt"water",100u"mL")
    observe(well,rgt"water",130u"mL") # a surplus on top of material that never had a lot
    t = trace_contents(location_id(well))
    @test nrow(t) == 1 && is_untraced(only(t).Lot) && only(t).Quantity ≈ 130u"mL"
    @test !any(ismissing,t.Lot)
end

@testset "the expiry of a lot seen with different expiries" begin
    function mk(name,expires)
        bottle = generate_location(Bottle1L,name)
        observe(bottle,Lot("Lx Supplier","LX-5","LXLOT5";expires))
        observe(bottle[1,1],rgt"water",100u"mL")
        return bottle[1,1]
    end
    a = mk("lx exp a",missing)
    b = mk("lx exp b",Date(2027,6,1))
    c = mk("lx exp c",Date(2027,3,1))
    dest = generate_location(Bottle1L,"lx exp dest")[1,1]
    upload(transfer!,a,dest,50u"mL")
    @test ismissing(only(trace_contents(location_id(dest))).Lot.expires)
    upload(transfer!,b,dest,50u"mL")
    t = trace_contents(location_id(dest))
    @test nrow(t) == 1 && only(t).Quantity ≈ 100u"mL" # one lot, not split by expiry
    @test only(t).Lot.expires == Date(2027,6,1) # a given expiry stands over a missing one
    upload(transfer!,c,dest,50u"mL")
    t = trace_contents(location_id(dest))
    @test nrow(t) == 1 && only(t).Lot.expires == Date(2027,3,1) # conflicting expiries: the earlier
end
