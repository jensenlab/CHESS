using CHESSCore, Test, Unitful, AbstractTrees, DataFrames, Dates, CHESSRendering

include("core_fixtures.jl")
include("elemental_formula.jl")
include("registry.jl")
include("geometry.jl")
include("products.jl")
include("chemistry.jl")
include("recipes.jl")
include("organisms.jl")
include("dna.jl")

# test new unit parsing
@testset "NewUnitParsing" begin
    @test uparse("OD",unit_context=[Unitful,JensenLabUnits])==u"OD"
    @test uparse("RFU",unit_context=[Unitful,JensenLabUnits])==u"RFU"
    @test uparse("X",unit_context=[Unitful,JensenLabUnits])==u"X"
end

x="water"
y="EAL_01"
@testset "ChemicalTypes" begin
    @test rgt"paba" isa Solid
    @test rgt"water" isa Liquid
    @test reagentparse(x,reagent_context=[CHESSCore,TestChemOrg]) == rgt"water"
    @test org"EAL_01" isa Strain
    @test orgparse(y,org_context=[CHESSCore,TestChemOrg]) == org"EAL_01"
    @test loc"TPlate96" === TPlate96 # loc"..." looks a product up in the registry
    @test attr"TestHumidity" === TestChemOrg.TestHumidity # attr"..." mirrors loc"..."'s lab-module search
    @test read"TestpH" === TestChemOrg.TestpH # read"..." mirrors loc"..."'s lab-module search
    @test stock"test_stock_recipe" === TestChemOrg.test_stock_recipe # stock"..." mirrors loc"..."'s lab-module search
end

module StockRegistryTest
using CHESSCore, Unitful
using Main: TestChemOrg
const unregistered_intermediate = 1u"mL" * TestChemOrg.water # a bare const, never registered via @stock
@stock registered_recipe 2u"mL" * TestChemOrg.water
end
CHESSCore.register_lab(StockRegistryTest)

# @stock's `const` declaration is only valid at top-level scope, so the duplicate-registration
# attempt has to happen here (not inside a @testset body) -- the haskey check is against the
# already-merged central registry, so re-using the same name from anywhere throws.
stock_duplicate_error = try
    @eval @stock registered_recipe 1u"mL" * TestChemOrg.water
    nothing
catch e
    e
end

@testset "@stock registers a recipe; a bare const Stock does not" begin
    @test haskey(stock_recipes, :registered_recipe)
    @test stock_recipes[:registered_recipe] === StockRegistryTest.registered_recipe
    @test stock"registered_recipe" === StockRegistryTest.registered_recipe

    # a plain `const` Stock binding, never passed through @stock, is NOT reachable via stock"..."
    @test !haskey(stock_recipes, :unregistered_intermediate)
    @test_throws ArgumentError stock"unregistered_intermediate"

    # duplicate registration under the same name throws
    @test stock_duplicate_error isa DuplicateEntryError
end

@testset "registry entries print as their type and name" begin
    @test repr(TPlate96) == "LabwareProduct(\"TPlate96\")"
    @test repr(ThermostatHead) == "HeadProduct(\"ThermostatHead\")"
    @test repr(THotel) == "InstrumentProduct(\"THotel\")"
end

@testset "registry_summary assembles all categories from a lab module" begin
    summary = registry_summary([CHESSCore,TestChemOrg])

    @test any(r -> r.name === :water && r.module_ === TestChemOrg, summary.reagents)
    @test any(c -> c.name === Symbol("TestNa⁺") && c.module_ === TestChemOrg, summary.species)
    @test any(s -> s.name === :test_stock_recipe && s.module_ === TestChemOrg, summary.stocks)
    @test any(o -> o.name == "EAL_01" && o.scientific_name == "Examplococcus alpha", summary.organisms)
    @test any(l -> l.name == "TPlate96" && l.kind == :labware, summary.locations)
    @test any(l -> l.name == "THotel" && l.kind == :instrument && l.is_instrument, summary.locations)
    @test any(a -> a.name === :TestHumidity && a.unit == u"percent", summary.attributes)
    @test any(r -> r.name === :TestpH, summary.reads)
end

@testset "Kinds are not exported -- attr_str/read_str are the collision-safe lookup" begin
    @test !(:TestHumidity in names(TestChemOrg))
    @test !(:TestpH in names(TestChemOrg))
    @test isdefined(TestChemOrg,:TestHumidity) # still a real const binding, just not exported
    @test isdefined(TestChemOrg,:TestpH)
end

const FnKindLookup = add_attribute_kind!(:FnKindLookup, u"°C")
@testset "add_attribute_kind! and add_read_kind!" begin
    @test attr"FnKindLookup" === FnKindLookup
    k = add_attribute_kind!(:FnKindTemp, u"°C")
    @test k isa AttributeKind && attribute_kinds[:FnKindTemp] === k
    @test add_attribute_kind!("FnKindTemp", u"°C") === k
    @test_throws DuplicateEntryError add_attribute_kind!(:FnKindTemp, u"K")
    @test k(10u"°C") isa Attribute

    r = add_read_kind!(:FnKindAbs; unit=u"percent")
    @test is_quantitative(r) && read_kinds[:FnKindAbs] === r
    q = add_read_kind!(:FnKindResult; allowed_values=["Positive","Negative"])
    @test is_qualitative(q) && q("Positive") isa Read
    @test_throws ArgumentError q("Maybe")
    @test add_read_kind!(:FnKindResult; allowed_values=["Negative","Positive"]) === q
    @test_throws DuplicateEntryError add_read_kind!(:FnKindResult)
    @test_throws ArgumentError add_read_kind!(:FnKindBad; unit=u"percent", allowed_values=["a"])
end




a=100u"mL"*rgt"water" #solution
b=10u"g"*rgt"paba" # mixture
c=5u"g"*rgt"iron_nitrate" #mixture
d=10u"mL"*rgt"glycerol" #solution
e=1u"OD*mL"*org"EAL_01"

@testset "Stocks" begin
    @test a isa Solution
    @test b isa Mixture
    @test e isa Culture
    @test volume_estimate(b) == quantity(b)/density(rgt"paba") # volume estimate method
    @test 1u"mol"*rgt"paba" == convert(u"g",1u"mol",rgt"paba")*rgt"paba" # equivalence of the mass vs mol constructors
    @test 0.01u"kg"*rgt"paba" == b # equivalence of unit changes
end

@testset "reagent_display / show consolidation" begin
    out_solids,out_liquids,out_organisms = reagent_display(b)
    @test out_solids["4-aminobenzoic acid"]["Amount"] == (10.0,"g")
    @test out_solids["4-aminobenzoic acid"]["Concentration"] == (100.0,"percent")
    @test isempty(out_liquids)

    ac = a+c
    sol_ac,liq_ac,_ = reagent_display(ac)
    @test liq_ac["water"]["Concentration"] == (100.0,"percent") # same-dimension branch: percent
    @test sol_ac["Iron Nitrate"]["Amount"] == (5.0,"g")
    @test sol_ac["Iron Nitrate"]["Concentration"] == (0.05,"g/mL") # cross-dimension branch: mass/volume

    str = sprint(show, MIME"text/plain"(), b)
    @test occursin("reagent(s)",str)
    @test !occursin("chemical(s)",str)
    @test occursin("Name",str)
    @test occursin("Amount",str)
    @test occursin("4-aminobenzoic acid",str) # descriptive name shown alongside the symbol

    # _reagent_table's empty-dict path doesn't error
    arr,amt,conc = CHESSCore._reagent_table(CHESSCore.SolidDict(), 1u"mL")
    @test isempty(arr) && isempty(amt) && isempty(conc)
end

@testset "_pretty_quantity: prefix in [1,1000), 3 significant figures" begin
    P = CHESSCore._pretty_quantity
    @test P(2u"mg") == "2.00 mg"
    @test P(0.002u"g") == "2.00 mg"
    @test P(0.198u"mL") == "198 μL"
    @test P(1500u"mL") == "1.50 L"
    @test P(0.01u"g/mL") == "10.0 mg mL⁻¹"       # concentrations keep the per-mL denominator
    @test P(0.004u"mL*OD") == "4.00 μL OD"        # Biomass
    @test P(100u"percent") == "100 %"             # no ladder: unit kept, sig figs applied
    @test P(0.02u"OD") == "0.0200 OD"
    @test P(999.6u"µL") == "1.00 mL"              # rounding carries into the next prefix up
    @test P(2e-12u"g") == "0.00200 ng"            # clamped to the smallest prefix
    @test P(0u"mL") == "0 mL"
    @test P(Inf*u"OD") == "Inf OD"
    @test P(missing) == "missing"
    @test P(1.23456u"g"; sigdigits=5) == "1.2346 g"

    # a small amount in a well-sized stock is readable in the stock's own display
    str = sprint(show, MIME"text/plain"(), 2u"mg"*rgt"paba" + 200u"µL"*rgt"water")
    @test occursin("200 μL Solution",str)
    @test occursin("2.00 mg",str)
    @test occursin("10.0 mg mL⁻¹",str)
end


@testset "MixingArithmetic" begin
    @test c+b isa Mixture
    @test a+c isa Solution
    @test a+e isa Culture
    @test a==a+Empty() #identity
    @test a-a == Empty() #identity
    @test allequal([a+b+c , b+c+a , c+a+b]) #commutative property
    @test ((a+b)+c)==(a + (b+c)) #associative property
    @test a+b+c+d-(b+d) == a+c # subtraction
    @test_throws CHESSCore.MixingError a-b # removing paba from pure water results in a mixing error ->  violation of non-negativity constraints on masses and volumes
    @test 3*a == a+a+a # scalar multiplication
    @test a * 3 == 3 * a # scalar multiplication  commutative property
    @test a/3 == 1/3 * a # scalar division
    @test 3*(a+e) == a+a+a+e+e+e # scalar multiplication also scales organism biomass
    @test e+a-e == a # biomass fully cancels, so identity holds for cultures too
    @test e-e == Empty() # biomass can now be fully removed, unlike the old presence-only model
    @test quantity(10u"mL"*a) == 10u"mL" # quantity multiplcation
    @test quantity(10u"mL"*((10/3)*a)) == 10u"mL" # floating point quantity multiplication
    @test 10u"mL" *a == a * 10u"mL" # commutative property
end


@testset "Locations" begin
    @test CHESSCore.slot(l1) == "A1"
    @test occupancy(hotel1)==1//1 # four drawers in the four drawer seats
    @test occupancy(dr1)==1//1 # two plates in the two plate seats
    @test_throws CHESSCore.PlacementError can_move_into(hotel1,main_room)
    @test_throws CHESSCore.LockedLocationError can_move_into(main_room,dr1)
    @test_throws CHESSCore.AlreadyLocatedInError can_move_into(test_lab,main_room)
    @test in(main_room, test_lab) == true
    @test in(plate1, test_lab) == true
    @test CHESSCore.softequal(test_lab,deepcopy(test_lab)) ==true
    @test CHESSCore.softequal(l1,deepcopy(l1)) == true
end


w1=Well(1,"testwell1",Well1000000;stock=a)
w2=Well(2,"testwell2",Well10000;stock=b)

# Fresh, purpose-built, standalone (parent=nothing) fixtures per assertion -- each is mutated
# directly with the `!` form. Standalone wells aren't part of any tree, so mutating them in place
# doesn't risk affecting anything else; this replaces the old drain/sterilize/empty/transfer
# non-mutating variants, which were removed (see reconstruct_location/build_location docstrings for
# the actual preview pattern).
w3_sterilized=Well(3,"w3-sterilize",Well1000000;stock=(a/10)+e)
sterilize!(w3_sterilized)

w3_drained=Well(3,"w3-drain",Well1000000;stock=(a/10)+e)
drain!(w3_drained)

w3_emptied=Well(3,"w3-empty",Well1000000;stock=(a/10)+e)
empty!(w3_emptied)

w3_both=Well(3,"w3-both",Well1000000;stock=(a/10)+e)
drain!(w3_both)
sterilize!(w3_both)

transfer_donor=Well(4,"transfer-donor",Well10000;stock=b)
transfer_recipient=Well(5,"transfer-recipient",Well1000000;stock=(a/10)+e)
transfer!(transfer_donor,transfer_recipient,5u"g")

@testset "Wells" begin
   @test stock(w1)==a
   @test CHESSCore.wellcapacity(w1)==1u"L"
   @test stock(w3_sterilized) == a/10 # removes the organisms only
   @test stock(w3_drained) == e
   @test stock(w3_emptied)==Empty()
   @test stock(w3_emptied) == stock(w3_both) # empty == dump |> sterilize
   @test stock(transfer_recipient) == ((a/10)+e) + b/2
   @test_throws MixingError transfer!(Well(6,"w2b",Well10000;stock=b),Well(7,"w1b",Well1000000;stock=a),20u"g") # try to transfer 20 g from a 10 g stock of paba
   @test_throws WellCapacityError Well(8,"testwell4",Well10000;stock=a) # try to put a 100mL stock in a 10 mL well
end


@testset "Environments" begin
    @test Temperature(10u"°C") == Temperature(10u"°C")
    @test Temperature(10u"°C") != Temperature(1u"°C")
    @test environment(test_lab)==environment(main_room)
    @test environment(hotel1)==environment(dr1)
end


@testset "Products are shared" begin
    # every TPlate96 instance holds the same product entry
    @test CHESSCore.product(plate1) === TPlate96
    @test CHESSCore.product(st2) === TPlate96
    @test CHESSCore.lookup_product("TPlate96") === TPlate96
    @test loc"TPlate96" === TPlate96
    @test_throws UnknownEntryError CHESSCore.lookup_product("NoSuchProduct")
    @test build_location(TPlate96,"another") isa Labware
    @test build_location("a room") isa CHESSCore.GenericLocation
    @test CHESSCore.wellcapacity(TPlate96) == 200u"µL"
    @test CHESSCore.wellcapacity(plate1[1,1]) == 200u"µL"
    @test CHESSCore.wellcapacity(TTubeBox) === missing
