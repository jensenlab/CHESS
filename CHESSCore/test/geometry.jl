# Shapes, slot specifications and fit rules. The interfaces below are fixture vocabulary for these tests.
using CHESSCore: Box, RoundedBox, Cylinder, Frustum, Composite, BoundingBox, bounding_box, dimensions, shape_height, volume,
    Rect, Disc, footprint, read_shape, Single, CellGrid, Stack, Slot, cell_centre, slot_centre, validate_slots, row_letters,
    grid, ring, pile, cell_grid, read_slots, Occupant, Placement, Fit, holds, clears, cells_covered, pitch_matches, fit,
    stack_in, stack_out, cell_count, Fields, RegistryLoadError

for (n,d) in ("G2SBSPlate" => "A plate with the SBS footprint","G2PCRLabware" => "PCR tubes, strips and wafers in a block",
              "G2WellPlug" => "Something plugged into a well of a deep block","G2Tube" => "A tube gripped by a bore")
    register!(HoldingInterface(n,d,missing,missing,(;)))
end

toml_fields(text) = Fields("fixture.toml",CHESSCore.TOML.parse(text))
# entry types call `_check_unused` once the whole table is read; mirror that so unknown keys are reported
checked(f,fields) = (v = f(fields); CHESSCore._check_unused(fields); v)
load_error(f) = try f(); nothing catch e e isa RegistryLoadError ? sprint(showerror,e) : rethrow() end
contains(s,parts...) = s !== nothing && all(p -> occursin(p,s),parts)

@testset "Geometry" begin

@testset "Shapes" begin
    b = Box(127.76u"mm",85.48u"mm",14.35u"mm")
    @test dimensions(bounding_box(b)) == (127.76u"mm",85.48u"mm",14.35u"mm")
    @test volume(b) ≈ 127.76*85.48*14.35*u"μL"
    @test_throws ArgumentError Box(127,85,14)                         # lengths carry units
    @test_throws ArgumentError Box(0u"mm",1u"mm",1u"mm")
    @test Box(1u"cm",2u"cm",3u"cm") == Box(10u"mm",20u"mm",30u"mm")   # unit conversion at the boundary
    rb = RoundedBox(127.76u"mm",85.48u"mm",14.35u"mm";corner_radius=3u"mm",a1_chamfer=5u"mm")
    @test dimensions(bounding_box(rb)) == dimensions(bounding_box(b))
    @test volume(rb) < volume(b)
    @test volume(RoundedBox(10u"mm",10u"mm",1u"mm";corner_radius=5u"mm")) ≈ π*25*u"μL"   # radius of half the side is a disc
    @test_throws ArgumentError RoundedBox(10u"mm",10u"mm",1u"mm";corner_radius=6u"mm")
    @test_throws ArgumentError RoundedBox(10u"mm",10u"mm",1u"mm";a1_chamfer=10u"mm")
    @test RoundedBox(10u"mm",10u"mm",1u"mm";bottom_chamfer=2u"mm").bottom_chamfer == 2.0
    @test_throws ArgumentError RoundedBox(10u"mm",10u"mm",1u"mm";bottom_chamfer=5u"mm")
    c = Cylinder(10u"mm",20u"mm")
    @test volume(c) ≈ π*25*20*u"μL"
    @test dimensions(bounding_box(c)) == (10u"mm",10u"mm",20u"mm")
    f = Frustum(2u"mm",6u"mm",9u"mm")
    @test volume(f) ≈ π*9/3*(1+3+9)*u"μL"
    @test dimensions(bounding_box(f)) == (6u"mm",6u"mm",9u"mm")    # larger end
    @test Frustum(6u"mm",6u"mm",9u"mm") |> volume ≈ volume(Cylinder(6u"mm",9u"mm"))
    tube = Composite([Cylinder(10.8u"mm",30u"mm") => (0u"mm",0u"mm",8u"mm"), Frustum(2u"mm",10.8u"mm",8u"mm") => (0u"mm",0u"mm",0u"mm")])
    @test dimensions(bounding_box(tube)) == (10.8u"mm",10.8u"mm",38u"mm")
    @test shape_height(tube) == 38u"mm"
    @test footprint(tube) == Disc(10.8)                                 # parts on one axis, all round
    @test volume(tube) ≈ volume(Cylinder(10.8u"mm",30u"mm")) + volume(Frustum(2u"mm",10.8u"mm",8u"mm"))
    offset = Composite([Box(10u"mm",10u"mm",5u"mm") => (0u"mm",0u"mm",0u"mm"), Box(10u"mm",10u"mm",5u"mm") => (20u"mm",0u"mm",0u"mm")])
    @test dimensions(bounding_box(offset)) == (30u"mm",10u"mm",5u"mm")
    @test_throws ArgumentError Composite(Pair{Box,NTuple{3,typeof(1u"mm")}}[])
    @test footprint(b) == Rect(127.76,85.48)
    @test footprint(b;rotation=90) == Rect(85.48,127.76)
    @test footprint(b;rotation=180) == Rect(127.76,85.48)
    @test footprint(b;rotation=-90) == Rect(85.48,127.76)
    @test footprint(c;rotation=90) == Disc(10)
    @test_throws ArgumentError footprint(b;rotation=45)
    @test occursin("Box",sprint(show,b)) && occursin("chamfer",sprint(show,rb))
