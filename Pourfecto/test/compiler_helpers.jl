using Pourfecto, CHESSCore, CHESSRendering, Unitful, DataFrames, Random, Test

@testset "Compiler helpers" begin
    water = string_to_component("water",Liquid)

    src = build_location(loc"Conical50","helpers_source"); deposit!(children(src)[1],50u"ml"*water)
    tgt = build_location(loc"DeepWP96","helpers_target")
    for i in 1:3; children(tgt)[i].stock = 200u"µL"*water; end
    other = build_location(loc"DeepWP96","helpers_other") # a labware that is not in the plan
    pc = pourfecto([src],[tgt],["nimbus"];solver_timelimit=5)

    @testset "flows_by_config" begin
        by_config = Pourfecto.flows_by_config(pc)
        @test length(by_config) == length(configs(pc)) == 1
        f = flows(pc)
        @test size(by_config[1]) == size(f)
        @test by_config[1] ≈ f # one configuration owns every node, so its slice is the whole matrix
        @test sum(by_config[1]) ≈ 600 atol=1
    end

    @testset "labware_indices and transfer_indices" begin
        src_dict,tgt_dict = Pourfecto.labware_indices(pc)
        @test src_dict[src] == [1]
        @test tgt_dict[tgt] == collect(1:96)
        s,t = Pourfecto.transfer_indices(pc,src,tgt)
        @test s == [1] && t == collect(1:96)
        err = @test_throws ArgumentError Pourfecto.transfer_indices(pc,other,tgt)
        @test occursin("source",err.value.msg) && occursin("not in the Pourcast",err.value.msg)
        err = @test_throws ArgumentError Pourfecto.transfer_indices(pc,src,other)
        @test occursin("target",err.value.msg) && occursin("not in the Pourcast",err.value.msg)
        # the source of a pourcast is not one of its targets
        @test_throws ArgumentError Pourfecto.transfer_indices(pc,tgt,tgt)
    end

    @testset "protocol_steps of a plan that moves nothing" begin
        design = zeros(1,96)
        steps = protocol_steps(design,[src],[tgt])
        @test nrow(steps) == 0
        @test names(steps) == ["step","kind","component","amount","unit","source_labware","source_well","target_labware","target_well","instrument"]
        @test eltype(steps.amount) == Float64 && eltype(steps.component) == String
        # the instrument label is carried on the rows
        design[1,[3,1]] .= [100.0,250.0]
        steps = protocol_steps(design,[src],[tgt];instrument="nimbus")
        @test steps.step == [1,2]
        @test steps.amount == [250.0,100.0]
        @test all(steps.instrument .== "nimbus") && all(steps.kind .== "pipette") && all(steps.unit .== "µL")
        @test_throws ErrorException protocol_steps(zeros(2,96),[src],[tgt])
    end

    @testset "compile creates the directory it writes to" begin
        mktempdir() do dir
            out = joinpath(dir,"not_yet_there")
            @test !isdir(out)
            Pourfecto.compile(out,pc)
            @test isdir(out) && isfile(joinpath(out,"pourcast.json"))
            @test isdir(joinpath(out,"target_plate_images"))
            # a run directory is written for the protocol of each compiled configuration
            @test any(isdir(joinpath(out,f)) for f in readdir(out))
        end
    end

    @testset "random_adverb_verb_pairs" begin
        names = Pourfecto.random_adverb_verb_pairs(25;rng=MersenneTwister(1))
        @test length(names) == length(unique(names)) == 25
        @test all(n -> occursin(r"^[a-z0-9_]+$",n) && occursin("_",n),names)
        @test Pourfecto.random_adverb_verb_pairs(25;rng=MersenneTwister(1)) == names # reproducible with the same rng
        @test length(Pourfecto.random_adverb_verb_pairs()) == 1
        # a small vocabulary exhausts: only 2x2 unique pairs exist
        @test length(Pourfecto.random_adverb_verb_pairs(4;adverbs=["a","b"],verbs=["x","y"])) == 4
        @test_throws ArgumentError Pourfecto.random_adverb_verb_pairs(5;adverbs=["a","b"],verbs=["x","y"])
        # duplicates are allowed when uniqueness is not requested
        dup = Pourfecto.random_adverb_verb_pairs(30;adverbs=["a"],verbs=["x","y"],make_unique=false)
        @test length(dup) == 30 && Set(dup) ⊆ Set(["a_x","a_y"])
    end

    @testset "sanitize_tokens" begin
        s = Pourfecto.sanitize_tokens
        @test s(["  Hello World ","Foo-Bar","a__b","_x_","Naïve!"]) == ["hello_world","foo_bar","a_b","x","nave"]
        @test s(["", "!!!","ok"]) == ["ok"]                                  # empties dropped
        @test s(["", "ok"];drop_empty=false) == ["","ok"]
        @test s(["b","a","b"]) == ["b","a"]                                  # stable de-duplication
        @test s(["b","a","b"];de_duplicate=false) == ["b","a","b"]
        @test s(["b","a","c"];sort_items=true) == ["a","b","c"]
        @test s(["A1","b2"]) == ["a1","b2"]
        @test s(["A1","b2"];allow_digits=false) == ["a","b"]
        @test s(["a_b"];keep_underscores=false) == ["ab"]
        @test s(["Ab"];lowercase=false) == ["b"]                              # uppercase is outside the allowlist
        @test s(["a b-c"];replace_space_hyphen=false) == ["abc"]
    end

    @testset "flow scenes" begin
        asp_nodes = Pourfecto.compute_flow_nodes(Pourfecto.AspNode,configs(pc),source_labware(pc))
        disp_nodes = Pourfecto.compute_flow_nodes(Pourfecto.DispNode,configs(pc),target_labware(pc))
        scene = Pourfecto.flow_scene(first(asp_nodes))
        @test scene isa CHESSRendering.Scene
        @test occursin("<svg",CHESSRendering.to_svg(scene.prims,scene.width,scene.height))
        @test Pourfecto.flow_scene(first(disp_nodes);theme=:dark) isa CHESSRendering.Scene
        # the wells a flow connects are painted in the flow colour
        svg = CHESSRendering.to_svg(scene.prims,scene.width,scene.height)
        @test occursin(Pourfecto.flow_color,svg)

        flow_scene = Pourfecto.flow_scene(first(asp_nodes),first(disp_nodes),123.4)
        @test flow_scene isa CHESSRendering.Scene
        @test occursin("Volume: 123.4",CHESSRendering.to_svg(flow_scene.prims,flow_scene.width,flow_scene.height))

        scenes = Pourfecto.flow_scenes(pc)
        @test length(scenes) == count(>=(1e-4),flows(pc)) == 3 # one picture for each nonzero flow
        @test isempty(Pourfecto.flow_scenes(pc;threshold=1e6))
    end
end