end

@testset "Capability comes from the heads of a product" begin
    inst = build_location(CapableInstrumentKind,"capable instrument")
    @test inst isa Labware
    @test is_capable(inst)
    @test CHESSCore.performable_operations(inst) == Set([move_into!,transfer!,set_attribute!,record_read!])
    @test !is_capable(build_location(IncapableInstrumentKind,"incapable instrument"))
    @test isempty(CHESSCore.performable_operations(build_location(IncapableInstrumentKind,"i")))
    @test CHESSCore.actuatable_attributes(build_location(IncubatorModelX,"x")) == Set([:Temperature])
    @test !is_capable(plate1)
    @test !is_capable(test_lab)
    @test isempty(CHESSCore.actuatable_attributes(test_lab))
    @test isnothing(CHESSCore.configuration(inst))
end

@testset "Placement into open slots" begin
    drawer = build_location(TDrawer,"placement drawer")
    p1 = build_location(TPlate96,"placed 1")
    p2 = build_location(TPlate96,"placed 2")
    @test_throws ArgumentError can_move_into(drawer,p1;slot="Z9")
    @test can_move_into(drawer,p1).name == "A1" # no slot named: the first that takes it
    move_into!(drawer,p1;slot="A2")
    @test CHESSCore.slot(p1) == "A2"
    @test can_move_into(drawer,p2).name == "A1"
    move_into!(drawer,p2) # first free slot
    @test CHESSCore.slot(p2) == "A1"
    @test_throws PlacementError move_into!(drawer,build_location(TPlate96,"placed 3")) # both slots taken
    @test_throws PlacementError move_into!(p1,p2) # a plate has no open slots
    remove_from_parent!(p1); remove_from_parent!(p2)
    move_into!(drawer,p1;slot="A1")
    @test CHESSCore.slot(p1) == "A1"
    @test CHESSCore.placement(p1) == CHESSCore.Placement()
    @test p1.parent === drawer
    @test occupancy(drawer) == 1//2
    @test_throws CHESSCore.PlacementError move_into!(drawer,p2;slot="A1") # taken
    move_into!(drawer,p2;slot="A2")
    @test occupancy(drawer) == 1//1
    msg = sprint(showerror,CHESSCore.PlacementError(drawer,p2,["slot A1 is taken"]))
    @test occursin("Placement Error",msg) && occursin("slot A1 is taken",msg)
    # a slot holds only what it declares: the drawer fits plates, not a bottle
    @test_throws CHESSCore.PlacementError can_move_into(drawer,build_location(TBottle1L,"bottle");slot="A1")
    # leaving the drawer frees the slot and forgets the placement
    CHESSCore.remove_from_parent!(p1)
    @test isnothing(CHESSCore.slot(p1)) && isnothing(CHESSCore.placement(p1))
    @test occupancy(drawer) == 1//2
    move_into!(drawer,p1;slot="A1")
    @test occupancy(drawer) == 1//1
    # moving to another labware releases the old slot
    other = build_location(TDrawer,"other drawer")
    move_into!(other,p1;slot="A2")
    @test p1.parent === other && CHESSCore.slot(p1) == "A2"
    @test occupancy(drawer) == 1//2
    # a non-labware child has no slot to take
    @test_throws CHESSCore.PlacementError can_move_into(drawer,build_location("a room");slot="A1")
    # a generic location takes any child, with no limit
    room = build_location("capacity-free room")
    for i in 1:30
        move_into!(room,build_location("child $i"))
    end
    @test length(children(room)) == 30
end

@testset "Many open slots" begin
    box = build_location(TTubeBox,"cell box")
    tube = build_location(TRackTube,"tube")
    @test CHESSCore.slots(box) == CHESSCore.slots(TTubeBox)
    @test occupancy(box) == 0//1
    @test can_move_into(box,tube).name == "A1" # first of the 96 open slots
    move_into!(box,tube;slot="A1")
    @test occupancy(box) == 1//96
end

@testset "Stack slots are reached at their ends" begin
    magazine = fixture_entry(InstrumentProduct,"TStackMagazine","""
vendor = "Test"
catalog_number = "TStackMagazine"
product_name = "TStackMagazine"
[layout]
[[layout.slots]]
name = "pile"
x = "0 mm"
y = "0 mm"
form = "stack"
capacity = 2
ends = ["top"]
accepts = ["TFootprint"]
[layout.slots.envelope]
kind = "box"
length = "140 mm"
width = "95 mm"
height = "40 mm"
[layout.source]
$_est
""")
    stack = build_location(magazine,"magazine")
    a, b, c = (build_location(TPlate96,"stacked $i") for i in 1:3)
    move_into!(stack,a;slot="pile")
    move_into!(stack,b;slot="pile")
    @test occupancy(stack) == 1//1
    @test_throws CHESSCore.PlacementError move_into!(stack,c;slot="pile") # full
    # only the top of the pile can leave
    @test_throws FixedMembershipError CHESSCore.remove_from_parent!(a)
    @test_throws FixedMembershipError move_into!(main_room,a)
    CHESSCore.remove_from_parent!(b)
    @test occupancy(stack) == 1//2
    CHESSCore.remove_from_parent!(a)
    @test occupancy(stack) == 0//1
    @test_throws CHESSCore.PlacementError move_into!(stack,c;slot="pile",placement=CHESSCore.Placement(stack_end=:bottom)) # not reached at the bottom
end

@testset "Cell-grid slots take a block of cells" begin
    block = fixture_entry(InstrumentProduct,"TCellBlock","""
vendor = "Test"
catalog_number = "TCellBlock"
product_name = "TCellBlock"
[layout]
[[layout.slots]]
name = "block"
x = "0 mm"
y = "0 mm"
form = "cell_grid"
rows = 2
cols = 4
pitch_x = "9 mm"
pitch_y = "9 mm"
accepts = ["TRackBore"]
[layout.slots.envelope]
kind = "box"
length = "40 mm"
width = "20 mm"
height = "40 mm"
[layout.source]
$_est
""")
    bk = build_location(block,"block")
    t1, t2, t3 = (build_location(TRackTube,"cell tube $i") for i in 1:3)
    @test occupancy(bk) == 0//1
    move_into!(bk,t1;placement=CHESSCore.Placement(anchor=(1,1)))
    @test occupancy(bk) == 1//8
    @test_throws CHESSCore.PlacementError move_into!(bk,t2;placement=CHESSCore.Placement(anchor=(1,1))) # taken
    @test_throws CHESSCore.PlacementError move_into!(bk,t2;placement=CHESSCore.Placement(anchor=(3,1))) # outside the grid
    move_into!(bk,t2;placement=CHESSCore.Placement(anchor=(2,4)))
    @test occupancy(bk) == 2//8
    CHESSCore.remove_from_parent!(t1)
    @test occupancy(bk) == 1//8
    move_into!(bk,t3;placement=CHESSCore.Placement(anchor=(1,1)))
    @test occupancy(bk) == 2//8
end

@testset "Mounted heads come from the configuration" begin
    register!(HoldingInterface("TMount","core test head mount",missing,missing,(;)))
    fixture_entry(HeadProduct,"TMountedHead","""
vendor = "Test"
catalog_number = "TMountedHead"
product_name = "TMountedHead"
interfaces = ["TMount"]
[body]
[body.shape]
kind = "box"
length = "50 mm"
width = "50 mm"
height = "50 mm"
[body.source]
$_est
[capabilities]
performable_operations = ["transfer!"]
actuatable_attributes = ["Temperature"]
[capabilities.source]
$_est
""")
    bare = fixture_entry(InstrumentProduct,"TBareInstrument","""
vendor = "Test"
catalog_number = "TBareInstrument"
product_name = "TBareInstrument"
[layout]
[[layout.slots]]
name = "mount"
x = "0 mm"
y = "0 mm"
accepts = ["TMount"]
[layout.slots.envelope]
kind = "box"
length = "60 mm"
width = "60 mm"
height = "60 mm"
[layout.source]
$_est
""")
    config = fixture_entry(InstrumentConfiguration,"TMountedConfig","""
description = "bare instrument with a mounted head"
instrument = "TBareInstrument"
[[installed]]
slot = "mount"
head = "TMountedHead"
""")
    plain = build_location(bare,"no head")
    @test !is_capable(plain)
    @test isempty(CHESSCore.performable_operations(plain))
    mounted = build_location(config,"with head")
    @test CHESSCore.product(mounted) === bare
    @test CHESSCore.configuration(mounted) === config
    @test is_capable(mounted)
    @test CHESSCore.performable_operations(mounted) == Set([transfer!])
    @test CHESSCore.actuatable_attributes(mounted) == Set([:Temperature])
    # the configuration survives the dict interchange and deepcopy
    mounted2 = dict_to_location(location_to_dict(mounted))
    @test CHESSCore.configuration(mounted2) === config
    @test CHESSCore.performable_operations(mounted2) == Set([transfer!])
    @test CHESSCore.configuration(deepcopy(mounted)) === config
end

@testset "Structural movement errors" begin
    @test_throws CHESSCore.PlacementError CHESSCore.add_to!(plate1,CHESSCore.GenericLocation(nothing,"x")) # a plate has no open slot
    @test_throws FixedMembershipError CHESSCore.add_to!(w1,CHESSCore.GenericLocation(nothing,"x"))

    # remove! mirrors add_to!: the wells of a labware are fixed, a well holds no children
    @test_throws FixedMembershipError CHESSCore.remove!(plate1,plate1[1,1])
    @test_throws FixedMembershipError CHESSCore.remove!(w1,CHESSCore.GenericLocation(nothing,"x"))

    # a Well can never be independently relocated, even into a plain room with nothing configured
    real_well = plate1[1,1]
    @test_throws FixedMembershipError can_move_into(main_room,real_well)
    @test_throws FixedMembershipError move_into!(main_room,real_well)

    # a plate has no open slots, so its occupancy is 0 and does not change with well contents
    occ_check_plate = build_location(TPlate96,"occupancy check plate")
    @test occupancy(occ_check_plate) == 0//1
    deposit!(occ_check_plate[1,1],1u"µL"*rgt"water")
    @test occupancy(occ_check_plate) == 0//1
    @test occupancy(real_well) == 1//1
end

@testset "Uncommitted locations" begin
    eph=build_location(TPlate96,"test plate")
    @test !CHESSCore.is_committed(eph)
    @test isnothing(CHESSCore.location_id(eph))
    @test_throws UncommittedLocationError CHESSCore.assert_all_committed(eph)
    # cache()/upload()'s uncommitted-rejection behavior (they now check assert_all_committed
    # before resolving any DB-touching default argument) is exercised in CHESSDatabase's own test
    # suite, since `cache`/`upload` are CHESSDatabase functions, not CHESSCore ones.

    # the check also now walks the subtree, not just the root: a committed-looking root with an
    # uncommitted child is rejected too, instead of silently writing a `nothing` child id
    eph_child=build_location(TPlate96,"test child")
    @test_throws UncommittedLocationError CHESSCore.assert_all_committed(eph, eph_child)
end

@testset "Environment caching and Unknown" begin
    room=CHESSCore.GenericLocation(nothing,"room")
    shelf=CHESSCore.GenericLocation(nothing,"shelf")
    move_into!(room,shelf)
    set_attribute!(room,Temperature(20u"°C"))
    @test environment(shelf)[:Temperature] == Temperature(20u"°C")

    set_attribute!(shelf,Temperature(missing)) # explicit clear defers to inherited value
    @test environment(shelf)[:Temperature] == Temperature(20u"°C")

    set_attribute!(shelf,Temperature(CHESSCore.Unknown)) # Unknown propagates/overrides like a real value
    @test CHESSCore.isunknown(CHESSCore.value(environment(shelf)[:Temperature]))

    set_attribute!(room,Temperature(30u"°C")) # invalidation: shelf's Unknown override still wins
    @test CHESSCore.isunknown(CHESSCore.value(environment(shelf)[:Temperature]))
end

@testset "Labware indexing" begin
    @test plate1[1,1] === CHESSCore.wells(plate1)[1,1]
    @test plate1[5] === CHESSCore.wells(plate1)[5] # linear indexing follows the well matrix, column by column
    # children are the same matrix: column by column, so index 2 and [2,1] are B1 and [1,2] is A2
    @test size(children(plate1)) == (8,12)
    @test children(plate1)[2] === children(plate1)[2,1] === plate1[2,1]
    @test children(plate1)[1,2] === children(plate1)[9] === plate1[1,2]
    @test name.(children(plate1)[[1,2,9,96]]) == ["A1","B1","A2","H12"]
    @test name.(vec(children(plate1))) == [plate_namer(r,c) for c in 1:12 for r in 1:8]
    @test all(w -> w isa Well,children(plate1))
    @test size(plate1) == (8,12)
    @test length(plate1) == 96
    @test length(collect(plate1)) == 96
end

@testset "Location child lookup" begin
    @test dr1["Left"] === l1
    @test dr1["Right"] === r1
    @test_throws ChildNotFoundError dr1["Nope"]

    dup_parent=CHESSCore.GenericLocation(nothing,"dup")
    dup1=CHESSCore.GenericLocation(nothing,"Left")
    dup2=CHESSCore.GenericLocation(nothing,"Left")
    move_into!(dup_parent,dup1)
    move_into!(dup_parent,dup2)
    @test_throws AmbiguousChildNameError dup_parent["Left"]
    @test length(children_named(dup_parent,"Left")) == 2
end