end

@testset "ShapeData" begin
    shape(text) = (f = toml_fields(text); checked(f -> read_shape(f,"body"),f))
    @test shape("[body]\nkind='box'\nlength='127.76 mm'\nwidth='85.48 mm'\nheight='14.35 mm'") == Box(127.76u"mm",85.48u"mm",14.35u"mm")
    @test shape("[body]\nkind='rounded_box'\nlength='10 mm'\nwidth='10 mm'\nheight='2 mm'\ncorner_radius='1 mm'\na1_chamfer='2 mm'") ==
        RoundedBox(10u"mm",10u"mm",2u"mm";corner_radius=1u"mm",a1_chamfer=2u"mm")
    @test shape("[body]\nkind='rounded_box'\nlength='1 cm'\nwidth='10 mm'\nheight='2 mm'") == RoundedBox(10u"mm",10u"mm",2u"mm")
    @test shape("[body]\nkind='cylinder'\ndiameter='5 mm'\nheight='9 mm'") == Cylinder(5u"mm",9u"mm")
    @test shape("[body]\nkind='frustum'\nbottom_diameter='2 mm'\ntop_diameter='5 mm'\nheight='9 mm'") == Frustum(2u"mm",5u"mm",9u"mm")
    comp = shape("""
        [body]
        kind = 'composite'
        [[body.parts]]
        kind = 'cylinder'
        diameter = '10.8 mm'
        height = '30 mm'
        z = '8 mm'
        [[body.parts]]
        kind = 'frustum'
        bottom_diameter = '2 mm'
        top_diameter = '10.8 mm'
        height = '8 mm'
        """)
    @test dimensions(bounding_box(comp)) == (10.8u"mm",10.8u"mm",38u"mm")
    @test ismissing(read_shape(toml_fields("x = 1"),"body"))
    @test_throws RegistryLoadError read_shape(toml_fields("x = 1"),"body";required=true)
    @test contains(load_error(() -> shape("[body]\nkind='sphere'")),"[body]","kind","unknown shape kind")
    @test contains(load_error(() -> shape("[body]\nkind='box'\nlength='1 mm'\nwidth='1 mm'")),"fixture.toml","[body]","height","required")
    @test contains(load_error(() -> shape("[body]\nkind='box'\nlength='1 mm'\nwidth='1 mm'\nheight='1 mm'\ncolour='red'")),"colour","unknown field")
    @test contains(load_error(() -> shape("[body]\nkind='box'\nlength='1 mm'\nwidth='1 s'\nheight='1 mm'")),"width","dimension")
    @test contains(load_error(() -> shape("[body]\nkind='cylinder'\ndiameter='-1 mm'\nheight='1 mm'")),"[body]","positive")
    @test contains(load_error(() -> shape("[body]\nkind='composite'\nparts=[]")),"parts","at least one")
    @test contains(load_error(() -> shape("[body]\nkind='composite'\n[[body.parts]]\nkind='box'\nlength='1 mm'\nwidth='1 mm'")),"[body.parts[1]]","height")
end

