import PourfectoCore: deck, slots, settings, can_aspirate, can_dispense, LiquidHandling, PistonGroup, ChannelBank, PourfectoSettings, PourfectoDeck, PlateNames, DeckPositionSpec, Reserved, reserved, waste_location,
    slot_well, deck_position, plate_name, register_lab_configurations!, apply_preferences!, rotated_shape

lh_fields(text) = CHESSCore.Fields("head.toml",CHESSCore.TOML.parse(text))

const lh_text = """
model = "Cobra"
routing = "identity"
[[pistons]]
count = 4
actuator = "continuous"
repeater = "multi"
aspirate_min = "25 µL"
aspirate_max = "800 µL"
dispense_min = "0.3 µL"
dispense_max = "800 µL"
dead_pad = 1.125
[aspirate]
shape = [4]
capacity = "1000 µL"
connects = "identity"
"""

# an instrument model defined after PourfectoCore loaded, as an external library or script defines one
struct LibraryExternalInstrument <: PourfectoCore.InstrumentModel end

@testset "Library: liquid handling facet" begin
    lh = CHESSCore.parse_facet(LiquidHandling,lh_fields(lh_text))
    @test lh.model == "Cobra"
    @test lh.pistons == [PistonGroup(4,:continuous,:multi,(25.0u"µL",800.0u"µL"),(0.3u"µL",800.0u"µL"),1.125)]
    @test lh.aspirate == ChannelBank([4],1000.0u"µL",:identity)
    @test ismissing(lh.dispense)
    @test lh.routing == :identity
    @test_nowarn CHESSCore.validate(lh)

    @testset "a separate dispense bank" begin
        text = lh_text * "[dispense]\nshape = [8]\ncapacity = \"100 µL\"\nconnects = \"identity\"\n"
        text = replace(text,"routing = \"identity\"" => "routing = \"all\"",
                       "count = 4" => "count = 8","shape = [4]" => "shape = [1]","connects = \"identity\"\n" => "connects = \"all\"\n";count=1)
        d = CHESSCore.parse_facet(LiquidHandling,lh_fields(text))
        @test d.dispense isa ChannelBank
        @test length(d.dispense) == 8
        @test d.routing == :all
    end

    @testset "errors name the field" begin
        bad(text) = CHESSCore.parse_facet(LiquidHandling,lh_fields(text))
        @test_throws Exception bad(replace(lh_text,"actuator = \"continuous\"" => "actuator = \"magic\""))
        @test_throws Exception bad(replace(lh_text,"aspirate_min = \"25 µL\"\n" => ""))
        @test_throws Exception bad(replace(lh_text,"shape = [4]" => "shape = [0]"))
        @test_throws Exception bad(replace(lh_text,"shape = [4]" => "shape = [1,2,3]"))
        @test_throws Exception bad(replace(lh_text,"capacity = \"1000 µL\"" => "capacity = \"1000 mg\""))
        @test_throws Exception bad(replace(lh_text,"dead_pad = 1.125" => "dead_pad = \"x\""))
        @test_throws Exception bad(replace(lh_text,"connects = \"identity\"" => "connects = \"some\""))
    end

    @testset "validation" begin
        ok = CHESSCore.parse_facet(LiquidHandling,lh_fields(lh_text))
        @test_throws ArgumentError CHESSCore.validate(LiquidHandling("NoSuchModel",ok.pistons,ok.aspirate,missing,:identity))
        @test_throws ArgumentError CHESSCore.validate(LiquidHandling("Cobra",PistonGroup[],ok.aspirate,missing,:identity))
        # one-to-one channels need as many pistons as channels
        @test_throws ArgumentError CHESSCore.validate(LiquidHandling("Cobra",ok.pistons,ChannelBank([3],1000u"µL",:identity),missing,:identity))
        # identity routing needs equal aspirate and dispense channel counts
        @test_throws ArgumentError CHESSCore.validate(LiquidHandling("Cobra",ok.pistons,ok.aspirate,ChannelBank([2],1000u"µL",:all),:identity))
    end

    @testset "instrument models defined by other packages" begin
        @test PourfectoCore.is_instrument_model("Cobra")
        @test PourfectoCore.is_instrument_model("LibraryExternalInstrument")
        @test !PourfectoCore.is_instrument_model("NoSuchModel")
        ok = CHESSCore.parse_facet(LiquidHandling,lh_fields(lh_text))
        external = LiquidHandling("LibraryExternalInstrument",ok.pistons,ok.aspirate,missing,:identity)
        @test_nowarn CHESSCore.validate(external)
        err = try CHESSCore.validate(LiquidHandling("NoSuchModel",ok.pistons,ok.aspirate,missing,:identity)); nothing catch e; e end
        @test err isa ArgumentError && occursin("LibraryExternalInstrument",err.msg)
    end

    @testset "rotated shapes" begin
        @test rotated_shape([8,1],0) == [8,1]
        @test rotated_shape([8,1],90) == [1,8]
        @test rotated_shape([8,1],180) == [8,1]
        @test rotated_shape([8,1],270) == [1,8]
        @test rotated_shape([4],90) == [4]
    end

    @testset "head facets of the public library" begin
        # the liquid handlers have the facet; other heads (probes, controllers, grippers) do not
        heads = filter(h -> CHESSCore.facet(h,:liquid_handling) isa LiquidHandling,CHESSCore.entries(CHESSCore.HeadProduct))
        @test length(heads) == 18
        @test_throws ArgumentError PourfectoCore.Head(CHESSCore.lookup_entry(CHESSCore.HeadProduct,"ph_probe"))
    end