@testset "Instrument: set_attribute! via any Location; capability gate" begin
    inc=CHESSCore.build_location(IncubatorModelX,"Inc X")
    set_attribute!(inc,Temperature(37u"°C")) # any Location can have attributes set -- no instrument-specific mechanism needed
    @test environment(inc)[:Temperature] == Temperature(37u"°C")
    set_attribute!(inc,Humidity(40u"percent")) # not in actuatable_attributes, but that's descriptive-only now -- still succeeds
    @test environment(inc)[:Humidity] == Humidity(40u"percent")
end

const TestAbsorbance = add_read_kind!(:TestAbsorbance; unit=u"percent")
const TestFluorescence = add_read_kind!(:TestFluorescence; unit=u"percent")

@testset "Capability gate: move_into!/transfer!/set_attribute!/record_read!" begin
    capable=CHESSCore.build_location(CapableInstrumentKind,"Capable")
    incapable=CHESSCore.build_location(IncapableInstrumentKind,"Incapable")

    parent=GenericLocation(nothing,"gate parent")
    child=GenericLocation(nothing,"gate child")
    @test_nowarn move_into!(parent,child;instrument=capable)
    @test_throws ArgumentError move_into!(parent,GenericLocation(nothing,"gate child 2");instrument=incapable)
    @test_nowarn move_into!(parent,GenericLocation(nothing,"gate child 3")) # instrument=nothing never gates

    @test_nowarn set_attribute!(child,Temperature(20u"°C");instrument=capable)
    @test_throws ArgumentError set_attribute!(child,Temperature(21u"°C");instrument=incapable)

    r=TestAbsorbance(50u"percent")
    @test_nowarn record_read!(child,r;instrument=capable)
    @test_throws ArgumentError record_read!(child,r;instrument=incapable)

    w1=plate1[1,1]
    w2=plate1[1,2]
    deposit!(w1,0.05u"g"*rgt"paba")
    @test_nowarn transfer!(w1,w2,0.01u"g";instrument=capable)
    @test_throws ArgumentError transfer!(w1,w2,0.01u"g";instrument=incapable)

    # a plain, non-capable Location (Room has no performable_operations) is a valid `instrument=`
    # *type* now -- it's rejected by the capability check (ArgumentError), not by Julia dispatch
    # (TypeError), regardless of concrete type.
    non_instrument=GenericLocation(nothing,"not an instrument")
    @test !is_capable(non_instrument)
    @test_throws ArgumentError set_attribute!(child,Temperature(22u"°C");instrument=non_instrument)
end

@testset "Read/ReadKind: value contract, reads(), record_read!, per-kind filter" begin
    r1 = TestAbsorbance(90u"percent",DateTime(2026,1,1))
    r2 = TestAbsorbance(95u"percent",DateTime(2026,1,2))
    r3 = TestFluorescence(10u"percent")
    r_unknown = TestAbsorbance(CHESSCore.Unknown)
    r_missing = TestAbsorbance(missing)

    @test CHESSCore.value(r1) == 90.0
    @test CHESSCore.quantity(r1) == 90u"percent"
    @test read_kind(r1) === TestAbsorbance
    @test read_unit(r1) == u"percent"
    @test read_time(r1) == DateTime(2026,1,1)
    @test isunknown(CHESSCore.value(r_unknown))
    @test ismissing(CHESSCore.value(r_missing))
    @test isnothing(read_time(r3))

    loc = GenericLocation(nothing,"reads test loc")
    @test isempty(reads(loc))
    record_read!(loc,r2)
    record_read!(loc,r1) # recorded out of chronological order -- reads(loc,kind) must still sort by read_time
    record_read!(loc,r3)
    @test length(reads(loc)) == 3
    absorbance = reads(loc,TestAbsorbance)
    @test absorbance == [r1,r2]
    @test reads(loc,:TestAbsorbance) == absorbance
    @test reads(loc,:TestFluorescence) == [r3]
end

const TestColorimetric = add_read_kind!(:TestColorimetric; allowed_values=["Positive","Negative"])
const TestObservation = add_read_kind!(:TestObservation)

@testset "Read/ReadKind: qualitative values (constrained and free-text)" begin
    @test is_qualitative(TestColorimetric)
    @test !is_quantitative(TestColorimetric)
    @test isnothing(TestColorimetric.unit)

    pos = TestColorimetric("Positive")
    @test CHESSCore.value(pos) == "Positive"
    @test CHESSCore.quantity(pos) == "Positive" # no unit to attach -- raw value returned
    @test_throws ArgumentError TestColorimetric("Maybe")

    obs = TestObservation("looked a bit cloudy; possible contamination")
    @test CHESSCore.value(obs) == "looked a bit cloudy; possible contamination"

    @test_throws ArgumentError TestColorimetric(50u"percent") # quantitative value into a qualitative kind
    @test_throws ArgumentError TestAbsorbance("Positive") # qualitative value into a quantitative kind

    unk = TestColorimetric(CHESSCore.Unknown)
    @test isunknown(CHESSCore.value(unk))
    ms = TestColorimetric(missing)
    @test ismissing(CHESSCore.value(ms))
end

const HydrochloricAcid = add_reagent!("HydrochloricAcid"; phase = :solid, display_name = "hydrochloric acid", molar_mass = 36.46u"g/mol", density = 1.0u"g/mL")
const SodiumHydroxide = add_reagent!("SodiumHydroxide"; phase = :solid, display_name = "sodium hydroxide", molar_mass = 40.0u"g/mol", density = 1.0u"g/mL")
const PotassiumChloride = add_reagent!("PotassiumChloride"; phase = :solid, display_name = "potassium chloride", molar_mass = 74.55u"g/mol", density = 1.0u"g/mL")

const Cl⁻ = add_species!("Cl⁻"; display_name = "Cl-", charge = -1, molar_mass = 35.45u"g/mol")
const Na⁺ = add_species!("Na⁺"; display_name = "Na+", charge = 1, molar_mass = 22.99u"g/mol")
const K⁺ = add_species!("K⁺"; display_name = "K+", charge = 1, molar_mass = 39.10u"g/mol")

set_dissolution!(HydrochloricAcid,Dissolution(Dict(H⁺=>1,Cl⁻=>1)))
set_dissolution!(SodiumHydroxide,Dissolution(Dict(Na⁺=>1,OH⁻=>1)))
set_dissolution!(PotassiumChloride,Dissolution(Dict(K⁺=>1,Cl⁻=>1)))

@testset "Ionic dissociation and pH" begin
    neutral=(0.001u"mol"*HydrochloricAcid)+(0.001u"mol"*SodiumHydroxide)
    @test pH(neutral) ≈ 7.0 atol=1e-6

    acidic=(0.002u"mol"*HydrochloricAcid)+(0.001u"mol"*SodiumHydroxide)
    @test pH(acidic) < 7.0

    basic=(0.001u"mol"*HydrochloricAcid)+(0.002u"mol"*SodiumHydroxide)
    @test pH(basic) > 7.0

    naoh_only=0.001u"mol"*SodiumHydroxide
    @test pH(naoh_only) > 7.0

    kcl=0.01u"mol"*PotassiumChloride
    @test total_concentration(kcl,K⁺) > 0u"mol/L"

    # molecular_weight(x::Reagent) now derives from the registered dissolution rather than the
    # originally-given stored field, once a dissolution is registered -- confirms the fix actually
    # changed which number wins (36.458, not the originally-given 36.46), not just that nothing broke
    @test molecular_weight(HydrochloricAcid) ≈ (1.008+35.45)u"g/mol"
    @test !(molecular_weight(HydrochloricAcid) ≈ 36.46u"g/mol")

    @test_throws ArgumentError Dissolution(Dict(H⁺=>-1))
end

const LiquidHCl = add_reagent!("LiquidHCl"; phase = :liquid, display_name = "liquid hydrochloric acid", molar_mass = 36.46u"g/mol", density = 1.20u"g/mL")
set_dissolution!(LiquidHCl,Dissolution(Dict(H⁺=>1,Cl⁻=>1)))

@testset "composition(::Stock) includes liquids; dissolution reserved for Reagent" begin
    # Composition covers stock-level composition (see below); dissolution(x) only
    # has a Reagent-level method (-> Dissolution), confirmed here
    @test !hasmethod(dissolution,Tuple{Stock})
    @test dissolution(PotassiumChloride).products == Dict(K⁺=>1,Cl⁻=>1) # reagent-level, unaffected

    # user-reported bug (now via composition/molar_amount instead of the removed dissolution(::Stock)):
    # a pure-water Solution used to yield an empty Dict even though water has a (default,
    # non-dissociating) identity Species
    water_stock = 100u"mL"*rgt"water"
    r = composition(water_stock)
    water_chem = CHESSCore.Species(name(rgt"water"),0,molecular_weight(rgt"water"))
    expected_moles = uconvert(u"mol", 100u"mL"*density(rgt"water")/molecular_weight(rgt"water"))
    @test molar_amount(r,water_chem) ≈ expected_moles

    # a liquid with a registered dissociation rule contributes correctly to pH/total_concentration
    acid_stock = 10u"mL"*LiquidHCl # Liquid only has a Volume-based `*` constructor, unlike Solid
    @test pH(acid_stock) < 7.0
    @test total_concentration(acid_stock,Cl⁻) > 0u"mol/L"

    # Mixture's composition is unchanged -- the liquids loop is a no-op for it
    paba_chem = CHESSCore.Species(name(rgt"paba"),0,molecular_weight(rgt"paba"))
    expected_paba_moles = uconvert(u"mol",quantity(b)/molecular_weight(rgt"paba"))
    @test molar_amount(composition(b),paba_chem) ≈ expected_paba_moles

    # Composition is moles-native: a Species with unknown molecular_weight still has a well-defined molar
    # amount (mw-independent), even though mass() for it is missing (genuinely uncomputable) rather
    # than 0. Built directly via Composition's own construction algebra -- going through a registered
    # Reagent dissolution isn't possible here, since molecular_weight(x::Reagent) now derives from
    # the sum of *all* its registered products (an earlier plan's fix): a reagent with an unknown-mw
    # product would itself get an unknown derived mw, which would block it from ever being converted
    # to moles in the first place, never reaching Composition's accumulation at all.
    unknown_mw_chem = CHESSCore.Species("mystery ion",1,missing)
    r = 0.001u"mol" * unknown_mw_chem
    @test molar_amount(r,unknown_mw_chem) == 0.001u"mol"
    @test ismissing(mass(r,unknown_mw_chem))
    @test mass(r,H⁺) == 0u"g" # genuinely absent, not unknown -- stays 0, not missing
end

@testset "AcidBaseSystem construction" begin
    HA = CHESSCore.Species("test-HA",0,60.0u"g/mol")
    Am = CHESSCore.Species("test-A-",-1,59.0u"g/mol")
    Am2 = CHESSCore.Species("test-A2-",-2,58.0u"g/mol")
    @test AcidBaseSystem([HA,Am],[4.76]) isa AcidBaseSystem
    @test_throws ArgumentError AcidBaseSystem([HA,Am],[4.76,7.0]) # length(pKa) must be length(species)-1
    @test_throws ArgumentError AcidBaseSystem([HA,Am2],[4.76]) # charge must decrease by exactly 1 per step
    @test_throws ArgumentError AcidBaseSystem([HA],Float64[]) # needs >= 2 species

    sys1 = AcidBaseSystem([HA,Am],[4.76])
    sys2 = AcidBaseSystem([HA,Am],[4.76])
    @test sys1 == sys2 # value equality, for family deduplication across reagents
    @test hash(sys1) == hash(sys2)
end

@testset "Acid/base equilibrium pH: strong-electrolyte equivalence" begin
    # same stocks as "Ionic dissociation and pH" above -- no reagent here has a registered
    # AcidBaseSystem, so pH(::Stock) must take the closed-form fast path, which solves
    # [H+] - Kw/[H+] = n (water autoionization included)
    neutral=(0.001u"mol"*HydrochloricAcid)+(0.001u"mol"*SodiumHydroxide)
    acidic=(0.002u"mol"*HydrochloricAcid)+(0.001u"mol"*SodiumHydroxide)
    basic=(0.001u"mol"*HydrochloricAcid)+(0.002u"mol"*SodiumHydroxide)

    netconc(s) = ustrip(uconvert(u"mol/L",net_hydrogen_ion_concentration(s)))

    @test pH(neutral) == 7.0
    # these stocks are far from neutrality (|n| >> sqrt(Kw)), where the closed form must agree with the
    # simple -log10(n) / 14+log10(-n) estimate to within the Kw/n^2 term
    @test pH(acidic) ≈ -log10(netconc(acidic)) atol=1e-9
    @test pH(basic) ≈ 14+log10(-netconc(basic)) atol=1e-9

    # near neutrality, water autoionization matters: 1e-8 M excess strong acid gives 6.978, not 8
    @test CHESSCore._pH_strong_electrolyte_only(1.0e-8u"mol/L") ≈ 6.9783 atol=1e-4
    @test CHESSCore._pH_strong_electrolyte_only(-1.0e-8u"mol/L") ≈ 14-6.9783 atol=1e-4
    # symmetric: pH(n) + pH(-n) == 14
    @test CHESSCore._pH_strong_electrolyte_only(3.0e-7u"mol/L")+CHESSCore._pH_strong_electrolyte_only(-3.0e-7u"mol/L") ≈ 14.0 atol=1e-9

    families,strong_ions = CHESSCore._analytical_species(neutral)
    @test isempty(families) # confirms this really is the fast path, not a coincidence
end