@testset "SlotBuilders" begin
    @test [row_letters(i) for i in (1,8,26,27,52,53)] == ["A","H","Z","AA","AZ","BA"]
    plate = grid((14.38u"mm",11.24u"mm"),9u"mm",(8,12);fused=true,envelope=Cylinder(6.5u"mm",10u"mm"))
    @test length(plate) == 96
    @test plate[1].name == "A1" && plate[2].name == "B1" && plate[9].name == "A2" && plate[end].name == "H12"
    # slots are listed column by column, so a rack fills like a plate
    @test [s.name for s in grid((0u"mm",0u"mm"),9u"mm",(2,3))] == ["A1","B1","A2","B2","A3","B3"]
    @test slot_centre(plate[1]) == (14.38u"mm",11.24u"mm")
    @test slot_centre(plate[end]) == (14.38u"mm"+11*9u"mm",11.24u"mm"+7*9u"mm")
    @test all(s -> s.fused && s.rotations == [0],plate)
    @test grid((0u"mm",0u"mm"),(4.5u"mm",9u"mm"),(2,2))[4].centre == (4.5,9.0)
    r = ring((100u"mm",50u"mm"),40u"mm",4)
    @test [s.name for s in r] == ["1","2","3","4"]
    @test slot_centre(r[1]) == (140.0u"mm",50.0u"mm")
    @test isapprox(slot_centre(r[2])[1],100u"mm";atol=1e-9u"mm") && isapprox(slot_centre(r[2])[2],90u"mm";atol=1e-9u"mm")
    @test slot_centre(ring((0u"mm",0u"mm"),10u"mm",4;start_angle=90)[1])[2] ≈ 10u"mm"
    @test_throws ArgumentError ring((0u"mm",0u"mm"),10u"mm",0)
    p = pile("magazine",(0u"mm",0u"mm"),12;ends=(:top,))
    @test p.form == Stack(12,[:top]) && cell_count(p) == 12
    g = cell_grid("block",(50u"mm",40u"mm"),(8,4),9u"mm")
    @test g.form == CellGrid(8,4,9u"mm") && cell_count(g) == 32
    @test cell_centre(g,1,1) == (50u"mm"-13.5u"mm",40u"mm"-31.5u"mm")
    @test cell_centre(g,8,4) == (50u"mm"+13.5u"mm",40u"mm"+31.5u"mm")
    @test_throws BoundsError cell_centre(g,9,1)
    @test_throws ArgumentError cell_centre(p,1,1)
    @test_throws ArgumentError validate_slots([g,g])
    @test_throws CHESSCore.UnknownEntryError Slot("x",(0u"mm",0u"mm"),Single();accepts=["NoSuchInterface"])
    @test_throws ArgumentError Slot("x",(0u"mm",0u"mm"),Single();fused=true,accepts=["G2Tube"])
    @test_throws ArgumentError Slot("x",(0u"mm",0u"mm"),Stack(2);fused=true)
    @test_throws ArgumentError Slot("x",(0u"mm",0u"mm"),Single();rotations=[45])
    @test_throws ArgumentError Slot("",(0u"mm",0u"mm"))
    @test_throws ArgumentError Stack(0)
    @test_throws ArgumentError Stack(3;ends=(:middle,))
    @test_throws ArgumentError CellGrid(0,1,9u"mm")
    @test Slot("x",(0u"mm",0u"mm");rotations=[180,0,0]).rotations == [0,180]
    @test Slot("x",(0u"mm",0u"mm")).rotations == [0]      # default: no rotation
end

