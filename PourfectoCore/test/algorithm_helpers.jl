using PourfectoCore, CHESSCore, Unitful, JuMP, Test

struct RegisteredInstrument <: PourfectoCore.InstrumentModel end

@testset "Algorithm helpers" begin
    water = string_to_component("water",Liquid)
    src = build_location(loc"Conical50","algo_source"); deposit!(children(src)[1],50u"ml"*water)
    tgt = build_location(loc"DeepWP96","algo_target")
    for i in 1:3; children(tgt)[i].stock = (100*i)*u"µL"*water; end
    nimbus, p200 = PourfectoCore.configurations["nimbus_default"], PourfectoCore.configurations["p200_default"]
    cfgs = [nimbus,p200]
    asp_nodes = PourfectoCore.compute_flow_nodes(PourfectoCore.AspNode,cfgs,[src])
    disp_nodes = PourfectoCore.compute_flow_nodes(PourfectoCore.DispNode,cfgs,[tgt])
    n_nimbus_asp = count(a -> a.configuration === nimbus,asp_nodes)

    @testset "node limits and costs" begin
        # the smallest aspiration of the piston, in µL for a volume piston
        for a in asp_nodes
            piston = PourfectoCore.pistons(PourfectoCore.head(a.mask))[a.piston]
            @test PourfectoCore.minimum_shot(a) == ustrip(u"µL",first(piston.asp))
        end
        @test PourfectoCore.minimum_shot(first(asp_nodes)) == 25.0 # the Nimbus
        @test PourfectoCore.piston_unit(first(PourfectoCore.pistons(PourfectoCore.head(PourfectoCore.configurations["human"])))) == u"µL"
        @test PourfectoCore.piston_unit(last(PourfectoCore.pistons(PourfectoCore.head(PourfectoCore.configurations["human"])))) == u"mg"

        costs = PourfectoCore.node_costs(asp_nodes,disp_nodes,cfgs,[1.0,3.0])
        @test size(costs) == (length(asp_nodes),length(disp_nodes))
        # a node costs what its configuration costs, whichever dispense node it is paired with
        for (i,a) in enumerate(asp_nodes)
            @test all(costs[i,:] .== (a.configuration === nimbus ? 1.0 : 3.0))
        end

        @test PourfectoCore.compiler_reserve(PourfectoCore.Human) == 0.0
        @test PourfectoCore.compiler_reserve(PourfectoCore.Nimbus) > 0
        @test PourfectoCore.compiler_shot_limit(PourfectoCore.configurations["human"]) == Inf
    end

    @testset "valid flows" begin
        a1 = first(asp_nodes)
        same = first(filter(d -> d.configuration === a1.configuration && d.piston == a1.piston,disp_nodes))
        other_config = first(filter(d -> d.configuration !== a1.configuration,disp_nodes))
        @test PourfectoCore.is_valid_flow(a1,same)
        @test !PourfectoCore.is_valid_flow(a1,other_config) # a flow stays inside one configuration
        @test PourfectoCore.padding_factor(a1,same) == 1.0
        @test PourfectoCore.padding_factor(a1,other_config) == 0   # no padding for an invalid flow

        # a pair of labware needs a free position of the deck for each
        @test PourfectoCore.can_slot_labware_pair(src,tgt,nimbus)
        pair_of_plates = [build_location(loc"DeepWP96","dw$i") for i in 1:2]
        @test !PourfectoCore.can_slot_labware_pair(pair_of_plates[1],pair_of_plates[2],nimbus) # the Nimbus has one position for plates
    end

    @testset "objectives" begin
        function close_to_target(pc)
            p,t = planned_stocks(pc),target_stocks(pc)
            return all(isapprox(p[i],t[i];rtol=1e-2) for i in eachindex(t))
        end
        for (objective,minimum_shot) in (("regularize_flows",false),("min_active_flow",false),("min_active_flow",true))
            pc = pourfecto([src],[tgt],["nimbus_default"];solver_timelimit=5,objective=objective,enforce_minimum_shot=minimum_shot)
            @test sum(flows(pc)) ≈ 600 atol=1
            @test count(>(1e-6),flows(pc)) == 3 # three wells are filled, one from the single source
            @test close_to_target(pc)
        end
        @test haskey(PourfectoCore.objectives,"regularize_flows") && !PourfectoCore._objective_MILP_["regularize_flows"]
        @test PourfectoCore._objective_MILP_["min_active_flow"]
    end

    @testset "requires_MILP" begin
        model = JuMP.Model()
        params = PourfectoCore.ParameterDict()
        @test !PourfectoCore.requires_MILP(model,params) # no objective given
        @test PourfectoCore.requires_MILP(model,params;objective="min_dispenses")
        @test !PourfectoCore.requires_MILP(model,params;objective="min_cost_flow")
        @test PourfectoCore.requires_MILP(model,params;objective=["min_cost_flow","min_active_flow"]) # any MILP objective
        @test !PourfectoCore.requires_MILP(model,params;objective=["min_cost_flow","regularize_flows"])
        params[:objective] = "min_aspirations" # the parameter dictionary takes precedence over the keywords
        @test PourfectoCore.requires_MILP(model,params;objective="min_cost_flow")
    end

    @testset "keyword documentation" begin
        doc = PourfectoCore._pourfecto_kw_doc_()
        for k in keys(pairs(PourfectoCore._kw_pourfecto_default_))
            @test occursin("* `$k = ",doc)
        end
        @test length(split(doc,"\n")) == length(PourfectoCore._kw_pourfecto_default_)
        @test occursin("solver_timelimit = 30",doc)
        @test keys(PourfectoCore._kw_pourfecto_default_) == keys(PourfectoCore._kw_pourfecto_default_doc_) # every keyword is documented
    end

    @testset "register_instrument!" begin
        head = PourfectoCore.Head{RegisteredInstrument}([PourfectoCore.Piston{PourfectoCore.ContinuousActuator,PourfectoCore.SingleRepeater}((1u"µL",2u"µL"),(1u"µL",2u"µL"),1)],[PourfectoCore.PipetteChannel(2u"µL")],trues(1,1))
        deck = [UnconstrainedPosition("Deck",true,true,"square")]
        config = PourfectoCore.Configuration{RegisteredInstrument}(head,deck)
        name = "test_registered_instrument"
        try
            PourfectoCore.register_instrument!(config;name=name)
            @test PourfectoCore.configurations[name] === config
            err = @test_throws ErrorException PourfectoCore.register_instrument!(config;name=name)
            @test occursin("already registered",err.value.msg) && occursin("override=true",err.value.msg)
            @test PourfectoCore.configurations[name] === config
            replacement = PourfectoCore.Configuration{RegisteredInstrument}(head,deck)
            @test_logs (:warn,r"overwriting existing configuration") PourfectoCore.register_instrument!(replacement;name=name,override=true)
            @test PourfectoCore.configurations[name] === replacement
        finally
            delete!(PourfectoCore.configurations,name)
        end
    end
end