end

@testset "Library: head from a product" begin
    p = CHESSCore.lookup_entry(CHESSCore.HeadProduct,"p1000_8")
    vertical, horizontal = PourfectoCore.Head(p,0), PourfectoCore.Head(p,90)
    @test size(aspirate_channels(vertical)) == (8,1)
    @test size(aspirate_channels(horizontal)) == (1,8)
    @test CHESSCore.product(vertical) === p
    # the old definitions aliased the p100 and p1000 pistons and gave p200, p20 and p2 the p1000 head
    @test pistons(head(configurations["p1000_8_vertical_default"]))[1].asp == (200u"µL",1000u"µL")
    @test pistons(head(configurations["p100_8_vertical_default"]))[1].asp == (10u"µL",100u"µL")
    @test pistons(head(configurations["p10_8_vertical_default"]))[1].asp == (1u"µL",10u"µL")
    @test pistons(head(configurations["p200_default"]))[1].asp == (20u"µL",200u"µL")
    @test pistons(head(configurations["p20_default"]))[1].asp == (2u"µL",20u"µL")
    @test pistons(head(configurations["p2_default"]))[1].asp == (0.1u"µL",2u"µL")
    @test aspirate_channels(head(configurations["p20_default"]))[1].capacity == 25u"µL"

    cobra = head(configurations["cobra_default"])
    @test length(pistons(cobra)) == 4
    @test pistons(cobra)[1].deadPad == 1.125
    @test pistons(cobra)[1].disp[1] == 0.3u"µL"
    @test Matrix{Bool}(aspirate_mask(cobra)) == [i == j for i in 1:4, j in 1:4]

    tempest = head(configurations["tempest_default"])
    @test size(aspirate_channels(tempest)) == (1,)
    @test size(dispense_channels(tempest)) == (8,)
    @test size(PourfectoCore.channel_routing(tempest)) == (1,8)

    # the mount rotation of the configuration decides the orientation
    for k in ("eight_channel","p1000_8","p100_8","p10_8")
        @test size(aspirate_channels(head(configurations[k*"_vertical_default"]))) == (8,1)
        @test size(aspirate_channels(head(configurations[k*"_horizontal_default"]))) == (1,8)
        @test CHESSCore.product(head(configurations[k*"_vertical_default"])) === CHESSCore.product(head(configurations[k*"_horizontal_default"]))
    end
end