@testset "SlotData" begin
    slots(text) = (f = toml_fields(text); checked(f -> read_slots(f,"slots"),f))
    s = slots("""
        [[slots]]
        name = 'pocket'
        x = '63.88 mm'
        y = '42.74 mm'
        accepts = ['G2SBSPlate']
        rotations = [0, 180]
        [slots.envelope]
        kind = 'box'
        length = '128 mm'
        width = '86 mm'
        height = '20 mm'
        [[slots]]
        name = 'block'
        x = '50 mm'
        y = '40 mm'
        form = 'cell_grid'
        rows = 8
        cols = 4
        pitch_x = '9 mm'
        pitch_y = '9 mm'
        accepts = ['G2PCRLabware']
        [[slots]]
        name = 'magazine'
        x = '0 mm'
        y = '0 mm'
        form = 'stack'
        capacity = 12
        ends = ['top']
        [[slots]]
        builder = 'grid'
        origin_x = '14.38 mm'
        origin_y = '11.24 mm'
        pitch_x = '9 mm'
        pitch_y = '9 mm'
        rows = 8
        cols = 12
        fused = true
        [[slots]]
        builder = 'ring'
        centre_x = '100 mm'
        centre_y = '100 mm'
        radius = '40 mm'
        count = 6
        start_angle = 90
        accepts = ['G2Tube']
        [[slots]]
        builder = 'pile'
        name = 'pile2'
        x = '0 mm'
        y = '0 mm'
        capacity = 5
        """)
    @test length(s) == 3 + 96 + 6 + 1
    @test s[1].accepts == ["G2SBSPlate"] && s[1].rotations == [0,180] && s[1].envelope == Box(128u"mm",86u"mm",20u"mm")
    @test s[2].form == CellGrid(8,4,9u"mm") && s[3].form == Stack(12,[:top])
    @test s[4].name == "A1" && s[99].name == "H12" && s[4].fused
    @test s[100].name == "1" && s[100].accepts == ["G2Tube"] && s[end].form == Stack(5,[:top,:bottom])
    @test ismissing(read_slots(toml_fields("x = 1"),"slots"))
    slot1(extra) = "[[slots]]\nname='a'\nx='0 mm'\ny='0 mm'\n"*extra
    @test contains(load_error(() -> slots(slot1("accepts=['Nonesuch']"))),"[slots[1]]","accepts","Nonesuch")
    @test contains(load_error(() -> slots(slot1("form='ring'"))),"form","unknown slot form")
    @test contains(load_error(() -> slots(slot1("rotations=[45]"))),"rotations","multiples of 90")
    @test contains(load_error(() -> slots(slot1("fused=1"))),"fused","true or false")
    @test contains(load_error(() -> slots(slot1("fused=true\naccepts=['G2Tube']"))),"[slots[1]]","fused")
    @test contains(load_error(() -> slots(slot1("form='cell_grid'\nrows=2"))),"cols","required")
    @test contains(load_error(() -> slots(slot1("form='cell_grid'\nrows=0\ncols=1\npitch_x='9 mm'\npitch_y='9 mm'"))),"at least one row")
    @test contains(load_error(() -> slots(slot1("colour='red'"))),"colour","unknown field")
    @test contains(load_error(() -> slots(slot1("[slots.envelope]\nkind='box'\nlength='1 mm'\nwidth='1 mm'"))),"[slots[1].envelope]","height")
    @test contains(load_error(() -> slots("[[slots]]\nbuilder='spiral'")),"builder","unknown slot builder")
    @test contains(load_error(() -> slots(slot1("")*slot1(""))),"slots","duplicate slot name")
    @test contains(load_error(() -> slots("[[slots]]\nname='a'\ny='0 mm'")),"x","together")
end

# Worked examples. Heights are mm along z; shapes are centred, with x along columns and y along rows.
tube(d,h) = Cylinder(d*u"mm",h*u"mm")
sbs(h;rounded=true) = RoundedBox(127.76u"mm",85.48u"mm",h*u"mm";corner_radius=3u"mm")
pocket = Slot("pocket",(63.88u"mm",42.74u"mm");envelope=Box(128u"mm",86u"mm",20u"mm"),accepts=["G2SBSPlate"])
plate = Occupant(shape=sbs(14.35),interfaces=["G2SBSPlate"],rows=8,cols=12,pitch=9u"mm")

