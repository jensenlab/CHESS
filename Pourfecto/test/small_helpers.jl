using Pourfecto, CHESSCore, Unitful, JSON, Test
using Pourfecto.TestUtils

struct NoRulesInstrument <: Pourfecto.InstrumentModel end

# Small pieces of library.jl, json_interface.jl, mask_utils.jl and test_utils.jl that the larger tests do not reach.
@testset "Small helpers" begin
    @testset "ChannelBank is a value" begin
        a = Pourfecto.ChannelBank([4],1000.0u"µL",:identity)
        b = Pourfecto.ChannelBank([4],1000.0u"µL",:identity)
        c = Pourfecto.ChannelBank([4],1000.0u"µL",:all)
        @test a == b && hash(a) == hash(b)
        @test a != c && hash(a) != hash(c)
        @test length(a) == 4 && length(Pourfecto.ChannelBank([2,3],1u"µL",:all)) == 6
        @test length(unique([a,b,c])) == 2
    end

    @testset "settings registry name" begin
        @test CHESSCore.registry_name(Pourfecto.PourfectoSettings) == :pourfecto_settings
    end

    @testset "an invalid precision table names the file and the problem" begin
        fields(text) = CHESSCore.Fields("head.toml",CHESSCore.TOML.parse(text))
        source = """
        [precision.source]
        kind = "estimate"
        origin = "test"
        """
        good = Pourfecto.read_precision(fields("[precision]\nvolumes_ul = [1.0, 10.0]\ncvs = [0.02, 0.01]\n"*source))
        @test good isa Pourfecto.Precision && good.volumes == [1.0,10.0]
        @test Pourfecto.read_precision(fields("")) === missing
        for (tbl,expected) in (("volumes_ul = [10.0, 1.0]\ncvs = [0.02, 0.01]","strictly increasing"),
                               ("volumes_ul = [1.0, 10.0]\ncvs = [0.02, -0.01]","non-negative"),
                               ("volumes_ul = [1.0, 10.0]\ncvs = [0.02]","one CV per volume"))
            err = try Pourfecto.read_precision(fields("[precision]\n$tbl\n"*source)); nothing catch e e end
            @test err !== nothing
            @test occursin(expected,sprint(showerror,err))
            @test occursin("head.toml",sprint(showerror,err))
        end
        # lists of the wrong kind are rejected by the reader itself
        err = try Pourfecto.read_precision(fields("[precision]\nvolumes_ul = []\ncvs = []\n"*source)); nothing catch e e end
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
        @test Pourfecto.raise_deckpos(JSON.parse(JSON.json(EmptyPosition("x")))) == EmptyPosition("x")
        free = UnconstrainedPosition("bench",true,false,"rectangle")
        back = Pourfecto.raise_deckpos(JSON.parse(JSON.json(free)))
        @test back isa UnconstrainedPosition && back.name == "bench" && back.aspirate && !back.dispense
        con = ConstrainedPosition("rack",Set([:Conical50]),(2,3),true,true,"circle")
        back = Pourfecto.raise_deckpos(JSON.parse(JSON.json(con)))
        @test back.labware == Set([:Conical50]) && back.slots == (2,3)
        obj = JSON.parse(JSON.json(free)); obj[Pourfecto.TYPEKEY] = "FloatingPosition"
        err = @test_throws ErrorException Pourfecto.raise_deckpos(obj)
        @test occursin("Unknown DeckPosition __type__: FloatingPosition",err.value.msg)

        # arrays come back as written, and N-d arrays are rebuilt column-major
        @test Pourfecto.raise_array("text") == "text"
        @test Pourfecto.raise_array([1,2,3]) == [1.0,2.0,3.0]
        @test Pourfecto.raise_array([[1,2],[3,4]]) == [1.0 3.0; 2.0 4.0]
    end

    @testset "mask rules" begin
        cfg = Pourfecto.configurations["p200"]
        h = Pourfecto.head(cfg)
        wp = build_location(loc"WP96","small_wp")
        bad_dir = [Pourfecto.MaskRule(:all,:sideways,:blanket,(;))]
        err = @test_throws ErrorException Pourfecto.build_mask_from_rules(h,wp,bad_dir)
        @test occursin("direction must be :aspirate or :dispense, got sideways",err.value.msg)
        bad_arch = [Pourfecto.MaskRule(:all,:aspirate,:spiral,(;))]
        err = @test_throws ErrorException Pourfecto.build_mask_from_rules(h,wp,bad_arch)
        @test occursin("archetype must be :sliding_window or :blanket, got spiral",err.value.msg)
        # a rule whose kinds exclude the labware leaves the trivial mask
        miss = [Pourfecto.MaskRule(Set([:Conical50]),:aspirate,:blanket,(;))]
        m = Pourfecto.build_mask_from_rules(h,wp,miss)
        @test Pourfecto.asp_positions(m) == (0,0) && !Pourfecto.asp(m)(1,1,1)

        # an instrument model without a rule table reports none
        @test Pourfecto.mask_rules(NoRulesInstrument) === nothing
        piston = Pourfecto.Piston{Pourfecto.ContinuousActuator,Pourfecto.SingleRepeater}((1u"µL",2u"µL"),(1u"µL",2u"µL"),1)
        bare = Pourfecto.Configuration{NoRulesInstrument}(Pourfecto.Head{NoRulesInstrument}([piston],[Pourfecto.Channel(2u"µL")],trues(1,1)),[UnconstrainedPosition("d",true,true,"square")])
        @test Pourfecto.mask_rules_for(bare) === nothing
        # test_mask_coverage skips such a configuration with a warning and reports success
        @test (@test_logs (:warn,r"no mask_rules_for method defined") test_mask_coverage(bare))
        @test Pourfecto.mask_rules_for(cfg) isa Vector{Pourfecto.MaskRule}
    end

    @testset "reference visit counts" begin
        # the expected visits of a head of 1x1 over a 2x3 labware: every well once
        @test TestUtils._reference_visits((1,1),(1,1),(2,3),:sliding_window) == ones(Int,2,3)
        @test TestUtils._reference_visits((1,1),(1,1),(2,3),:blanket) == fill(6,2,3) # a blanket visits every well from each of the 2x3 head positions
        err = @test_throws ErrorException TestUtils._reference_visits((1,1),(1,1),(2,3),:spiral)
        @test occursin("unknown archetype spiral",err.value.msg)
    end
end