@testset "Acid/base equilibrium pH: warns only when nothing participates" begin
    # b = 10u"g"*rgt"paba" (defined above) -- a pure Mixture of a reagent with no registered
    # Dissolution/AcidBaseSystem in this test context, so it has neither a family nor any charged
    # species at all: pH's 7.0 here is a bare default, not a computed result, and should warn
    families_b,strong_ions_b = CHESSCore._analytical_species(b)
    @test isempty(families_b) && isempty(strong_ions_b)
    @test_logs (:warn,r"no chemicals.*participate") match_mode=:any pH(b)

    # neutral (equimolar HCl+NaOH, from the testset above) has real charged species that happen to
    # cancel exactly -- a genuinely computed 7.0, so no warning should fire
    neutral=(0.001u"mol"*HydrochloricAcid)+(0.001u"mol"*SodiumHydroxide)
    @test_logs pH(neutral) # no (:warn,...) pattern given -> fails if *any* log record is emitted

    # acidic/basic cases (still the fast path, but non-neutral) shouldn't warn either
    acidic=(0.002u"mol"*HydrochloricAcid)+(0.001u"mol"*SodiumHydroxide)
    @test_logs pH(acidic)
end

const TestWeakAcid = add_reagent!("TestWeakAcid"; phase = :solid, display_name = "test weak acid", molar_mass = 60.0u"g/mol")
const TestWeakAcidNa = add_reagent!("TestWeakAcidNa"; phase = :solid, display_name = "test sodium weak-acid salt")
const TestHA = CHESSCore.Species("TestHA",0,60.0u"g/mol")
const TestAMinus = CHESSCore.Species("TestA-",-1,59.0u"g/mol")
set_dissolution!(TestWeakAcid,Dissolution(Dict(TestHA=>1)))
set_dissolution!(TestWeakAcidNa,Dissolution(Dict(Na⁺=>1,TestAMinus=>1)))
const test_weak_acid_system = AcidBaseSystem([TestHA,TestAMinus],[4.76])
set_acid_base_system!(TestWeakAcid,test_weak_acid_system)
set_acid_base_system!(TestWeakAcidNa,test_weak_acid_system)

@testset "Acid/base equilibrium pH: monoprotic weak acid (Henderson-Hasselbalch check)" begin
    stock = (0.1u"mol"*TestWeakAcid) + (1.0u"L"*rgt"water")
    Ka = 10.0^(-4.76)
    C = 0.1
    x = (-Ka+sqrt(Ka^2+4*Ka*C))/2 # independent closed-form quadratic solution
    expected_pH = -log10(x)
    @test pH(stock;ionic_strength_correction=false) ≈ expected_pH atol=1e-6

    # families/strong_ions partitioning is correct
    families,strong_ions = CHESSCore._analytical_species(stock)
    @test length(families) == 1
    @test isempty(strong_ions)

    # a registered family is present -- real chemistry backs this result, so no warning fires even
    # though the general solver path (not the strong-electrolyte fast path) is being exercised
    @test_logs pH(stock;ionic_strength_correction=false)
end

const TestH3A = add_reagent!("TestH3A"; phase = :solid, display_name = "test triprotic acid", molar_mass = 98.0u"g/mol")
const TestKH2A = add_reagent!("TestKH2A"; phase = :solid, display_name = "test monobasic salt")
const TestK2HA = add_reagent!("TestK2HA"; phase = :solid, display_name = "test dibasic salt")
const TestH3A_chem = CHESSCore.Species("TestH3A",0,98.0u"g/mol")
const TestH2AMinus = CHESSCore.Species("TestH2A-",-1,97.0u"g/mol")
const TestHAMinus2 = CHESSCore.Species("TestHA2-",-2,96.0u"g/mol")
const TestAMinus3 = CHESSCore.Species("TestA3-",-3,95.0u"g/mol")
set_dissolution!(TestKH2A,Dissolution(Dict(K⁺=>1,TestH2AMinus=>1)))
set_dissolution!(TestK2HA,Dissolution(Dict(K⁺=>2,TestHAMinus2=>1)))
const test_triprotic_system = AcidBaseSystem([TestH3A_chem,TestH2AMinus,TestHAMinus2,TestAMinus3],[2.148,7.198,12.375])
set_acid_base_system!(TestKH2A,test_triprotic_system)
set_acid_base_system!(TestK2HA,test_triprotic_system)

@testset "Acid/base equilibrium pH: polyprotic buffer (equimolar -> pH ≈ pKa2)" begin
    stock = (0.1u"mol"*TestKH2A) + (0.1u"mol"*TestK2HA) + (1.0u"L"*rgt"water")
    @test pH(stock;ionic_strength_correction=false) ≈ 7.198 atol=1e-3

    results = speciation(stock;ionic_strength_correction=false)
    @test length(results) == 1
    @test results[1].fractions[2] ≈ 0.5 atol=1e-3 # H2A- fraction
    @test results[1].fractions[3] ≈ 0.5 atol=1e-3 # HA2- fraction

    # ionic-strength correction shifts pH toward more dissociation (lower pH) for this
    # doubly-charged-state-forming buffer -- direction check, not an exact literature target
    @test pH(stock;ionic_strength_correction=true) < pH(stock;ionic_strength_correction=false)
end

@testset "Acid/base equilibrium pH: edge cases" begin
    # dilute weak acid near neutral pH -- autoionization matters, a naive sqrt(Ka*C) approximation
    # would be wrong here; the full charge-balance solver must still produce a sane result
    dilute_acid_chem = CHESSCore.Species("TestDiluteHA",0,60.0u"g/mol")
    dilute_base_chem = CHESSCore.Species("TestDiluteA-",-1,59.0u"g/mol")
    dilute_sys = AcidBaseSystem([dilute_acid_chem,dilute_base_chem],[7.0])
    dilute_fam = AnalyticalSpecies(dilute_sys,1e-7u"mol/L")
    p = pH([dilute_fam],Tuple{CHESSCore.Species,Unitful.Molarity}[];ionic_strength_correction=false)
    @test 6.5 < p < 7.0 # between neutral and pKa, not naively at pKa/2+3.5-ish extremes

    # high ionic strength (~1M): must not error, should warn-and-degrade at worst
    conc_acid_chem = CHESSCore.Species("TestConcHA",0,60.0u"g/mol")
    conc_base_chem = CHESSCore.Species("TestConcA-",-1,59.0u"g/mol")
    conc_sys = AcidBaseSystem([conc_acid_chem,conc_base_chem],[4.76])
    conc_fam = AnalyticalSpecies(conc_sys,1.0u"mol/L")
    p2 = pH([conc_fam],Tuple{CHESSCore.Species,Unitful.Molarity}[];ionic_strength_correction=true)
    @test isfinite(p2)

    # low-level fast path (no families): net positive strong-ion charge is balanced by OH-, so basic;
    # net negative is balanced by H+, so acidic -- the same sign convention as the general solver
    test_cation = CHESSCore.Species("TestCation",1,23.0u"g/mol")
    test_anion = CHESSCore.Species("TestAnion",-1,35.0u"g/mol")
    no_families = CHESSCore.AbstractAnalyticalSpecies[]
    @test pH(no_families,[(test_cation,1e-3u"mol/L")]) ≈ 11.0 atol=1e-6
    @test pH(no_families,[(test_anion,1e-3u"mol/L")]) ≈ 3.0 atol=1e-6
    @test pH(no_families,[(test_cation,1e-3u"mol/L"),(test_anion,1e-3u"mol/L")]) == 7.0
    # agrees with the general solver, forced through a negligible family so the fast path is bypassed
    tiny_fam = AnalyticalSpecies(dilute_sys,1e-12u"mol/L")
    @test pH([tiny_fam],[(test_cation,1e-3u"mol/L")];ionic_strength_correction=false) ≈ pH(no_families,[(test_cation,1e-3u"mol/L")]) atol=1e-4
end

@testset "adjust_pH" begin
    water_stock = 100u"mL"*rgt"water"

    @test_throws ArgumentError adjust_pH(water_stock,0.5,HydrochloricAcid,SodiumHydroxide)
    @test_throws ArgumentError adjust_pH(water_stock,14.5,HydrochloricAcid,SodiumHydroxide)

    # lowering pH (acidic target) from neutral water
    acidified = adjust_pH(water_stock,3.0,HydrochloricAcid,SodiumHydroxide)
    @test pH(acidified) ≈ 3.0 atol=1e-3
    @test pH(water_stock) == 7.0 # original stock is never mutated

    # raising pH (basic target) from neutral water
    basified = adjust_pH(water_stock,11.0,HydrochloricAcid,SodiumHydroxide)
    @test pH(basified) ≈ 11.0 atol=1e-3
    @test pH(water_stock) == 7.0

    # target reachable regardless of starting point -- from an already-acidified stock too
    reneutralized = adjust_pH(acidified,11.0,HydrochloricAcid,SodiumHydroxide)
    @test pH(reneutralized) ≈ 11.0 atol=1e-3

    # already at target: returns the same Stock object, no titrant added
    @test adjust_pH(water_stock,7.0,HydrochloricAcid,SodiumHydroxide) === water_stock

    # buffered/weak-acid stock: the search must work through real acid/base equilibrium chemistry,
    # not just strong-electrolyte net-charge arithmetic
    buffered = (0.1u"mol"*TestWeakAcid) + (1.0u"L"*rgt"water")
    @test pH(buffered;ionic_strength_correction=false) < 3.0 # starts quite acidic
    neutralized_buffer = adjust_pH(buffered,7.0,HydrochloricAcid,SodiumHydroxide;ionic_strength_correction=false)
    @test pH(neutralized_buffer;ionic_strength_correction=false) ≈ 7.0 atol=1e-3
    @test pH(buffered;ionic_strength_correction=false) < 3.0 # original buffered stock still unmodified
end

@testset "pH: water_correction throws when nothing is registered or passed" begin
    plain = 1u"L"*rgt"water"
    @test default_water_correction[] === nothing
    @test_throws ArgumentError pH(plain;water_correction=true)
end

# a stand-in atmospheric-CO2-style correction for this package's own tests -- CHESSCore has no
# CHESSLibrary dependency, so this mirrors (not reuses) CHESSLibrary's registered default
set_default_water_correction!(OpenSystemSpecies(test_weak_acid_system,0.01u"mol/L"))

@testset "pH: water_correction" begin
    plain = 1u"L"*rgt"water"

    # default lookup path: no source given, falls back to the registered default -- measurably acidifies
    @test pH(plain;water_correction=true,ionic_strength_correction=false) < pH(plain;ionic_strength_correction=false)
    @test pH(plain) == 7.0 # water_correction defaults to false -- no change to existing behavior

    # explicit water_correction_source overrides the registered default
    stronger_source = OpenSystemSpecies(test_weak_acid_system,0.05u"mol/L")
    @test pH(plain;water_correction=true,water_correction_source=stronger_source,ionic_strength_correction=false) <
        pH(plain;water_correction=true,ionic_strength_correction=false)

    # the original stock is never mutated
    @test liquids(plain)[rgt"water"] == 1u"L"

    # open-system physics, the whole point of this design: a poorly-buffered, fully-deprotonated
    # conjugate-base stock is shifted MUCH more by the correction than a near-neutral one is -- a fixed
    # TOTAL dose (the old, replaced mechanism) would have shifted every stock by roughly the same
    # amount regardless of its own pH, which is exactly the bug this design fixes
    weak_base_stock = 0.5u"mol"*TestWeakAcidNa + 1.0u"L"*rgt"water"
    shift_neutral = pH(plain;ionic_strength_correction=false) - pH(plain;water_correction=true,ionic_strength_correction=false)
    shift_basic = pH(weak_base_stock;ionic_strength_correction=false) - pH(weak_base_stock;water_correction=true,ionic_strength_correction=false)
    @test shift_basic > shift_neutral
end

@testset "Truesdell-Jones ion parameters" begin
    # a test ion with registered Truesdell-Jones parameters (mirrors real Ca2+ wateq4f.dat values, for
    # a clean hand-check) vs an identical-charge one without (Davies fallback)
    test_ion_tj = CHESSCore.Species("TestIonTJ",2,40.0u"g/mol")
    set_ion_parameters!(test_ion_tj,5.0,0.165)
    test_ion_davies = CHESSCore.Species("TestIonDavies",2,40.0u"g/mol")

    I = 0.1
    A,B = 0.5085,0.3281
    sqrtI = sqrt(I)
    expected_log_gamma = -A*4*sqrtI/(1+B*5.0*sqrtI) + 0.165*I
    @test CHESSCore._activity_coefficient(test_ion_tj,2,I) ≈ exp10(expected_log_gamma) atol=1e-10

    # unregistered ion falls back exactly to Davies
    @test CHESSCore._activity_coefficient(test_ion_davies,2,I) ≈ activity_coefficient(2,I) atol=1e-12

    # the two differ (confirms T-J is actually being used for the registered ion, not silently
    # falling back to the same Davies formula)
    @test !(CHESSCore._activity_coefficient(test_ion_tj,2,I) ≈ CHESSCore._activity_coefficient(test_ion_davies,2,I))

    # neutral species always resolve to γ=1.0 regardless of registration
    neutral_ion = CHESSCore.Species("TestNeutral",0,10.0u"g/mol")
    @test CHESSCore._activity_coefficient(neutral_ion,0,I) == 1.0

    # H⁺/OH⁻ have real CHESSCore-level registered parameters (wateq4f.dat)
    @test CHESSCore.ion_parameters[H⁺] == (9.0,0.0)
    @test CHESSCore.ion_parameters[OH⁻] == (3.5,0.0)

    # Kw_eff fix: H⁺ and OH⁻ are different species with different real å, so they now get different γ's
    # (previously both used one shared charge-1 γ, an approximation this refactor corrects)
    @test CHESSCore._activity_coefficient(H⁺,1,I) != CHESSCore._activity_coefficient(OH⁻,1,I)
end

@testset "Dissolution algebra" begin
    @test (1*Na⁺).products == Dict(Na⁺=>1)
    @test (Na⁺+Cl⁻).products == Dict(Na⁺=>1,Cl⁻=>1)
    @test (Na⁺+2*Cl⁻).products == Dict(Na⁺=>1,Cl⁻=>2)
end