@testset "ProFlexBlock" begin
    # 32 cells (8 rows × 4 columns): tube 1/32, strip of eight 1/4, wafer 8 × 4 the whole block
    block = cell_grid("block",(0u"mm",0u"mm"),(8,4),9u"mm";envelope=Box(40u"mm",74u"mm",40u"mm"),accepts=["G2PCRLabware"])
    ptube = Occupant(shape=tube(6.5,20),interfaces=["G2PCRLabware"])
    strip = Occupant(shape=Box(9u"mm",72u"mm",20u"mm"),interfaces=["G2PCRLabware"],rows=8,cols=1,pitch=9u"mm")
    wafer = Occupant(shape=Box(36u"mm",72u"mm",20u"mm"),interfaces=["G2PCRLabware"],rows=8,cols=4,pitch=9u"mm")
    @test cell_count(block) == 32
    f = fit(block,ptube,Placement(anchor=(3,2)))
    @test f.allowed && f.holds && f.clears === true && f.pitch === true && f.cells == [(3,2)] && isempty(f.reasons)
    @test CHESSCore.occupancy(block,Set(f.cells)) == 1//32
    f = fit(block,strip,Placement(anchor=(1,3)))
    @test f.allowed && f.cells == [(i,3) for i in 1:8]
    @test CHESSCore.occupancy(block,Set(f.cells)) == 1//4
    f = fit(block,wafer)
    @test f.allowed && length(f.cells) == 32 && CHESSCore.occupancy(block,Set(f.cells)) == 1//1
    # four strips fill the block; a fifth thing finds no free cell
    taken = Set{Tuple{Int,Int}}()
    for col in 1:4
        f = fit(block,strip,Placement(anchor=(1,col));occupied=taken)
        @test f.allowed
        union!(taken,f.cells)
    end
    @test length(taken) == 32
    f = fit(block,ptube,Placement(anchor=(4,4));occupied=taken)
    @test !f.allowed && contains(join(f.reasons),"already occupied")
    # a wafer does not fit beside a strip, or hanging off the edge
    f = fit(block,wafer;occupied=Set((i,1) for i in 1:8))
    @test !f.allowed && contains(join(f.reasons),"already occupied")
    f = fit(block,wafer,Placement(anchor=(1,2)))
    @test !f.allowed && contains(join(f.reasons),"outside")
    f = fit(block,strip,Placement(anchor=(2,1)))
    @test !f.allowed && contains(join(f.reasons),"outside")
    # without allowed rotations a strip cannot lie across the block
    f = fit(block,strip,Placement(anchor=(1,4),rotation=90))
    @test !f.allowed && contains(join(f.reasons),"rotation 90")
    # holding is declared: a plate shape that presents another interface is refused
    f = fit(block,plate)
    @test !f.holds && !f.allowed
end

@testset "SimpliAmpBlock" begin
    block = cell_grid("block",(0u"mm",0u"mm"),(8,12),9u"mm";envelope=Box(110u"mm",74u"mm",40u"mm"),accepts=["G2PCRLabware","G2SBSPlate"],rotations=[0,90])
    t = Occupant(shape=tube(6.5,20),interfaces=["G2PCRLabware"])
    strip = Occupant(shape=Box(9u"mm",72u"mm",20u"mm"),interfaces=["G2PCRLabware"],rows=8,cols=1,pitch=9u"mm")
    wafer = Occupant(shape=Box(36u"mm",72u"mm",20u"mm"),interfaces=["G2PCRLabware"],rows=8,cols=4,pitch=9u"mm")
    pcrplate = Occupant(shape=Box(108u"mm",72u"mm",20u"mm"),interfaces=["G2PCRLabware"],rows=8,cols=12,pitch=9u"mm")
    @test cell_count(block) == 96
    occ(o,anchor=(1,1)) = CHESSCore.occupancy(block,Set(fit(block,o,Placement(anchor=anchor)).cells))
    @test occ(t) == 1//96 && occ(strip) == 1//12 && occ(wafer) == 1//3 && occ(pcrplate) == 1//1
    @test fit(block,wafer,Placement(anchor=(1,9))).allowed          # last four columns
    @test !fit(block,wafer,Placement(anchor=(1,10))).allowed        # hangs off the edge
    # a strip turned a quarter turn lies along a row; its A1 is then at the right-hand end
    f = fit(block,strip,Placement(anchor=(2,8),rotation=90))
    @test f.allowed && sort(f.cells) == [(2,c) for c in 1:8] && f.cells[1] == (2,8)
    @test !fit(block,strip,Placement(anchor=(1,1),rotation=90)).allowed
    @test fit(block,strip,Placement(anchor=(8,8),rotation=270)).allowed == false   # allowed rotations are 0 and 90
    r180 = Slot("b",(0u"mm",0u"mm"),CellGrid(8,12,9u"mm");accepts=["G2PCRLabware"],rotations=[0,90,180,270])
    @test cells_covered(r180,strip,Placement(anchor=(8,5),rotation=180)) == [(9-i,5) for i in 1:8]
    @test sort(cells_covered(r180,strip,Placement(anchor=(1,1),rotation=270))) == [(1,c) for c in 1:8]   # A1 at the left of a row
    @test cells_covered(r180,strip,Placement(anchor=(1,1),rotation=270))[1] == (1,1)
    # an SBS plate presented to a PCR block clears only where its geometry does: the block holds it by declaration
    # but a 127 mm long plate does not fit the 12 cells
    f = fit(block,Occupant(shape=sbs(14.35),interfaces=["G2SBSPlate"],rows=8,cols=12,pitch=9u"mm"))
    @test f.holds && f.clears === false && !f.allowed
    # pitch mismatch is a rejection, a missing pitch is unknown and the declared rule decides
    fine = Occupant(shape=Box(4.5u"mm",36u"mm",20u"mm"),interfaces=["G2PCRLabware"],rows=8,cols=1,pitch=4.5u"mm")
    @test pitch_matches(block,fine) === false
    f = fit(block,fine)
    @test !f.allowed && contains(join(f.reasons),"pitch")
    unknown_pitch = Occupant(shape=Box(9u"mm",72u"mm",20u"mm"),interfaces=["G2PCRLabware"],rows=8,cols=1)
    @test_logs (:warn,r"well pitch") @test ismissing(pitch_matches(block,unknown_pitch))
    f = @test_logs (:warn,r"well pitch") fit(block,unknown_pitch)
    @test f.allowed && ismissing(f.pitch)
    @test pitch_matches(block,t) === true                           # one cell has no pitch to match
    # the cell is the occupant's room: a tube wider than the pitch does not clear
    wide = Occupant(shape=tube(10.8,20),interfaces=["G2PCRLabware"])
    f = fit(block,wide)
    @test f.clears === false && !f.allowed
    # occupancy over the whole labware
    @test CHESSCore.occupancy([block],Dict("block" => Set((1,c) for c in 1:12))) == 1//8
    @test CHESSCore.occupancy([block],Dict()) == 0//1
    @test_throws ArgumentError cells_covered(pocket,t,Placement())
