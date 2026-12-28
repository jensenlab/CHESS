using PourfectoCore, CHESSCore, Unitful, JSON, Test
using PourfectoCore.TestUtils

struct NoRulesInstrument <: PourfectoCore.InstrumentModel end

# Small pieces of library.jl, json_interface.jl, mask_utils.jl and test_utils.jl that the larger tests do not reach.
@testset "Small helpers" begin
    @testset "ChannelBank is a value" begin
        a = PourfectoCore.ChannelBank([4],1000.0u"µL",:identity)
        b = PourfectoCore.ChannelBank([4],1000.0u"µL",:identity)
        c = PourfectoCore.ChannelBank([4],1000.0u"µL",:all)
        @test a == b && hash(a) == hash(b)
        @test a != c && hash(a) != hash(c)
        @test length(a) == 4 && length(PourfectoCore.ChannelBank([2,3],1u"µL",:all)) == 6
        @test length(unique([a,b,c])) == 2
    end

    @testset "settings registry name" begin
        @test CHESSCore.registry_name(PourfectoCore.PourfectoSettings) == :pourfecto_settings
    end

    @testset "an invalid precision table names the file and the problem" begin
        fields(text) = CHESSCore.Fields("head.toml",CHESSCore.TOML.parse(text))
        source = """
        [precision.source]
        kind = "estimate"
        origin = "test"
        """
        good = PourfectoCore.read_precision(fields("[precision]\nvolumes_ul = [1.0, 10.0]\ncvs = [0.02, 0.01]\n"*source))
        @test good isa PourfectoCore.Precision && good.volumes == [1.0,10.0]
        @test PourfectoCore.read_precision(fields("")) === missing
        for (tbl,expected) in (("volumes_ul = [10.0, 1.0]\ncvs = [0.02, 0.01]","strictly increasing"),
                               ("volumes_ul = [1.0, 10.0]\ncvs = [0.02, -0.01]","non-negative"),
                               ("volumes_ul = [1.0, 10.0]\ncvs = [0.02]","one CV per volume"))
            err = try PourfectoCore.read_precision(fields("[precision]\n$tbl\n"*source)); nothing catch e e end
            @test err !== nothing
            @test occursin(expected,sprint(showerror,err))
            @test occursin("head.toml",sprint(showerror,err))
        end
        # lists of the wrong kind are rejected by the reader itself
        err = try PourfectoCore.read_precision(fields("[precision]\nvolumes_ul = []\ncvs = []\n"*source)); nothing catch e e end
        @test occursin("non-empty array of numbers",sprint(showerror,err))
    end

    @testset "JSON of labware keys and deck positions" begin
        # dictionary keys that are reagents, strains, attributes or types are written as their string forms
        water = string_to_component("water",Liquid)
        strain = Strain("test_strain")
        key_json(k) = JSON.json(Dict(k=>1))
        @test occursin(component_to_string(water),key_json(water))
        @test occursin("test_strain",key_json(strain))
        @test occursin("Int64",key_json(Int64))
        @test JSON.parse(key_json(water)) isa AbstractDict

        # raising a deck position from its JSON object
        @test PourfectoCore.raise_deckpos(JSON.parse(JSON.json(EmptyPosition("x")))) == EmptyPosition("x")
        free = UnconstrainedPosition("bench",true,false,"rectangle")
        back = PourfectoCore.raise_deckpos(JSON.parse(JSON.json(free)))
        @test back isa UnconstrainedPosition && back.name == "bench" && back.aspirate && !back.dispense
        con = ConstrainedPosition("rack",Set([:Conical50]),(2,3),true,true,"circle")
        back = PourfectoCore.raise_deckpos(JSON.parse(JSON.json(con)))
        @test back.labware == Set([:Conical50]) && back.slots == (2,3)
        obj = JSON.parse(JSON.json(free)); obj[PourfectoCore.TYPEKEY] = "FloatingPosition"
        err = @test_throws ErrorException PourfectoCore.raise_deckpos(obj)
        @test occursin("Unknown DeckPosition __type__: FloatingPosition",err.value.msg)

        # arrays come back as written, and N-d arrays are rebuilt column-major
        @test PourfectoCore.raise_array("text") == "text"
        @test PourfectoCore.raise_array([1,2,3]) == [1.0,2.0,3.0]
        @test PourfectoCore.raise_array([[1,2],[3,4]]) == [1.0 3.0; 2.0 4.0]
    end

    @testset "mask rules" begin
        cfg = PourfectoCore.configurations["p200_default"]
        h = PourfectoCore.head(cfg)
        wp = build_location(loc"WP96","small_wp")
        bad_dir = [PourfectoCore.MaskRule(:all,:sideways,:blanket,(;))]
        # a rule for a direction a head does not have is never the rule that applies, so it leaves the trivial mask
        m_dir = PourfectoCore.build_mask_from_rules(h,wp,bad_dir)
        @test PourfectoCore.asp_positions(m_dir) == (0,0) && !PourfectoCore.asp(m_dir)(1,1,1)
        bad_arch = [PourfectoCore.MaskRule(:all,:aspirate,:spiral,(;))]
        err = @test_throws ErrorException PourfectoCore.build_mask_from_rules(h,wp,bad_arch)
        @test occursin("archetype must be :sliding_window or :blanket, got spiral",err.value.msg)
        # a rule whose kinds exclude the labware leaves the trivial mask
        miss = [PourfectoCore.MaskRule(Set([:Conical50]),:aspirate,:blanket,(;))]
        m = PourfectoCore.build_mask_from_rules(h,wp,miss)
        @test PourfectoCore.asp_positions(m) == (0,0) && !PourfectoCore.asp(m)(1,1,1)

        # an instrument model without a rule table reports none
        @test PourfectoCore.mask_rules(NoRulesInstrument) === nothing
        piston = PourfectoCore.Piston{PourfectoCore.ContinuousActuator,PourfectoCore.SingleRepeater}((1u"µL",2u"µL"),(1u"µL",2u"µL"),1)
        bare = PourfectoCore.Configuration{NoRulesInstrument}(PourfectoCore.Head{NoRulesInstrument}([piston],[PourfectoCore.PipetteChannel(2u"µL")],trues(1,1)),[UnconstrainedPosition("d",true,true,"square")])
        @test PourfectoCore.mask_rules_for(bare) === nothing
        # test_mask_coverage skips such a configuration with a warning and reports success
        @test (@test_logs (:warn,r"no mask_rules_for method defined") test_mask_coverage(bare))
        @test PourfectoCore.mask_rules_for(cfg) isa Vector{PourfectoCore.MaskRule}
    end

    @testset "reference visit counts" begin
        # the expected visits of a head of 1x1 over a 2x3 labware: every well once
        @test TestUtils._reference_visits((1,1),(1,1),(2,3),:sliding_window) == ones(Int,2,3)
        @test TestUtils._reference_visits((1,1),(1,1),(2,3),:blanket) == fill(6,2,3) # a blanket visits every well from each of the 2x3 head positions
        err = @test_throws ErrorException TestUtils._reference_visits((1,1),(1,1),(2,3),:spiral)
        @test occursin("unknown archetype spiral",err.value.msg)
    end
end