@testset "Library: decks of the default configurations" begin
    names(c) = [d.name for d in vec(deck(c))]
    nim = configurations["nimbus_default"]
    @test size(deck(nim)) == (2,4)
    @test deck(nim)[1,4] isa EmptyPosition
    @test deck(nim)[1,1].name == "Cos_96_DW_2mL_0001"
    @test Set([:DeepWP96,:WP96,:DeepReservoir,:DeepWellColumn,:DeepWellRow]) ⊆ deck(nim)[1,1].labware
    @test all(d -> d.labware == Set([:Conical50]) && slot_grid(d) == (2,3),[deck(nim)[i,j] for (i,j) in ((1,2),(1,3),(2,1),(2,2),(2,3),(2,4)) if !(deck(nim)[i,j] isa EmptyPosition)])
    @test size(deck(configurations["nimbus_four_channel_default"])) == (2,4)
    @test nim.instrument === CHESSCore.lookup_product("Nimbus")

    @test names(configurations["cobra_default"]) == ["Cobra Source Position","Cobra Destination Position"]
    @test Set([:WP96,:DeepWP96,:WP384]) ⊆ deck(configurations["cobra_default"])[1].labware
    @test can_aspirate(deck(configurations["cobra_default"])[1]) && !can_dispense(deck(configurations["cobra_default"])[1])
    @test names(configurations["plate_master_default"]) == ["Position A1","Position B1","Position A2","Position B2"]
    @test size(deck(configurations["plate_master_default"])) == (2,2)

    mantis = deck(configurations["mantis_default"])
    @test size(mantis) == (1,3)
    @test (mantis[1].name,slot_grid(mantis[1])) == ("High Volume Position",(1,4))
    @test (mantis[3].name,slot_grid(mantis[3])) == ("LC3",(1,24))
    @test Set([:WP96,:WP384,:brPCR96]) ⊆ mantis[2].labware
    # sources: the holder takes 50 mL conicals and bottles, the LC3 grid 15 mL conicals and the tip reservoir
    @test mantis[1].labware == Set([:Conical50,:Bottle1L,:Bottle250mL,:Bottle500mL,:FilterBottle1L])
    @test mantis[3].labware == Set([:Conical15,:TipReservoir])

    tempest = deck(configurations["tempest_default"])
    @test size(tempest) == (2,1)
    @test slot_grid(tempest[1]) == (1,6)
    @test tempest[1].labware == Set([:Conical50,:Bottle1L,:Bottle250mL,:Bottle500mL,:FilterBottle1L])
    @test Set([:WP96,:WP384]) ⊆ tempest[2].labware

    eight = deck(configurations["p1000_8_vertical_default"])
    @test size(eight) == (1,1)
    @test slot_grid(only(eight)) == (2,1)
    @test :WP96 in only(eight).labware

    # hand pipettes sit on an unconstrained bench and have no instrument product
    for k in ("single_channel_default","p1000_default","p200_default","p20_default","p2_default")
        @test only(deck(configurations[k])) isa UnconstrainedPosition
        @test isnothing(configurations[k].instrument)
    end

    # every constrained deck position admits some labware
    for (k,c) in configurations
        for d in vec(deck(c))
            d isa ConstrainedPosition || continue
            @test !isempty(d.labware)
        end
    end
end

@testset "Library: reserved fixtures" begin
    for (k,wname) in (("nimbus_default","NimbusWasteConical"),("nimbus_four_channel_default","NimbusFourChannelWasteConical"))
        c = configurations[k]
        r = only(reserved(c))
        @test CHESSCore.name(r.labware) == wname
        @test r.waste
        @test r.position.name == "TubeRack50ML_WellNames_0006"
        @test r.slot == 5
        @test slot_well(r.position,r.slot) == "A3"
        @test waste_location(c) == ("TubeRack50ML_WellNames_0006","A3")
        @test deck_position(c,"TubeRack50ML_WellNames_0006") === r.position
    end
    @test_throws ArgumentError deck_position(configurations["nimbus_default"],"no such position")
    @test isempty(reserved(configurations["cobra_default"]))
    @test isnothing(waste_location(configurations["cobra_default"]))

    @testset "slotting treats the fixtures as occupied" begin
        c = configurations["nimbus_default"]
        waste = only(reserved(c)).labware
        many = Labware[build_location(loc"Conical50","lib_src_$i") for i in 1:36]
        s = slotting_greedy(many,c)
        @test s[waste] == (only(reserved(c)).position,5)
        placed = filter(l -> haskey(s,l),many)
        @test length(placed) == 35
        @test all(l -> s[l] != s[waste],placed)
        # the fixture is placed even when nothing else is
        @test haskey(slotting_greedy(Labware[],c),waste)
        # a configuration without fixtures places only what it is given
        src = build_location(loc"WP96","lib_plain")
        @test collect(keys(slotting_greedy(Labware[src],configurations["single_channel_default"]))) == [src]
    end

    @testset "the JSON round trip keeps the fixtures and the head product" begin
        c = configurations["nimbus_default"]
        c2 = PourfectoCore.json_to_config(PourfectoCore.config_to_json(c))
        r, r2 = only(reserved(c)), only(reserved(c2))
        @test CHESSCore.name(r2.labware) == CHESSCore.name(r.labware)
        @test (r2.position.name,r2.slot,r2.waste) == (r.position.name,r.slot,r.waste)
        @test waste_location(c2) == waste_location(c)
        @test CHESSCore.name(CHESSCore.product(head(c2))) == "nimbus_single_channel"
    end