end

@testset "TempestStack" begin
    stacker = pile("stacker",(0u"mm",0u"mm"),12;ends=(:top,),envelope=Box(130u"mm",90u"mm",20u"mm"),accepts=["G2SBSPlate"])
    both = pile("stacker2",(0u"mm",0u"mm"),12;envelope=Box(130u"mm",90u"mm",20u"mm"),accepts=["G2SBSPlate"])
    @test fit(stacker,plate,Placement(stack_end=:top);count=0).allowed
    @test fit(stacker,plate,Placement(stack_end=:top);count=11).allowed
    f = fit(stacker,plate,Placement(stack_end=:top);count=12)
    @test !f.allowed && contains(join(f.reasons),"full")
    f = fit(stacker,plate,Placement(stack_end=:bottom))
    @test !f.allowed && contains(join(f.reasons),"top only")
    @test fit(both,plate,Placement(stack_end=:bottom)).allowed
    @test_throws ArgumentError Placement(stack_end=:middle)         # no placement into the middle
    @test CHESSCore.occupancy(stacker,5) == 5//12 && CHESSCore.occupancy(stacker,1) == 1//12
    pile_ = stack_in(both,String[],"p1",:top)
    pile_ = stack_in(both,pile_,"p2",:top)
    pile_ = stack_in(both,pile_,"p0",:bottom)
    @test pile_ == ["p0","p1","p2"]
    item, rest = stack_out(both,pile_,:top)
    @test item == "p2" && rest == ["p0","p1"]
    item, rest = stack_out(both,rest,:bottom)
    @test item == "p0" && rest == ["p1"]
    @test_throws ArgumentError stack_out(both,String[],:top)
    @test_throws ArgumentError stack_in(both,fill("x",12),"y",:top)
    @test_throws ArgumentError stack_in(stacker,String[],"y",:bottom)
    @test_throws ArgumentError stack_in(pocket,String[],"y",:top)
    # a stack of plates replays to the same order whichever way the movements are applied
    order = foldl((o,(it,e)) -> stack_in(both,o,it,e),[("a",:top),("b",:top),("c",:bottom)];init=String[])
    @test order == ["c","a","b"]
end