@testset "Dissolution with fractional coefficients" begin
    water_spc = add_species!("test_water"; display_name = "test water", molar_mass = 18.015u"g/mol")
    sugar_spc = add_species!("test_sugar"; display_name = "test sugar", molar_mass = 194.18u"g/mol")

    # a hemihydrate is the compound plus half a water, per mole of compound
    hemi = sugar_spc + 0.5*water_spc
    @test hemi.products == Dict(sugar_spc=>1,water_spc=>0.5)
    @test (water_spc*0.5).products == Dict(water_spc=>0.5)
    @test (1//2*water_spc).products == Dict(water_spc=>0.5)
    @test (3*(sugar_spc + 0.5*water_spc)).products == Dict(sugar_spc=>3,water_spc=>1.5)
    @test Dissolution(Dict(sugar_spc=>1,water_spc=>1//2)) == hemi
    @test hash(Dissolution(Dict(sugar_spc=>1,water_spc=>1//2))) == hash(hemi)

    const global TestHemihydrate = add_reagent!("TestHemihydrate"; phase = :solid, display_name = "test hemihydrate", species = hemi)
    @test molecular_weight(TestHemihydrate) ≈ (194.18+0.5*18.015)u"g/mol"
    r = composition(2u"mol"*TestHemihydrate)
    @test molar_amount(r,sugar_spc) ≈ 2u"mol"
    @test molar_amount(r,water_spc) ≈ 1u"mol"

    @test_throws ArgumentError Dissolution(Dict(water_spc=>-0.5))
    @test_throws ArgumentError Dissolution(Dict(water_spc=>NaN))

    # charge balance still holds with a fractional coefficient
    ion = CHESSCore.Species("test half ion",1,"K")
    anion = CHESSCore.Species("test half anion",-2,"SO4")
    @test_throws ArgumentError set_dissolution!(TestHemihydrate,ion + anion)
    @test isnothing(set_dissolution!(TestHemihydrate,2*ion + anion + 0.5*water_spc))
end

@testset "by_mass" begin
    acid = add_species!("test_lactic_acid"; display_name = "test lactic acid", molar_mass = 90.078u"g/mol")
    solvent = add_species!("test_solvent_water"; display_name = "test solvent water", molar_mass = 18.015u"g/mol")
    d = by_mass(acid=>0.88, solvent=>0.12)
    @test d.products[acid] == 1
    @test d.products[solvent] ≈ (0.12/18.015)/(0.88/90.078)
    @test by_mass(acid=>88, solvent=>12).products[solvent] ≈ d.products[solvent] # only the proportions matter

    # the reagent's molecular weight is the product mass per mole of the first species
    const global TestAssayAcid = add_reagent!("TestAssayAcid"; phase = :liquid, display_name = "test 88% acid", species = d, density = 1.2u"g/mL")
    @test molecular_weight(TestAssayAcid) ≈ 90.078u"g/mol"/0.88
    # 10 mL at 1.2 g/mL is 12 g of product, 88% of it acid and 12% of it solvent
    r = composition(10u"mL"*TestAssayAcid)
    @test mass(r,acid) ≈ 12u"g"*0.88
    @test mass(r,solvent) ≈ 12u"g"*0.12

    @test by_mass(acid=>1) == Dissolution(Dict(acid=>1))
    @test_throws ArgumentError by_mass()
    @test_throws ArgumentError by_mass(acid=>0, solvent=>1)
    @test_throws ArgumentError by_mass(acid=>-1, solvent=>1)
    @test_throws ArgumentError by_mass(CHESSCore.Species("test unweighed",0,missing)=>1, solvent=>1)
end

@testset "Liquids dosed by mass or amount" begin
    lq = Liquid("mass-dosed liquid",100.0u"g/mol",0.8u"g/mL")

    # a mass converts to a volume through the density
    @test CHESSCore.liquids(0.8u"g"*lq)[lq] ≈ 1.0u"mL"
    @test CHESSCore.liquids(250u"mg"*lq)[lq] ≈ 0.3125u"mL"
    @test CHESSCore.liquids(0.0008u"kg"*lq)[lq] ≈ 1.0u"mL"
    @test CHESSCore.liquids(2u"mL"*lq)[lq] ≈ 2.0u"mL" # a volume is unchanged

    # a molar amount goes through the molecular weight and then the density
    @test CHESSCore.liquids(0.01u"mol"*lq)[lq] ≈ 1.25u"mL"

    # it composes with other quantities like any stock
    diluent = Liquid("test diluent",18.015u"g/mol",1.0u"g/mL")
    mixed = 0.8u"g"*lq + 1u"L"*diluent
    @test CHESSCore.liquids(mixed)[lq] ≈ 1.0u"mL"
    lq_species = only(keys(dissolution(lq).products))
    @test molar_amount(composition(0.8u"g"*lq),lq_species) ≈ 0.008u"mol"
    @test molar_amount(composition(0.8u"g"*lq),lq_species) ≈ molar_amount(composition(1.0u"mL"*lq),lq_species)

    # a solid is unchanged
    sd = Solid("mass-dosed solid",100.0u"g/mol",1.0u"g/mL")
    @test CHESSCore.solids(1u"g"*sd)[sd] ≈ 1u"g"

    # an unknown density, or weight, is a clear error
    no_density = Liquid("liquid with no density",100.0u"g/mol",missing)
    no_weight = Liquid("liquid with no weight",missing,0.8u"g/mL")
    @test_throws ArgumentError 1u"g"*no_density
    @test_throws ArgumentError 1u"mol"*no_density
    @test occursin("density is unknown",sprint(showerror,try 1u"g"*no_density catch e e end))
    @test CHESSCore.liquids(1u"g"*no_weight)[no_weight] ≈ 1.25u"mL" # a mass needs no molecular weight
    @test_throws ErrorException 1u"mol"*no_weight
    @test CHESSCore.liquids(1u"mL"*no_density)[no_density] ≈ 1u"mL" # a volume needs neither
end

module ProductLab
using CHESSCore, Unitful
const widget = add_reagent!("widget"; phase = :solid, formula = "C2H6O")
add_product!("widget","Acme Chemical";catalog_number="W-100",product_name="Widget, reagent grade",grade="reagent grade")
add_product!("widget","Beta Supply";catalog_number="B9",manufacturer_number="M-77",notes="second source")
const bare = add_reagent!("bare"; phase = :solid, formula = "CH4")
end

@testset "ReagentProduct" begin
    p = ReagentProduct("Gamma Supply";catalog_number="G100",product_name="Urea, reagent grade",grade="ACS reagent")
    @test p.supplier == "Gamma Supply" && p.catalog_number == "G100" && p.grade == "ACS reagent"
    @test ismissing(p.manufacturer_number) && ismissing(p.notes)
    @test sprint(show,p) == "Gamma Supply G100"
    @test sprint(show,ReagentProduct("in-house";product_name="deionized water")) == "in-house"

    # value equality, with missing fields comparing equal
    @test p == ReagentProduct("Gamma Supply";catalog_number="G100",product_name="Urea, reagent grade",grade="ACS reagent")
    @test hash(p) == hash(ReagentProduct("Gamma Supply";catalog_number="G100",product_name="Urea, reagent grade",grade="ACS reagent"))
    @test p != ReagentProduct("Gamma Supply";catalog_number="G101",product_name="Urea, reagent grade",grade="ACS reagent")
    @test ReagentProduct("a") == ReagentProduct("a")
    @test ReagentProduct(SubString("Acme Co",1,4);catalog_number=SubString("X123",1,2)).catalog_number == "X1"

    @test_throws ArgumentError ReagentProduct("")
    @test_throws ArgumentError ReagentProduct("   ")

    # adding and reading
    reagent = Solid("product test reagent",missing,missing)
    @test isempty(reagent_products(reagent))
    add_reagent_product!(reagent,p)
    add_reagent_product!(reagent,ReagentProduct("Delta";catalog_number="A1"))
    add_reagent_product!(reagent,p) # already registered
    @test reagent_products(reagent) == [p,ReagentProduct("Delta";catalog_number="A1")]
    push!(reagent_products(reagent),ReagentProduct("Elsewhere")) # a copy: the registry is unchanged
    @test length(reagent_products(reagent)) == 2
    # a product belongs to the reagent it was added to
    @test isempty(reagent_products(Solid("another reagent",missing,missing)))
end

@testset "add_product!" begin
    # add_product! registers the product with the reagent
    products = reagent_products(ProductLab.widget)
    @test length(products) == 2
    @test products[1] == ReagentProduct("Acme Chemical";catalog_number="W-100",product_name="Widget, reagent grade",grade="reagent grade")
    @test products[2] == ReagentProduct("Beta Supply";catalog_number="B9",manufacturer_number="M-77",notes="second source")
    @test isempty(reagent_products(ProductLab.bare))
    @test add_product!("widget","Beta Supply";catalog_number="B9",manufacturer_number="M-77",notes="second source") in products
    @test length(reagent_products(ProductLab.widget)) == 2 # adding a product the reagent has changes nothing

    # the registry summary lists them
    summary = CHESSCore.registry_summary(ProductLab)
    @test only(r.products for r in summary.reagents if r.name === :widget) == products
    @test isempty(only(r.products for r in summary.reagents if r.name === :bare))

    # options are written name=value, and only the known options are accepted
    @test_throws MethodError add_product!("widget","Acme";price=3)
    @test_throws ArgumentError add_product!("widget","")
    @test_throws MethodError ReagentProduct("Acme";price=3)
end

@testset "Species PubChem ID" begin
    glucose = CHESSCore.Species("pc glucose",0,"C6H12O6";pubchemid=5793)
    @test pubchemid(glucose) == 5793
    @test ismissing(pubchemid(CHESSCore.Species("pc glucose",0,"C6H12O6")))

    # every constructor form takes the keyword
    @test pubchemid(CHESSCore.Species("pc water",0,"H2O";pubchemid=962)) == 962
    @test pubchemid(CHESSCore.Species("pc water neutral","H2O";pubchemid=962)) == 962
    @test pubchemid(CHESSCore.Species("pc stored",1,22.99u"g/mol";pubchemid=923)) == 923
    @test pubchemid(CHESSCore.Species("pc stored neutral",22.99u"g/mol";pubchemid=923)) == 923
    @test pubchemid(CHESSCore.Species("pc unknown",1,missing;pubchemid=5)) == 5
    @test pubchemid(CHESSCore.Species("pc opaque",0,CHESSCore.opaque;pubchemid=9)) == 9

    # the ID is metadata: it does not take part in equality or hash
    @test glucose == CHESSCore.Species("pc glucose",0,"C6H12O6")
    @test hash(glucose) == hash(CHESSCore.Species("pc glucose",0,"C6H12O6"))
    @test glucose == CHESSCore.Species("pc glucose",0,"C6H12O6";pubchemid=1)

    @test_throws ArgumentError CHESSCore.Species("pc bad",0,"H2O";pubchemid=0)
    @test_throws ArgumentError CHESSCore.Species("pc bad",0,"H2O";pubchemid=-3)

    # add_species! takes the ID as a keyword
    const global PcSodium = add_species!("PcSodium"; display_name = "pc Na+", charge = 1, formula = "Na", pubchemid = 923)
    const global PcNoId = add_species!("PcNoId"; display_name = "pc no id", formula = "H2O")
    @test pubchemid(PcSodium) == 923
    @test ismissing(pubchemid(PcNoId))

    summary = CHESSCore.registry_summary(Main)
    @test any(c -> c.name === :PcSodium && c.pubchemid == 923, summary.species)
end

const Mg²⁺ = add_species!("Mg²⁺"; display_name = "Mg2+", charge = 2, molar_mass = 24.305u"g/mol")

const MgCl2 = add_reagent!("MgCl2"; phase = :solid, display_name = "magnesium chloride", species = (Mg²⁺+2*Cl⁻))

@testset "add_reagent! with a Dissolution" begin
    @test molecular_weight(MgCl2) ≈ (24.305+2*35.45)u"g/mol"
    @test CHESSCore.dissolution(MgCl2).products == Dict(Mg²⁺=>1,Cl⁻=>2)
    @test MgCl2.molecular_weight ≈ molecular_weight(MgCl2) # the stored weight is the derived one
end

@testset "Composition" begin
    stock = 0.01u"mol"*PotassiumChloride
    r = composition(stock)
    @test mass(r,K⁺) ≈ 0.01u"mol"*molecular_weight(K⁺)
    @test molar_amount(r,K⁺) ≈ 0.01u"mol"
    @test mass(r,Cl⁻) ≈ 0.01u"mol"*molecular_weight(Cl⁻)

    r2 = 5u"g"*Na⁺ + 3u"g"*Cl⁻
    @test mass(r2,Na⁺) == 5u"g"
    r3 = r2 + r2
    @test mass(r3,Na⁺) == 10u"g"
    r4 = 2*r2
    @test mass(r4,Cl⁻) == 6u"g"
end

@testset "reagents(x) rename" begin
    @test reagents(solids(b)) == [rgt"paba"]
    @test rgt"water" in reagents(liquids(a))
end

module AsciiIonLab
using CHESSCore, Unitful
const var"Na+" = add_species!("Na+"; charge = 1, molar_mass = 22.99u"g/mol")
const var"Cl-" = add_species!("Cl-"; charge = -1, molar_mass = 35.45u"g/mol")
end
CHESSCore.register_lab(AsciiIonLab)

@testset "ASCII-parsable spc_str" begin
    @test spc"Na+" === AsciiIonLab.var"Na+"
    @test spc"Cl-" === AsciiIonLab.var"Cl-"
    f = spc"Na+" + spc"Cl-"
    @test f.products == Dict(spc"Na+"=>1, spc"Cl-"=>1)
    # the non-macro function form still supports compound expressions (unchanged, still Meta.parse-based)
    @test orgparse("(EAL_01)",org_context=[CHESSCore,TestChemOrg]) == org"EAL_01"
end

@testset "spc_str ASCII charge-symbol normalization" begin
    # single charge, magnitude 1 -- sign-only candidate resolves immediately
    @test spc"TestNa+" === TestChemOrg.TestNa⁺
    # real charge magnitude (2) must be superscripted -- sign-only candidate ("TestCa⁺") doesn't
    # exist, so the second candidate ("TestCa²⁺") is the one that resolves
    @test spc"TestCa2+" === TestChemOrg.TestCa²⁺
    # a formula digit ("4") immediately preceding the sign, charge magnitude 1 -- must NOT be
    # mistaken for a charge-magnitude digit (i.e. must resolve to TestH2PO4⁻, not TestH2PO⁴⁻)
    @test spc"TestH2PO4-" === TestChemOrg.TestH2PO4⁻
    # a display-name-style spelling with an embedded space before the magnitude -- space is
    # stripped before candidates are generated
    @test spc"TestSO4 2-" === TestChemOrg.TestSO4²⁻
    # no matching candidate (and no direct match) still throws with the existing hint message
    # (spc"..." expands at macro/parse time, so use the runtime speciesparse form to catch this)
    @test_throws ArgumentError speciesparse("TestNotRegistered")
end

@testset "Reagent value-based equality" begin
    s1 = Solid("paba",137.14u"g/mol",1.35u"g/mL")
    s2 = Solid("paba",137.14u"g/mol",1.35u"g/mL")
    @test s1 == s2
    @test hash(s1) == hash(s2)
    l1 = Liquid("paba",137.14u"g/mol",1.35u"g/mL")
    @test s1 != l1 # same fields, different concrete type -- must stay distinct
    d = Dict(s1=>5u"g")
    @test d[s2] == 5u"g" # Dict lookup succeeds with a separately-constructed-but-equal key
end

@testset "symbol(x) reverse lookup" begin
    # H⁺ is bound under :H⁺, not derivable from name(H⁺)=="H+" -- exactly the gap symbol() fixes
    @test symbol(H⁺) == :H⁺
    @test symbol(H⁺) != Symbol(name(H⁺))
    @test symbol(rgt"water") == :water
    @test symbol(spc"Na+") == Symbol("Na+")

    # show now prints the recoverable symbol, not the display name
    @test sprint(show,H⁺) == "H⁺"
    @test sprint(show,H⁺) != name(H⁺)

    # ephemeral, never-bound values fall back to name(x) instead of erroring
    transient = CHESSCore.Species("transient",0,missing)
    @test_throws ArgumentError symbol(transient)
    @test sprint(show,transient) == name(transient)
end

@testset "Interop: DataFrame <-> Stock/Labware round-trips" begin
    # component_to_string / string_to_component round-trip a registered reagent by symbol, not name
    @test component_to_string(rgt"water";reagent_context=[CHESSCore,TestChemOrg]) == "water"
    @test string_to_component("water",u"percent";reagent_context=[CHESSCore,TestChemOrg]) == rgt"water"
    # unregistered name falls back to a bare Solid/Liquid with missing properties, with a warning.
    # u"percent" is dimensionless -> the Liquid branch (a %v/v concentration in vc format)
    unreg = @test_logs (:warn,r"not registered") match_mode=:any string_to_component("mystery goo",u"percent";reagent_context=[CHESSCore,TestChemOrg])
    @test unreg isa Liquid && ismissing(molecular_weight(unreg))

    # concentration(::Stock,::Solid/::Liquid) relative to quantity(stock)
    conc = concentration(b,rgt"paba") # b = 10u"g"*rgt"paba", a pure-paba Mixture
    @test conc ≈ 100u"percent"
    @test concentration(a,rgt"water") ≈ 100u"percent" # a = 100u"mL"*rgt"water", a pure-water Solution
    @test concentration(b,rgt"iron_nitrate") == 0u"percent" # not present in the stock

    # quantity(::Stock,::Solid/::Liquid), including the "not in stock" zero branches
    @test quantity(b,rgt"paba") ≈ 10u"g"
    @test quantity(b,rgt"iron_nitrate") == 0u"g"
    @test quantity(a,rgt"water") ≈ uconvert(u"µL",100u"mL")
    @test quantity(a,rgt"glycerol") == 0u"µL"

    # all_reagents / reagent_df across a vector of stocks
    @test Set(all_reagents(b)) == Set([rgt"paba"])
    @test Set(all_reagents([a,b])) == Set([rgt"water",rgt"paba"])
    rdf = reagent_df([a,b];reagent_context=[CHESSCore,TestChemOrg])
    @test nrow(rdf) == 2
    @test Set(names(rdf)) == Set(["water","paba"])

    # labware_to_df / df_to_labware round-trip, "q" format -- build_location, not generate_location:
    # this exercises exactly the fix df_to_labware itself relies on (no database needed)
    bottle = build_location(TBottle1L,"df interop test bottle")
    deposit!(bottle[1,1],10u"g"*rgt"paba")
    df_q,units_q = labware_to_df(bottle,"q";reagent_context=[CHESSCore,TestChemOrg])
    @test df_q.labware[1] == CHESSCore.product(bottle).name # product-based, not typeof(lw)
    lws_q = df_to_labware(df_q,units_q;reagent_context=[CHESSCore,TestChemOrg])
    @test CHESSCore.product(lws_q[1]) === CHESSCore.product(bottle)
    @test stock(lws_q[1][df_q.well[1]]) == stock(bottle[1,1])
    @test !CHESSCore.is_committed(lws_q[1]) # df_to_labware never commits to a database by design

    # "vc" format round-trip on a Solution-derived stock (fits vc's volume/concentration model)
    bottle2 = build_location(TBottle1L,"df interop test bottle vc")
    deposit!(bottle2[1,1],100u"mL"*rgt"water")
    df_vc,units_vc = labware_to_df(bottle2,"vc";reagent_context=[CHESSCore,TestChemOrg])
    lws_vc = df_to_labware(df_vc,units_vc;reagent_context=[CHESSCore,TestChemOrg])
    @test stock(lws_vc[1][df_vc.well[1]]) == stock(bottle2[1,1])
    @test !CHESSCore.is_committed(lws_vc[1])

    # "vc" format also works on a Mixture-derived stock (cross-dimension branch: mass/volume)
    bottle3 = build_location(TBottle1L,"df interop test bottle vc mixture")
    deposit!(bottle3[1,1],10u"g"*rgt"paba")
    df_vc3,units_vc3 = labware_to_df(bottle3,"vc";reagent_context=[CHESSCore,TestChemOrg])
    @test units_vc3[1,"paba"] == "%"
    lws_vc3 = df_to_labware(df_vc3,units_vc3;reagent_context=[CHESSCore,TestChemOrg])
    @test stock(lws_vc3[1][df_vc3.well[1]]) == stock(bottle3[1,1])

    # df_to_stock / stock_to_df auto-detect format via the "volume" column (stock columns only --
    # df_to_labware strips the labware/name/well columns before calling df_to_stock internally)
    vc_only = select(df_vc,Not([:labware,:name,:well]))
    @test df_to_stock(vc_only,units_vc;reagent_context=[CHESSCore,TestChemOrg]) isa Vector{<:Stock}
    q_only = select(df_q,Not([:labware,:name,:well]))
    @test df_to_stock(q_only,units_q;reagent_context=[CHESSCore,TestChemOrg]) isa Vector{<:Stock}

    # empty-input branches: no rows in, no rows/columns out
    @test df_to_stock(DataFrame(),DataFrame()) == Stock[]
    @test stock_to_df(Stock[]) == (DataFrame(),DataFrame())
    @test df_to_labware(DataFrame(),DataFrame()) == Labware[]

    # stock_to_df rejects an unknown format name
    @test_throws ErrorException stock_to_df([b],"bogus_format")

    # vc_to_stock/q_to_stock give a clear error (not a deep MethodError) for dimensionally-mismatched
    # hand-authored units
    vc_bad = DataFrame(volume=[10.0],paba=[1.0])
    units_bad = DataFrame(volume=["g"],paba=["g/µL"])
    @test_throws ErrorException vc_to_stock(vc_bad,units_bad;reagent_context=[CHESSCore,TestChemOrg])

    q_bad = DataFrame(paba=[1.0])
    units_q_bad = DataFrame(paba=["g/µL"]) # a concentration-style unit in a quantity-format table
    @test_throws ErrorException q_to_stock(q_bad,units_q_bad;reagent_context=[CHESSCore,TestChemOrg])
end

@testset "Exception display" begin
    @test occursin("Well Capacity Error",sprint(showerror,WellCapacityError(10u"mL",5u"mL")))
    @test occursin("Mixing Error",sprint(showerror,MixingError(rgt"paba","too little")))
    @test occursin("Already-Located-In Error",sprint(showerror,AlreadyLocatedInError()))
    @test occursin("Locked Location Error",sprint(showerror,LockedLocationError(test_lab)))
    @test occursin("Fixed Membership Error",sprint(showerror,FixedMembershipError(plate1,"fixed slots")))
    @test occursin("Placement Error",sprint(showerror,PlacementError(dr1,plate1,["the slot is taken"])))
    @test occursin("Child Not Found Error",sprint(showerror,ChildNotFoundError(test_lab,"nope")))
    @test occursin("Ambiguous Child Name Error",sprint(showerror,AmbiguousChildNameError(test_lab,"dup",[l1,l2])))
    @test occursin("Uncommitted Location Error",sprint(showerror,UncommittedLocationError(build_location(TPlate96,"x"))))
end

@testset "Labware misc accessors" begin
    @test CHESSCore.wells(plate1) == children(plate1)
    @test CHESSCore.vendor(plate1) == "Test"
    @test CHESSCore.catalog(plate1) == "TPlate96"
    @test collect(eachindex(plate1)) == collect(eachindex(CHESSCore.wells(plate1)))
end

@testset "stock() is Well-only, no misleading Location fallback" begin
    @test_throws MethodError stock(plate1) # Labware can't hold a Stock at all
    generic = GenericLocation(nothing,"generic loc")
    @test_throws MethodError stock(generic)
end

@testset "Stock equality, hashing, membership, and display" begin
    # ==/hash contract: hash must agree with the existing a==a+Empty() identity test
    @test a == a+Empty()
    @test hash(a) == hash(a+Empty())
    @test hash(a) == hash(a) # trivially reflexive, sanity check

    # isapprox: same reagents/organisms -> true; differing keys -> false
    @test isapprox(a,a)
    @test !isapprox(a,b) # different reagent sets entirely
    close_a = 99.9999999999u"mL"*rgt"water"
    @test isapprox(a,close_a;atol=1e-6u"mL")
    @test !isapprox(a,close_a;atol=0u"mL",rtol=0)

    # membership
    @test rgt"paba" in b
    @test !(rgt"iron_nitrate" in b)
    @test rgt"water" in a
    @test !(rgt"glycerol" in a)
    @test org"EAL_01" in e
    @test !(org"EBE_01" in e)

    # reagent_display(::Culture) -- currently-untested three-tuple path with organisms populated
    out_solids,out_liquids,out_organisms = reagent_display(e)
    @test isempty(out_solids) && isempty(out_liquids)
    @test out_organisms["Examplococcus alpha 01"]["Amount"] == (1.0,"mL*OD")

    # show variants not covered by the Mixture-only check in "reagent_display / show consolidation"
    for x in (a, e, Empty())
        str = sprint(show, MIME"text/plain"(), x)
        @test !isempty(str)
    end
    @test !isempty(sprint(show,a)) # plain, non-MIME Base.show(io::IO,s::Stock)
end

@testset "Species/Reagent parsing edge cases" begin
    # single bare Module (not a Vector) -- lookup_named_value(unitmod::Module, ex::Symbol, check).
    # Note: speciesparse uses plain Meta.parse, unlike the @spc_str macro's special ASCII-name handling
    # (see its docstring) -- so "Na+"/"Cl-" (valid spc_str names, invalid Julia syntax) can't be used
    # here; H⁺/OH⁻ (unicode identifiers, valid plain Julia syntax) are the right fixtures instead.
    @test speciesparse("H⁺";species_context=CHESSCore) === H⁺

    # a string-encoded compound expression -- exercises both the :call-head recursive branch and
    # the bare-Number-literal overload (the `2` itself routes through lookup_named_value too)
    @test speciesparse("2*H⁺";species_context=CHESSCore).products == (2*H⁺).products

    # hint branch 1: symbol found in a globally-registered lab module, but not in the given context
    err1 = try
        reagentparse("hint_only";reagent_context=[CHESSCore])
        nothing
    catch e
        e
    end
    @test err1 isa ArgumentError
    @test occursin("globally registered",sprint(showerror,err1))

    # hint branch 2: not found anywhere, but close enough to something for a Levenshtein suggestion
    err2 = try
        reagentparse("wter";reagent_context=[CHESSCore,TestChemOrg])
        nothing
    catch e
        e
    end
    @test err2 isa ArgumentError
    @test occursin("Did you mean",sprint(showerror,err2))

    # no-suggestion sub-branch: nothing close enough to match
    @test_throws ArgumentError reagentparse("zzzznotreal";reagent_context=[CHESSCore,TestChemOrg])

    # Species's 2-arg convenience constructor (charge defaults to 0)
    @test Species("standalone name",12.0u"g/mol") == Species("standalone name",0,12.0u"g/mol")

    @test charge(Cl⁻) == -1

    # dissolution(::Reagent)'s default-identity fallback -- rgt"water" has no registered dissolution
    @test dissolution(rgt"water").products == Dict(CHESSCore.Species(name(rgt"water"),0,molecular_weight(rgt"water"))=>1)

    # commutative Species/Dissolution operator overloads
    @test Cl⁻*2 == 2*Cl⁻
    @test Cl⁻ + (Na⁺+Cl⁻) == (Na⁺+Cl⁻) + Cl⁻
    @test hash(Cl⁻*2) == hash(2*Cl⁻)
    @test (Na⁺+Cl⁻)*2 == 2*Cl⁻ + 2*Na⁺
    @test_throws ArgumentError -1*Na⁺ # coefficients must be non-negative

    # convert(::DensityUnits,::Molarity,...) / convert(::MolarityUnits,::Density,...) -- were dead
    # code (the signature took a full Quantity for `y` but the body called uconvert(y,...), which
    # requires bare Units), fixed to take Units like the MassUnits/AmountUnits pair does
    @test convert(u"g/mL",1u"mol/L",rgt"paba") ≈ uconvert(u"g/mL",1u"mol/L"*molecular_weight(rgt"paba"))
    @test convert(u"mol/L",1u"g/mL",rgt"paba") ≈ uconvert(u"mol/L",1u"g/mL"/molecular_weight(rgt"paba"))
end

@testset "Location primitives: lock/activity/re-parenting" begin
    # lock!/unlock!/toggle_lock! directly, on a standalone (non-shared) fixture
    standalone = build_location("lock test room")
    @test !is_locked(standalone)
    lock!(standalone)
    @test is_locked(standalone)
    unlock!(standalone)
    @test !is_locked(standalone)
    toggle_lock!(standalone)
    @test is_locked(standalone)
    toggle_lock!(standalone)
    @test !is_locked(standalone)

    # activate!/deactivate!/toggle_activity! directly
    @test is_active(standalone)
    deactivate!(standalone)
    @test !is_active(standalone)
    activate!(standalone)
    @test is_active(standalone)
    toggle_activity!(standalone)
    @test !is_active(standalone)
    toggle_activity!(standalone)
    @test is_active(standalone)

    # rename!: any location but a well, to any non-empty name (a sibling's name included)
    rn_parent = build_location("rename parent")
    rn_child = build_location("rename child")
    rn_sibling = build_location("rename sibling")
    move_into!(rn_parent,rn_child)
    move_into!(rn_parent,rn_sibling)
    rename!(rn_child,"renamed child")
    @test name(rn_child) == "renamed child"
    @test length(children_named(rn_parent,"renamed child")) == 1
    rename!(rn_child,"rename sibling")
    @test name(rn_child) == name(rn_sibling)
    @test length(children_named(rn_parent,"rename sibling")) == 2
    @test_throws ArgumentError rename!(rn_child,"")
    @test_throws ArgumentError rename!(rn_child,"   ")
    @test name(rn_child) == "rename sibling"
    rn_plate = build_location(TPlate96,"rename plate")
    rename!(rn_plate,"renamed plate")
    @test name(rn_plate) == "renamed plate"
    @test_throws ArgumentError rename!(children(rn_plate)[1,1],"Z9")

    # re-parenting: move_into! removes the child from its OLD parent, not just adds it to the new one
    parentA = build_location("parent A")
    parentB = build_location("parent B")
    child = build_location("reparented child")
    move_into!(parentA,child)
    @test child in children(parentA)
    @test CHESSCore.parent(child) === parentA
    move_into!(parentB,child)
    @test child ∉ children(parentA)
    @test child in children(parentB)
    @test CHESSCore.parent(child) === parentB

    # add_to!(::Nothing,...) directly -- makes a location rootless
    CHESSCore.add_to!(nothing,child)
    @test CHESSCore.parent(child) === nothing

    # softequal's type-mismatch branch (existing tests only compare same-typed locations)
    @test !CHESSCore.softequal(build_location("x"),build_location(TPlate96,"y"))
    @test CHESSCore.softequal(nothing,nothing)

    # ancestors(...;rev=true) -- read-only against the shared core_fixtures.jl tree
    real_well = plate1[1,1]
    @test ancestors(real_well;rev=true) == reverse(ancestors(real_well))

    # get_all_within -- plate1 (96 wells) is already moved into main_room, itself in test_lab
    @test length(get_all_within(test_lab,Well)) == 9*96 # plate1 and the eight plates in the THotel drawers

    # Nothing-argument defensive overloads (root locations have no parent)
    @test location_id(nothing) === nothing
    @test is_active(nothing) == false
    @test is_locked(nothing) == false
end

@testset "Detailed MIME\"text/plain\" Location reports" begin
    # compact show is untouched -- still just the name
    @test sprint(show,test_lab) == "Test Lab"

    # GenericLocation: test_lab has children and inherited+own attributes
    generic_report = sprint(show,MIME("text/plain"),test_lab)
    @test occursin("Test Lab",generic_report)
    @test occursin("Children:",generic_report)
    @test occursin("Attributes:",generic_report)
    @test occursin("Temperature",generic_report)
    @test occursin("GenericLocation: 3",generic_report) # 3 direct children (main/culture/robot room)

    # Labware: plate1 has 96 wells -- must summarize, never enumerate every well's own name
    labware_report = sprint(show,MIME("text/plain"),plate1)
    @test occursin("Labware:",labware_report)
    @test occursin("Children:",labware_report)
    @test occursin("96 total",labware_report)
    @test !occursin(name(plate1[1,1]),labware_report)

    # Well: delegates to Stock's own detailed display
    well = plate1[1,1]
    deposit!(well,1u"µL"*rgt"water")
    well_report = sprint(show,MIME("text/plain"),well)
    @test occursin("Well:",well_report)
    @test occursin("capacity",well_report)
    @test occursin("water",well_report) # delegated Stock report shows its reagent table

    # Instrument: capability data from its heads, plus a read grouped-by-kind/most-recent-few summary
    inst = CHESSCore.build_location(IncubatorModelX,"Test Incubator")
    record_read!(inst,read"TestpH"("5.0",DateTime(2024,1,1)))
    record_read!(inst,read"TestpH"("6.0",DateTime(2024,1,2)))
    record_read!(inst,read"TestpH"("7.0",DateTime(2024,1,3)))
    record_read!(inst,read"TestpH"("8.0",DateTime(2024,1,4)))
    inst_report = sprint(show,MIME("text/plain"),inst)
    @test occursin("Instrument capabilities:",inst_report)
    @test occursin("Temperature",inst_report) # actuatable_attributes
    @test occursin("Reads:",inst_report)
    @test occursin("TestpH",inst_report)
    @test occursin("+1 more",inst_report) # 4 reads, nshow=3 -> "+1 more"
end

function _is_json_safe(x)
    x isa Union{Nothing,AbstractString,Real,Bool} && return true
    x isa AbstractDict && return all(k -> k isa AbstractString, keys(x)) && all(_is_json_safe, values(x))
    x isa AbstractVector && return all(_is_json_safe, x)
    return false
end

@testset "Location <-> Dict interchange" begin
    # Stock <-> Dict: Mixture, Solution, Culture (organisms + solids + liquids)
    culture = (a/10) + e # Solution/10 + Culture -> Culture with both a liquid and an organism
    for s in (a, b, culture)
        d = stock_to_dict(s; reagent_context=[CHESSCore,TestChemOrg])
        @test _is_json_safe(d)
        @test dict_to_stock(d; reagent_context=[CHESSCore,TestChemOrg]) == s
    end

    # Attribute <-> Dict, including missing/Unknown sentinel states
    attr = Temperature(20u"°C")
    @test dict_to_attribute(attribute_to_dict(attr)) == attr
    attr_missing = Temperature(missing)
    d_missing = attribute_to_dict(attr_missing)
    @test d_missing["state"] == "missing" && ismissing(CHESSCore.value(dict_to_attribute(d_missing)))
    attr_unknown = Temperature(Unknown)
    d_unknown = attribute_to_dict(attr_unknown)
    @test d_unknown["state"] == "unknown" && isunknown(CHESSCore.value(dict_to_attribute(d_unknown)))

    # Read <-> Dict: quantitative, qualitative, and missing/Unknown states
    r_quant = TestAbsorbance(50u"percent",DateTime(2024,1,1))
    @test dict_to_read(read_to_dict(r_quant)) == r_quant
    r_qual = read"TestpH"("7.0",DateTime(2024,1,2))
    @test dict_to_read(read_to_dict(r_qual)) == r_qual
    r_missing = TestAbsorbance(missing)
    d_r_missing = read_to_dict(r_missing)
    @test d_r_missing["state"] == "missing" && ismissing(CHESSCore.value(dict_to_read(d_r_missing)))
    r_unknown = TestAbsorbance(Unknown)
    d_r_unknown = read_to_dict(r_unknown)
    @test d_r_unknown["state"] == "unknown" && isunknown(CHESSCore.value(dict_to_read(d_r_unknown)))

    # Location <-> Dict: GenericLocation tree with nested children + attributes + reads
    root = CHESSCore.GenericLocation(nothing,"interchange root")
    child = CHESSCore.GenericLocation(nothing,"interchange child")
    move_into!(root,child)
    set_attribute!(root,Temperature(22u"°C"))
    set_attribute!(child,Humidity(30u"percent")) # a `missing`-valued Attribute makes Attribute's own
    # == return `missing` (not `false`) -- a pre-existing quirk unrelated to this interchange -- which
    # would make softequal itself throw below; the missing/Unknown states are already covered directly
    # via attribute_to_dict/dict_to_attribute above, so use a concrete value here.
    record_read!(root,r_quant)
    d_root = location_to_dict(root)
    @test _is_json_safe(d_root)
    root2 = dict_to_location(d_root)
    @test CHESSCore.softequal(root,root2)

    # a generic location with a locked child exercises the deferred is_locked application
    locked_root = CHESSCore.GenericLocation(nothing,"locked root")
    move_into!(locked_root,CHESSCore.GenericLocation(nothing,"locked child"),true) # lock=true
    locked_root2 = dict_to_location(location_to_dict(locked_root))
    @test CHESSCore.softequal(locked_root,locked_root2)
    @test is_locked(children(locked_root2)[1]) # the deferred-lock reconstruction actually took effect

    # Instrument: capabilities in the dict are informational; the product decides on the way back
    inst2 = CHESSCore.build_location(IncubatorModelX,"interchange instrument")
    record_read!(inst2,r_qual)
    d_inst = location_to_dict(inst2)
    @test d_inst["actuatable_attributes"] == ["Temperature"]
    @test d_inst["product"] == "IncubatorModelX"
    inst2b = dict_to_location(d_inst)
    @test CHESSCore.softequal(inst2,inst2b)
    @test CHESSCore.actuatable_attributes(inst2b) == Set([:Temperature])

    # Occupants round-trip with their slot and placement
    bs = build_location(THotel,"interchange hotel")
    dr = build_location(TDrawer,"interchange drawer")
    pl = build_location(TPlate96,"interchange plate")
    move_into!(bs,dr;slot="C1")
    move_into!(dr,pl;slot="A2",placement=CHESSCore.Placement(rotation=180))
    bs2 = dict_to_location(location_to_dict(bs))
    dr2b = only(filter(c -> c isa Labware,children(bs2)))
    pl2 = only(filter(c -> c isa Labware,children(dr2b)))
    @test CHESSCore.slot(dr2b) == "C1"
    @test CHESSCore.slot(pl2) == "A2"
    @test CHESSCore.placement(pl2).rotation == 180
    @test occupancy(bs2) == occupancy(bs) == 1//4

    # standalone Well (not attached to any Labware)
    standalone_well = CHESSCore.Well(nothing,"standalone",Well1000000;stock=b)
    d_well = location_to_dict(standalone_well; reagent_context=[CHESSCore,TestChemOrg])
    @test _is_json_safe(d_well)
    well2 = dict_to_location(d_well; reagent_context=[CHESSCore,TestChemOrg])
    @test CHESSCore.softequal(standalone_well,well2)

    # Labware: an entire plate + its wells round-trips as one unit (the explicit non-flat exception)
    deposit!(plate1[1,1],1u"µL"*rgt"water")
    d_plate = location_to_dict(plate1; reagent_context=[CHESSCore,TestChemOrg])
    @test _is_json_safe(d_plate)
    @test length(d_plate["wells"]) == shape(plate1)[1] && length(d_plate["wells"][1]) == shape(plate1)[2]
    plate2 = dict_to_location(d_plate; reagent_context=[CHESSCore,TestChemOrg])
    @test CHESSCore.product(plate2) === CHESSCore.product(plate1)
    @test name(plate2) == name(plate1)
    for row in 1:shape(plate1)[1], col in 1:shape(plate1)[2]
        @test stock(plate2[row,col]) == stock(plate1[row,col])
    end
end

@testset "CHESSCoreCHESSRenderingExt: labware_scene" begin
    plate = build_location(TPlate96,"Plotting Test Plate")
    sc = labware_scene(plate)
    @test sc isa CHESSRendering.Scene
    @test count(p -> p.role === :well, sc.prims) == prod(shape(plate))
    @test any(p -> p isa CHESSRendering.Label && p.text == "Plotting Test Plate", sc.prims)
    @test well_grid(plate) isa CHESSRendering.WellGrid

    deposit!(plate[1,1],10u"µL"*rgt"water")
    sc2 = labware_scene(plate; well_heatmap=true)
    @test any(p -> p.role === :colorbar, sc2.prims)
    wells = Dict(p.ref => p for p in sc2.prims if p.role === :well)
    @test wells["A1"].fill != wells["A2"].fill     # the filled well is coloured, an empty one is the lowest value
    @test startswith(CHESSRendering.to_svg(sc2), "<svg ")
end

@testset "observe!: declare state without history" begin
    w=Well(nothing,"observed well",Well1000)
    deposit!(w,100u"µL"*rgt"water"+2.35u"mg"*rgt"paba")

    # a component observation replaces exactly that component and leaves the rest alone
    observe!(w,rgt"paba",2.04u"mg")
    @test solids(stock(w))[rgt"paba"] == 2.04u"mg"
    @test liquids(stock(w))[rgt"water"] == 100u"µL"

    # observing a liquid changes the total volume
    observe!(w,rgt"water",50u"µL")
    @test quantity(stock(w)) == 50u"µL"

    # zero asserts absence, and a new component can appear out of nowhere
    observe!(w,rgt"paba",0u"mg")
    @test !haskey(solids(stock(w)),rgt"paba")
    observe!(w,org"EAL_01",0.1u"OD*mL")
    @test stock(w) isa Culture

    @test_throws ArgumentError observe!(w,rgt"paba",1u"µL") # wrong dimension for a solid
    @test_throws DomainError observe!(w,rgt"paba",-1u"mg")
    @test_throws WellCapacityError observe!(w,rgt"water",2u"mL") # Well1000 holds 1 mL

    # set_component doesn't touch the original stock
    s=100u"µL"*rgt"water"
    @test set_component(s,rgt"water",0u"µL") == Empty()
    @test s == 100u"µL"*rgt"water"

    # scalar facets
    observe!(w,:active,false)
    @test !is_active(w)
    @test_throws ArgumentError observe!(w,:colour,1)
    @test_throws ArgumentError observe!(w,:cost,1.0) # cost is a property of the lots that went in, not of a well

    # attributes are own attributes; missing defers to the parent
    room=GenericLocation(nothing,"observed room")
    bench=GenericLocation(nothing,"observed bench")
    move_into!(room,bench)
    set_attribute!(room,Temperature(37u"°C"))
    observe!(bench,Temperature(30u"°C"))
    @test environment(bench)[:Temperature] == Temperature(30u"°C")
    observe!(bench,Temperature(missing))
    @test environment(bench)[:Temperature] == Temperature(37u"°C")

    # position: moves like move_into!, ignores the child's lock, and is a no-op if already there
    bench2=GenericLocation(nothing,"other bench")
    lock!(bench)
    observe!(bench,bench2)
    @test parent(bench) === bench2
    @test is_locked(bench)
    @test !(bench in children(room))
    observe!(bench,bench2)
    @test count(==(bench),children(bench2)) == 1
    observe!(bench,nothing)
    @test isnothing(parent(bench))
    @test_throws FixedMembershipError observe!(w,room) # wells stay fused to their labware
end

@testset "Lot" begin
    product = ReagentProduct("Gamma Supply";catalog_number="G200")
    l = Lot(product,"LOT0001";gtin="00000000000000",quantity=2.5u"L",cost=61.5,received=Date(2026,10,14))
    @test l == Lot("Gamma Supply","G200","LOT0001";gtin="00000000000000",quantity=2.5u"L",cost=61.5,received=Date(2026,10,14))
    @test hash(l) == hash(Lot("Gamma Supply","G200","LOT0001";gtin="00000000000000",quantity=2.5u"L",cost=61.5,received=Date(2026,10,14)))
    @test sprint(show,l) == "Gamma Supply G200 lot LOT0001"
    @test_throws ArgumentError Lot("Gamma Supply","G200","")
    @test_throws ArgumentError Lot("Gamma Supply","G200","X";quantity=1u"s")
    @test_throws DomainError Lot("Gamma Supply","G200","X";quantity=-1u"g")
    @test_throws DomainError Lot("Gamma Supply","G200","X";cost=-1)
    @test_throws ArgumentError Lot(ReagentProduct("in-house"),"X")

    expiring = Lot(product,"LOT0001";expires=Date(2027,3,1))
    @test expiring.expires == Date(2027,3,1)
    @test ismissing(Lot(product,"LOT0001").expires)
    @test expiring == Lot(product,"LOT0001") # the expiry is not part of a lot's identity
    @test expiring == Lot(product,"LOT0001";expires=Date(2027,4,1))
    @test hash(expiring) == hash(Lot(product,"LOT0001"))
    @test hash(expiring) == hash(Lot(product,"LOT0001";expires=Date(2027,3,1)))
    @test dict_to_lot(lot_to_dict(expiring)) == expiring
    @test !haskey(lot_to_dict(Lot(product,"LOT0001")),"expires") # older records have none

    @test is_untraced(untraced_lot)
    @test !is_untraced(l) && !is_untraced(nothing) && !is_untraced(missing)
    @test_throws ArgumentError Lot("<untraced>","untraced","untraced")
    @test dict_to_lot(lot_to_dict(untraced_lot)) === untraced_lot
    @test_throws ArgumentError observe!(build_location(TBottle1L,"untraced bottle"),untraced_lot)

    bottle = build_location(TBottle1L,"HCl bottle")
    @test isnothing(lot(bottle))
    @test isnothing(observe!(bottle,l))
    @test lot(bottle) == l
    other = Lot("Gamma Supply","G200","MKCS9056")
    observe!(bottle,other)
    @test lot(bottle) == other # a new lot replaces the earlier one
    @test isnothing(lot(bottle[1,1]))
    @test_throws ArgumentError observe!(bottle[1,1],l) # only labware is received as a lot

    d = location_to_dict(bottle)
    @test dict_to_lot(d["lot"]) == other
    observe!(bottle,l)
    @test lot(dict_to_location(location_to_dict(bottle))) == l
    @test !haskey(location_to_dict(build_location(TBottle1L,"plain")),"lot")
end

@testset "withdraw!: an empty well" begin
    empty_plate=build_location(TPlate96)
    err=try; CHESSCore.withdraw!(empty_plate["A1"],1u"μL"); nothing; catch e; e; end
    @test err isa ErrorException
    @test occursin("empty well",err.msg)
end

@testset "withdraw!/transfer!/discard!: component class" begin
    org=org"EAL_01"
    mk()=Well(nothing,"c",Well1000000;stock=(2u"OD*mL"*org)+(10u"g"*rgt"paba")+(100u"mL"*rgt"water"))
    # Liquid: only the liquid volume changes, solids and organisms stay
    w=mk(); out=CHESSCore.withdraw!(w,25u"mL";class=Liquid)
    @test liquids(out)[rgt"water"] ≈ 25u"mL" && isempty(solids(out)) && isempty(organisms(out))
    @test liquids(stock(w))[rgt"water"] ≈ 75u"mL"
    @test solids(stock(w))[rgt"paba"] ≈ 10u"g" && organisms(stock(w))[org] ≈ 2u"OD*mL"
    # Solid
    w=mk(); out=CHESSCore.withdraw!(w,4u"g";class=Solid)
    @test out isa Mixture && solids(out)[rgt"paba"] ≈ 4u"g"
    @test solids(stock(w))[rgt"paba"] ≈ 6u"g" && liquids(stock(w))[rgt"water"] ≈ 100u"mL"
    # Organism, widened signature takes a Biomass
    w=mk(); out=CHESSCore.withdraw!(w,0.5u"OD*mL";class=Strain)
    @test organisms(out)[org] ≈ 0.5u"OD*mL" && isempty(liquids(out)) && isempty(solids(out))
    @test organisms(stock(w))[org] ≈ 1.5u"OD*mL" && liquids(stock(w))[rgt"water"] ≈ 100u"mL"
    # Solution: the liquid phase, solutes in proportion, organisms stay
    w=mk(); out=CHESSCore.withdraw!(w,50u"mL";class=Solution)
    @test out isa Solution && liquids(out)[rgt"water"] ≈ 50u"mL" && solids(out)[rgt"paba"] ≈ 5u"g"
    @test solids(stock(w))[rgt"paba"] ≈ 5u"g" && organisms(stock(w))[org] ≈ 2u"OD*mL"
    # removing a whole class changes the stock type
    w=mk(); CHESSCore.withdraw!(w,2u"OD*mL";class=Strain); @test stock(w) isa Solution
    w=mk(); CHESSCore.withdraw!(w,100u"mL";class=Liquid); @test stock(w) isa Culture # organisms and solids remain
    w=Well(nothing,"s",Well1000000;stock=(10u"g"*rgt"paba")+(100u"mL"*rgt"water"))
    CHESSCore.withdraw!(w,100u"mL";class=Solution); @test stock(w) isa Empty
    w=Well(nothing,"s",Well1000000;stock=(10u"g"*rgt"paba")+(100u"mL"*rgt"water"))
    CHESSCore.withdraw!(w,100u"mL";class=Liquid); @test stock(w) isa Mixture
    # errors
    w=mk()
    @test_throws MixingError CHESSCore.withdraw!(w,11u"g";class=Solid)
    @test_throws MixingError CHESSCore.withdraw!(w,101u"mL";class=Solution)
    @test_throws ErrorException CHESSCore.withdraw!(w,1u"mL";class=Solid) # wrong dimension
    @test_throws ErrorException CHESSCore.withdraw!(w,1u"g";class=Strain)
    @test_throws ArgumentError CHESSCore.withdraw!(w,1u"mL";class=Gas)
    @test_throws ArgumentError CHESSCore.withdraw!(w,1u"mL";class=Mixture)
    @test stock(w)==stock(mk()) # failed withdrawals leave the well untouched
    m=Well(nothing,"m",Well1000000;stock=10u"g"*rgt"paba")
    err=try; CHESSCore.withdraw!(m,1u"mL";class=Liquid); nothing; catch e; e; end
    @test err isa ErrorException && occursin("no liquid",err.msg)
    @test_throws ErrorException CHESSCore.withdraw!(Well(nothing,"e",Well1000000),1u"mL";class=Liquid)
    # class=nothing is the proportional behavior
    a=mk(); b=mk()
    CHESSCore.withdraw!(a,50u"mL"); CHESSCore.withdraw!(b,50u"mL";class=nothing)
    @test stock(a)==stock(b) && liquids(stock(a))[rgt"water"] ≈ 50u"mL" && solids(stock(a))[rgt"paba"] ≈ 5u"g"
    # transfer! and discard! carry the class; aseptic handling is unchanged
    D=mk(); R=Well(nothing,"r",Well1000000)
    transfer!(D,R,1u"OD*mL";class=Strain)
    @test organisms(stock(R))[org] ≈ 1u"OD*mL" && isempty(liquids(stock(R)))
    @test organisms(stock(D))[org] ≈ 1u"OD*mL"
    discard!(D,20u"mL";class=Liquid)
    @test liquids(stock(D))[rgt"water"] ≈ 80u"mL" && solids(stock(D))[rgt"paba"] ≈ 10u"g"
    S=Well(nothing,"S",Well1000000;stock=(10u"g"*rgt"paba")+(10u"mL"*rgt"water")); T=Well(nothing,"T",Well1000000)
    observe!(S,:sterile,true); observe!(T,:sterile,true)
    transfer!(S,T,5u"mL";class=Liquid); @test is_sterile(S) && is_sterile(T)
    transfer!(S,T,1u"g";class=Solid); @test is_sterile(S) && is_sterile(T)
    transfer!(S,T,5u"mL";class=Liquid,aseptic=false); @test !is_sterile(S) && !is_sterile(T)
    # drain!, sterilize!, empty! are unaffected
    w=mk(); drain!(w); @test stock(w) isa Culture && isempty(liquids(stock(w))) && isempty(solids(stock(w)))
    w=mk(); sterilize!(w); @test stock(w) isa Solution || stock(w) isa Mixture || stock(w) isa Empty
    w=mk(); empty!(w); @test stock(w) isa Empty
end

@testset "Sterility flag and rule" begin
    sw()=Well(nothing,"w",Well1000000;stock=100u"mL"*rgt"water")
    @test !is_sterile(Well(nothing,"new",Well1000000)) # a new well is not sterile
    S=sw(); W=Well(nothing,"W",Well1000000)
    observe!(S,:sterile,true); observe!(W,:sterile,true)
    @test is_sterile(S) && is_sterile(W)
    transfer!(S,W,10u"mL") # aseptic by default: sterile into sterile
    @test is_sterile(W) && is_sterile(S)
    P=Well(nothing,"P",Well50000;stock=5u"g"*rgt"paba")
    transfer!(P,W,5u"g";aseptic=false) # a non-aseptic transfer taints both ends
    @test !is_sterile(W) && !is_sterile(P)
    observe!(W,:sterile,true) # an observation sets it again
    @test is_sterile(W)
    C=Well(nothing,"C",Well1000000)
    transfer!(S,C,5u"mL";aseptic=false) # open source from a sterile bottle
    @test !is_sterile(S) && !is_sterile(C)
    # aseptic into a non-sterile destination, and from a non-sterile source, stays non-sterile
    observe!(S,:sterile,true)
    transfer!(S,C,1u"mL"); @test !is_sterile(C) && is_sterile(S)
    # organisms win on read
    cult=Well(nothing,"cult",Well1000000;stock=(2u"OD*mL"*org"EAL_01")+100u"mL"*rgt"water")
    observe!(cult,:sterile,true)
    @test cult.sterile && !is_sterile(cult)
    observe!(W,:sterile,true); observe!(cult,:sterile,true)
    transfer!(cult,W,1u"mL")
    @test !is_sterile(W)
    # discard
    D=sw(); observe!(D,:sterile,true)
    discard!(D,1u"mL"); @test is_sterile(D)
    discard!(D,1u"mL";aseptic=false); @test !is_sterile(D)
    # labware observation sets every well
    plate=build_location(TPlate96)
    observe!(plate,:sterile,true)
    @test all(is_sterile,get_all_within(plate,Well))
    @test_throws ArgumentError observe!(Well(nothing,"x",Well200),:bogus,true)
    @test_throws ArgumentError observe!(GenericLocation(nothing,"g"),:sterile,true)
end

@testset "volume_estimate warns once per reagent" begin
    a = Solid("warn-once solid a",100.0u"g/mol",missing)
    b = Solid("warn-once solid b",100.0u"g/mol",missing)
    ma, mb = 1u"g"*a, 1u"g"*b
    @test_logs (:warn,r"warn-once solid a") volume_estimate(ma)
    @test_logs volume_estimate(ma)
    @test volume_estimate(ma) == 0u"mL" # the estimate is unchanged
    @test_logs (:warn,r"warn-once solid b") volume_estimate(mb)
    @test_logs volume_estimate(mb)
end