end

@testset "Library: deck, settings and plate name entries" begin
    @test CHESSCore.registry_name(PourfectoSettings) == :pourfecto_settings
    @test length(CHESSCore.entries(PourfectoSettings)) == 19   # the default run settings of PourfectoLibrary
    @test Set(s.name for s in CHESSCore.entries(PourfectoSettings)) ⊆ Set(keys(configurations))

    cobra = CHESSCore.lookup_entry(PourfectoSettings,"cobra_default")
    @test cobra.deck.configuration.name == "cobra_default"
    @test cobra.settings["AspPad"] == 1.125
    @test cobra.settings["maxShot"] == 40
    @test cobra.plate_names.names["WP96"] == "Placeholder 96 well"
    @test settings(configurations["cobra_default"])["washtime"] == 8000
    @test settings(configurations["nimbus_default"])["max_tip_use"] == 10
    @test settings(configurations["nimbus_four_channel_default"])["n_channels"] == 4

    @testset "plate names" begin
        c = configurations["cobra_default"]
        @test plate_name(c,build_location(loc"DeepWP96","pn_a")) == "Placeholder deep well 96"
        @test plate_name(configurations["mantis_default"],build_location(loc"WP384","pn_b")) == "placeholder_384.pd.txt"
        @test_throws ArgumentError plate_name(c,build_location(loc"brPCR96","pn_c"))
    end

    @testset "deck parsing and validation errors" begin
        parse(text) = CHESSCore.parse_entry(PourfectoDeck,"t",CHESSCore.Fields("t.toml",CHESSCore.TOML.parse(text)))
        base = """
        description = "test entry"
        configuration = "p1000_default"
        [deck]
        size = [1, 1]
        [[position]]
        name = "bench"
        kind = "unconstrained"
        shape = "rectangle"
        cell = [1, 1]
        """
        s = parse(base)
        @test s.deck_size == (1,1)
        @test s.tracked
        @test only(s.positions).kind == :unconstrained
        @test_throws Exception parse(replace(base,"cell = [1, 1]" => "cell = [1]"))
        @test_throws Exception parse(replace(base,"kind = \"unconstrained\"" => "kind = \"constrained\""))   # no slots
        @test_throws Exception parse(replace(base,"configuration = \"p1000_default\"" => "configuration = \"no_such_configuration\""))
        @test_throws Exception parse(replace(base,"[deck]\nsize = [1, 1]" => "[deck]"))
        @test_throws ArgumentError CHESSCore.validate(parse(replace(base,"cell = [1, 1]" => "cell = [2, 1]")))
        @test_throws ArgumentError CHESSCore.validate(parse(replace(base,"size = [1, 1]" => "size = [1, 2]")))
        @test_throws ArgumentError CHESSCore.validate(parse(base * "\n[[reserved]]\nposition = \"elsewhere\"\nslot = 1\nlabware = \"Conical50\"\nname = \"x\"\n"))
    end

    @testset "building a configuration from an entry" begin
        s = CHESSCore.lookup_entry(PourfectoSettings,"mantis_default")
        c = Configuration(s)
        d = s.deck
        @test size(deck(c)) == (1,3)
        @test typeof(c).parameters[1] == PourfectoCore.Mantis
        positions = [DeckPositionSpec("Main",["no_such_slot"],:both,"rectangle",(1,1),missing,:constrained)]
        @test_throws ArgumentError Configuration(PourfectoSettings(s.name,s.description,PourfectoDeck(d.name,d.description,d.configuration,d.tracked,(1,1),positions,PourfectoCore.ReservedSpec[]),s.plate_names,s.settings))
    end
end

@testset "Library: persisted cobra path" begin
    @test apply_preferences!(PourfectoCore.Nimbus,Dict{String,Any}("a" => 1)) == Dict{String,Any}("a" => 1)
    s = apply_preferences!(PourfectoCore.Cobra,Dict{String,Any}("cobra_path" => "default"))
    @test haskey(s,"cobra_path")
end
