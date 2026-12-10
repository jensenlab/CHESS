import PourfectoCore: LabwareEntry, DirectionUse, MaskRule, resolve_rule, labware_entry, labware_entries, entry_rules, mask_rules,
    suggest_labware_entry, suggest_labware_entries, labware_entry_toml

entry_fields(text) = CHESSCore.Fields("entry.toml",CHESSCore.TOML.parse(text))
# like the loader: parse, then reject any field the parser did not read
function parse_entry(text;name="Cobra_WP96")
    fields = entry_fields(text)
    entry = CHESSCore.parse_entry(LabwareEntry,name,fields)
    CHESSCore._check_unused(fields)
    entry
end

const entry_text = """
description = "WP96 on the Cobra"
model = "Cobra"
labware = "WP96"

[aspirate]

[dispense]
v_spacing = 1
v_out = true
height = "2 mm"

[source]
kind = "estimate"
origin = "a test"
"""

head_product(name) = CHESSCore.lookup_entry(CHESSCore.HeadProduct,name)
product(name) = CHESSCore.lookup_entry(CHESSCore.LabwareProduct,name)

@testset "Labware entries" begin
    @testset "the entries of the public library" begin
        all_entries = CHESSCore.entries(LabwareEntry)
        @test CHESSCore.registry_name(LabwareEntry) == :labware_entries
        @test length(all_entries) == 111
        @test all(e -> e.name == "$(e.model)_$(e.labware.name)",all_entries)
        @test all(e -> e.source isa CHESSCore.EstimateSource,all_entries)
        @test Set(e.model for e in all_entries) == Set(["Cobra","EightChannel","Mantis","Nimbus","NimbusFourChannel","PlateMaster","Tempest"])
        cobra = labware_entry("Cobra","Corning3680")
        @test cobra.aspirate == DirectionUse(:sliding_window,(v_spacing = 2,h_spacing = 1,v_out = false,h_out = false),missing)
        @test cobra.dispense.kwargs.v_out
        @test isnothing(labware_entry("Cobra","MatrixBox"))
        @test labware_entry("Mantis","Conical50").aspirate isa DirectionUse
        @test ismissing(labware_entry("Mantis","Conical50").dispense)
        @test labware_entry("EightChannel","DeepReservoir").aspirate.archetype == :blanket
        @test all(e -> e.model == "Nimbus",labware_entries("Nimbus"))
    end

    @testset "reading an entry" begin
        e = parse_entry(entry_text)
        @test e.model == "Cobra"
        @test e.labware === product("WP96")
        @test e.aspirate == DirectionUse(:sliding_window,(v_spacing = 1,h_spacing = 1,v_out = false,h_out = false),missing)
        @test e.dispense.kwargs == (v_spacing = 1,h_spacing = 1,v_out = true,h_out = false)
        @test e.dispense.height == 2.0u"mm"
        @test e.source == CHESSCore.EstimateSource("a test")
        @test_nowarn CHESSCore.validate(e)

        blanket = parse_entry(replace(entry_text,"[aspirate]\n" => "[aspirate]\narchetype = \"blanket\"\n");name="Cobra_WP96")
        @test blanket.aspirate == DirectionUse(:blanket,(;),missing)
        measured = parse_entry(replace(entry_text,"kind = \"estimate\"\norigin = \"a test\"" => "kind = \"measured\"\nby = \"a person\"\ndate = 2026-12-01"))
        @test measured.source isa CHESSCore.MeasuredSource
    end

    @testset "errors" begin
        bad(text) = @test_throws Exception parse_entry(text)
        bad(replace(entry_text,"model = \"Cobra\"" => "model = \"NoSuchModel\""))
        bad(replace(entry_text,"labware = \"WP96\"" => "labware = \"NoSuchLabware\""))
        bad(replace(entry_text,"[source]\nkind = \"estimate\"\norigin = \"a test\"" => ""))   # every entry names a source
        bad(replace(entry_text,"v_spacing = 1" => "v_spacing = 0"))
        bad(replace(entry_text,"v_out = true" => "v_out = \"yes\""))
        bad(replace(entry_text,"[aspirate]\n" => "[aspirate]\narchetype = \"diagonal\"\n"))
        bad(replace(entry_text,"height = \"2 mm\"" => "height = \"2 mL\""))
        bad(replace(entry_text,"height = \"2 mm\"" => "height = \"-2 mm\""))
        bad(replace(entry_text,"v_out = true" => "v_ot = true"))                                      # a misspelt key
        # an entry opts in for at least one direction, and is named for its model and labware
        none = LabwareEntry("Cobra_WP96","x","Cobra",product("WP96"),missing,missing,CHESSCore.EstimateSource("a test"))
        @test_throws ArgumentError CHESSCore.validate(none)
        misnamed = LabwareEntry("Cobra_WP384","x","Cobra",product("WP96"),DirectionUse(:blanket,(;),missing),missing,CHESSCore.EstimateSource("a test"))
        @test_throws ArgumentError CHESSCore.validate(misnamed)
    end

    @testset "an entry opts labware in, geometry never does" begin
        cobra = head(configurations["cobra_default"])
        wp384 = build_location(loc"WP384","entries_384")
        rules = mask_rules(PourfectoCore.Cobra)
        @test !isnothing(resolve_rule(rules,cobra,wp384,:aspirate))
        # the same rules without the entry for WP384: the head still reaches every other well of it, and it is not used
        without = [r for r in rules if !(:WP384 in r.kinds)]
        @test isnothing(resolve_rule(without,cobra,wp384,:aspirate))
        @test isnothing(resolve_rule(without,cobra,wp384,:dispense))
        @test !isnothing(resolve_rule(without,cobra,build_location(loc"WP96","entries_96"),:dispense))
        # a labware with no entry is not operated, whatever its dimensions
        for k in ("Reservoir100mL","Reservoir25mL","CultureTube10mL")
            l = build_location(CHESSCore.lookup_product(k),"entries_$k")
            @test !can_operate(cobra,l)
        end
        # a deck position admits only labware that an entry opts in
        for d in vec(deck(configurations["cobra_default"]))
            @test d.labware ⊆ Set(Symbol(e.labware.name) for e in labware_entries("Cobra"))
        end
    end

    @testset "hand-held pipettes use any labware" begin
        for k in ("p200_default","single_channel_default")
            @test can_operate(head(configurations[k]),build_location(loc"Reservoir100mL","entries_reservoir"))
        end
    end

    @testset "suggestions from head and well pitch" begin
        cobra = head_product("cobra_head")
        s = suggest_labware_entry(cobra,product("WP384"))
        @test s isa LabwareEntry
        @test (s.name,s.model) == ("Cobra_WP384","Cobra")
        @test s.aspirate.kwargs == (v_spacing = 2,h_spacing = 1,v_out = false,h_out = false)
        @test s.dispense == s.aspirate
        @test s.source isa CHESSCore.EstimateSource
        @test_nowarn CHESSCore.validate(s)

        # an eight-channel pipette held both ways, a 9 mm pitch on the 4.5 mm pitch of a 384-well plate
        eight = suggest_labware_entry(head_product("p1000_8"),product("Corning3680");rotations=(0,90))
        @test eight.aspirate.kwargs == (v_spacing = 2,h_spacing = 2,v_out = false,h_out = false)
        @test suggest_labware_entry(head_product("p1000_8"),product("Corning3680")).aspirate.kwargs.h_spacing == 1
        @test suggest_labware_entry(head_product("p1000_8"),product("WP96")).aspirate.kwargs.v_spacing == 1

        # a single well has no grid, so geometry proposes nothing; so does a head without a pitch for several channels
        @test isnothing(suggest_labware_entry(cobra,product("DeepReservoir")))
        @test_throws ArgumentError suggest_labware_entry(head_product("ph_probe"),product("WP96"))

        # the suggestion agrees with the entry that was converted from the geometry rule
        converted = labware_entry("PlateMaster","WP384")
        suggested = suggest_labware_entry(head_product("plate_master_head"),product("WP384"))
        @test suggested.aspirate.kwargs == converted.aspirate.kwargs
        @test suggested.dispense.kwargs == converted.dispense.kwargs

        # only labware without an entry is suggested
        for e in suggest_labware_entries(cobra)
            @test isnothing(labware_entry("Cobra",e.labware.name))
        end

        # the text of a suggestion is a data file that reads back as the same entry
        back = parse_entry(labware_entry_toml(s);name=s.name)
        @test back.aspirate == s.aspirate
        @test back.dispense == s.dispense
        @test back.source == s.source
    end
end