@testset "ClearanceAndHolding" begin
    # deep well plate against a low-clearance slot: holds by declaration, fails on height
    deep = Occupant(shape=sbs(44),interfaces=["G2SBSPlate"],rows=8,cols=12,pitch=9u"mm")
    @test fit(pocket,plate).allowed
    f = fit(pocket,deep)
    @test f.holds && f.clears === false && !f.allowed && contains(join(f.reasons),"clear")
    @test fit(Slot("tall",(0u"mm",0u"mm");envelope=Box(128u"mm",86u"mm",50u"mm"),accepts=["G2SBSPlate"]),deep).allowed
    # microcentrifuge tube against an SBS well slot: geometry fits, nothing declares it held
    well = Slot("D4",(0u"mm",0u"mm");envelope=Cylinder(16u"mm",40u"mm"),accepts=["G2WellPlug"])
    micro = Occupant(shape=Composite([Cylinder(10.8u"mm",30u"mm") => (0u"mm",0u"mm",8u"mm"),Frustum(2u"mm",10.8u"mm",8u"mm") => (0u"mm",0u"mm",0u"mm")]),
        interfaces=["G2Tube"])
    @test clears(well,micro) === true
    f = fit(well,micro)
    @test !f.holds && f.clears === true && !f.allowed && contains(join(f.reasons),"accepts G2WellPlug")
    @test !holds(well,micro) && holds(pocket,plate)
    # a narrow well fails the geometry as well
    @test clears(Slot("narrow",(0u"mm",0u"mm");envelope=Cylinder(6u"mm",40u"mm")),micro) === false
    # a rectangular occupant in a round bore needs its diagonal inside
    @test clears(Slot("bore",(0u"mm",0u"mm");envelope=Cylinder(15u"mm",40u"mm")),Occupant(shape=Box(10u"mm",10u"mm",10u"mm"))) === true
    @test clears(Slot("bore",(0u"mm",0u"mm");envelope=Cylinder(13u"mm",40u"mm")),Occupant(shape=Box(10u"mm",10u"mm",10u"mm"))) === false
    # a round occupant in a rectangular pocket needs its diameter inside the shorter side
    @test clears(Slot("p",(0u"mm",0u"mm");envelope=Box(20u"mm",12u"mm",40u"mm")),Occupant(shape=tube(11,10))) === true
    @test clears(Slot("p",(0u"mm",0u"mm");envelope=Box(20u"mm",10u"mm",40u"mm")),Occupant(shape=tube(11,10))) === false
    # a fused slot takes no occupant
    fused = Slot("A1",(0u"mm",0u"mm");fused=true,envelope=Cylinder(6.5u"mm",10u"mm"))
    f = fit(fused,Occupant(shape=tube(3,5)))
    @test !f.allowed && contains(join(f.reasons),"fused")
    @test_throws CHESSCore.UnknownEntryError Occupant(interfaces=["NoSuchInterface"])
    @test_throws ArgumentError Occupant(rows=0)
end

@testset "RotationOfSBSProduct" begin
    # an SBS plate turned a quarter turn does not fit an SBS pocket; the default of no rotations refuses it first
    f = fit(pocket,plate,Placement(rotation=90))
    @test !f.allowed && contains(join(f.reasons),"rotation 90")
    @test f.clears === false                                         # and the rotated outline does not clear either
    turnable = Slot("pocket",(0u"mm",0u"mm");envelope=Box(128u"mm",86u"mm",20u"mm"),accepts=["G2SBSPlate"],rotations=[0,90,180])
    f = fit(turnable,plate,Placement(rotation=90))
    @test f.holds && f.clears === false && !f.allowed && !isempty(f.reasons)
    f = fit(turnable,plate,Placement(rotation=180))
    @test f.allowed && f.clears === true
    # a square envelope accepts the turned plate
    square = Slot("sq",(0u"mm",0u"mm");envelope=Box(130u"mm",130u"mm",20u"mm"),accepts=["G2SBSPlate"],rotations=[0,90])
    @test fit(square,plate,Placement(rotation=90)).allowed
    @test_throws ArgumentError Placement(rotation=45)
    @test Placement(rotation=-90).rotation == 270
end

@testset "UnknownGeometry" begin
    noshape = Occupant(interfaces=["G2SBSPlate"])
    f = @test_logs (:warn,r"no shape") fit(pocket,noshape)
    @test f.allowed && f.holds && ismissing(f.clears)               # declared rule decides
    f = @test_logs (:warn,r"no shape") fit(pocket,Occupant(interfaces=["G2Tube"]))
    @test !f.allowed && !f.holds && ismissing(f.clears)
    noenv = Slot("open",(0u"mm",0u"mm");accepts=["G2SBSPlate"])
    f = @test_logs (:warn,r"no envelope") fit(noenv,plate)
    @test f.allowed && ismissing(f.clears)
    # a known failure wins over unknown geometry elsewhere
    cg = cell_grid("g",(0u"mm",0u"mm"),(2,2),9u"mm";accepts=["G2PCRLabware"])
    wide = Occupant(shape=tube(12,10),interfaces=["G2PCRLabware"])
    f = @test_logs (:warn,r"no envelope") fit(cg,wide)
    @test f.clears === false && !f.allowed
end

@testset "UnknownCentresAndPitches" begin
    # an unknown centre or pitch is omitted in data and read as missing
    slots(text) = (f = toml_fields(text); checked(f -> read_slots(f,"slots"),f))
    s = slots("""
        [[slots]]
        name = 'pocket'
        accepts = ['G2SBSPlate']
        [[slots]]
        name = 'block'
        form = 'cell_grid'
        rows = 8
        cols = 12
        x = '50 mm'
        y = '40 mm'
        accepts = ['G2PCRLabware']
        [[slots]]
        builder = 'grid'
        origin_x = '10 mm'
        origin_y = '20 mm'
        rows = 2
        cols = 2
        fused = true
        [[slots]]
        builder = 'ring'
        count = 3
        fused = true
        [[slots]]
        builder = 'pile'
        name = 'magazine'
        capacity = 4
        """)
    @test ismissing(s[1].centre) && ismissing(slot_centre(s[1]))
    @test s[2].centre == (50.0,40.0) && ismissing(s[2].form.pitch_x) && ismissing(s[2].form.pitch_y)
    @test ismissing(cell_centre(s[2],1,1))
    # a grid with an origin and no pitch knows only the origin slot
    @test [ismissing(x.centre) for x in s[3:6]] == [false,true,true,true]
    @test s[3].centre == (10.0,20.0)
    @test all(x -> ismissing(x.centre),s[7:9]) && ismissing(s[10].centre)
    # one of a pair is an error
    f = toml_fields("""
        [[slots]]
        name = 'p'
        x = '1 mm'
        """)
    @test_throws CHESSCore.RegistryLoadError checked(f -> read_slots(f,"slots"),f)
    # known values are unchanged
    k = grid((14.38u"mm",11.24u"mm"),9u"mm",(2,2))
    @test all(isapprox.(k[4].centre,(23.38,20.24)))
    # an unknown cell pitch: the pitch match and the cell clearance are unknown, the declared rule decides
    block = Slot("b",(0u"mm",0u"mm"),CellGrid(8,12,missing);accepts=["G2PCRLabware"])
    strip = Occupant(shape=Box(9u"mm",72u"mm",20u"mm"),interfaces=["G2PCRLabware"],rows=8,cols=1,pitch=9u"mm")
    @test_logs (:warn,r"cell pitch") @test ismissing(pitch_matches(block,strip))
    f = @test_logs (:warn,r"cell pitch") match_mode=:any fit(block,strip)
    @test f.allowed && ismissing(f.pitch) && ismissing(f.clears)
    # one cell needs no pitch to match, but its clearance in the cell is still unknown
    t = Occupant(shape=Cylinder(10.8u"mm",20u"mm"),interfaces=["G2PCRLabware"])
    @test pitch_matches(block,t) === true
    f = @test_logs (:warn,r"cell pitch") match_mode=:any fit(block,t)
    @test f.allowed && ismissing(f.clears)
    # the occupant's own grid with unknown centres is one cell
    unknown_wells = CHESSCore.LabwareProduct("g2_unknown_wells","v","1","unknown wells",missing,missing,Box(10u"mm",10u"mm",10u"mm"),
        [Slot("A1",missing;fused=true),Slot("A2",missing;fused=true)],missing,String[],Dict{String,CHESSCore.PartMaterial}(),missing,(;),(;))
    o = Occupant(unknown_wells)
    @test (o.rows,o.cols) == (1,1)
    @test CHESSCore.shape(unknown_wells) == (1,2)
    # the warnings can be turned off for a block
    @test_logs min_level=Base.CoreLogging.Debug CHESSCore.without_geometry_warnings(() -> pitch_matches(block,strip))
end

end # Geometry
