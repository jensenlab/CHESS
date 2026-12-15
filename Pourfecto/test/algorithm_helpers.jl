using Pourfecto, CHESSCore, Unitful, JuMP, Test

struct RegisteredInstrument <: Pourfecto.InstrumentModel end

@testset "Algorithm helpers" begin
    water = string_to_component("water",Liquid)
    src = build_location(loc"Conical50","algo_source"); deposit!(children(src)[1],50u"ml"*water)
    tgt = build_location(loc"DeepWP96","algo_target")
    for i in 1:3; children(tgt)[i].stock = (100*i)*u"µL"*water; end
    nimbus, p200 = Pourfecto.configurations["nimbus"], Pourfecto.configurations["p200"]
    cfgs = [nimbus,p200]
    asp_nodes = Pourfecto.compute_flow_nodes(Pourfecto.AspNode,cfgs,[src])
    disp_nodes = Pourfecto.compute_flow_nodes(Pourfecto.DispNode,cfgs,[tgt])
    n_nimbus_asp = count(a -> a.configuration === nimbus,asp_nodes)

    @testset "node limits and costs" begin
        # the smallest aspiration of the piston, in µL for a volume piston
        for a in asp_nodes
            piston = Pourfecto.pistons(Pourfecto.head(a.mask))[a.piston]
            @test Pourfecto.minimum_shot(a) == ustrip(u"µL",first(piston.asp))
        end
        @test Pourfecto.minimum_shot(first(asp_nodes)) == 25.0 # the Nimbus
        @test Pourfecto.piston_unit(first(Pourfecto.pistons(Pourfecto.head(Pourfecto.configurations["human"])))) == u"µL"
        @test Pourfecto.piston_unit(last(Pourfecto.pistons(Pourfecto.head(Pourfecto.configurations["human"])))) == u"mg"

        costs = Pourfecto.node_costs(asp_nodes,disp_nodes,cfgs,[1.0,3.0])
        @test size(costs) == (length(asp_nodes),length(disp_nodes))
        # a node costs what its configuration costs, whichever dispense node it is paired with
        for (i,a) in enumerate(asp_nodes)
            @test all(costs[i,:] .== (a.configuration === nimbus ? 1.0 : 3.0))
        end

        @test Pourfecto.compiler_reserve(Pourfecto.Human) == 0.0
        @test Pourfecto.compiler_reserve(Pourfecto.Nimbus) > 0
        @test Pourfecto.compiler_shot_limit(Pourfecto.configurations["human"]) == Inf
    end

    @testset "valid flows" begin
        a1 = first(asp_nodes)
        same = first(filter(d -> d.configuration === a1.configuration && d.piston == a1.piston,disp_nodes))
        other_config = first(filter(d -> d.configuration !== a1.configuration,disp_nodes))
        @test Pourfecto.is_valid_flow(a1,same)
        @test !Pourfecto.is_valid_flow(a1,other_config) # a flow stays inside one configuration
        @test Pourfecto.padding_factor(a1,same) == 1.0
        @test Pourfecto.padding_factor(a1,other_config) == 0   # no padding for an invalid flow

        # a pair of labware needs a free position of the deck for each
        @test Pourfecto.can_slot_labware_pair(src,tgt,nimbus)
        pair_of_plates = [build_location(loc"DeepWP96","dw$i") for i in 1:2]
        @test !Pourfecto.can_slot_labware_pair(pair_of_plates[1],pair_of_plates[2],nimbus) # the Nimbus has one position for plates
    end

    @testset "objectives" begin
        function close_to_target(pc)
            p,t = planned_stocks(pc),target_stocks(pc)
            return all(isapprox(p[i],t[i];rtol=1e-2) for i in eachindex(t))
        end
        for (objective,minimum_shot) in (("regularize_flows",false),("min_active_flow",false),("min_active_flow",true))
            pc = pourfecto([src],[tgt],["nimbus"];solver_timelimit=5,objective=objective,enforce_minimum_shot=minimum_shot)
            @test sum(flows(pc)) ≈ 600 atol=1
            @test count(>(1e-6),flows(pc)) == 3 # three wells are filled, one from the single source
            @test close_to_target(pc)
        end
        @test haskey(Pourfecto.objectives,"regularize_flows") && !Pourfecto._objective_MILP_["regularize_flows"]
        @test Pourfecto._objective_MILP_["min_active_flow"]
    end

    @testset "requires_MILP" begin
        model = JuMP.Model()
        params = Pourfecto.ParameterDict()
        @test !Pourfecto.requires_MILP(model,params) # no objective given
        @test Pourfecto.requires_MILP(model,params;objective="min_dispenses")
        @test !Pourfecto.requires_MILP(model,params;objective="min_cost_flow")
        @test Pourfecto.requires_MILP(model,params;objective=["min_cost_flow","min_active_flow"]) # any MILP objective
        @test !Pourfecto.requires_MILP(model,params;objective=["min_cost_flow","regularize_flows"])
        params[:objective] = "min_aspirations" # the parameter dictionary takes precedence over the keywords
        @test Pourfecto.requires_MILP(model,params;objective="min_cost_flow")
    end

    @testset "keyword documentation" begin
        doc = Pourfecto._pourfecto_kw_doc_()
        for k in keys(pairs(Pourfecto._kw_pourfecto_default_))
            @test occursin("* `$k = ",doc)
        end
        @test length(split(doc,"\n")) == length(Pourfecto._kw_pourfecto_default_)
        @test occursin("solver_timelimit = 30",doc)
        @test keys(Pourfecto._kw_pourfecto_default_) == keys(Pourfecto._kw_pourfecto_default_doc_) # every keyword is documented
    end

    @testset "register_instrument!" begin
        head = Pourfecto.Head{RegisteredInstrument}([Pourfecto.Piston{Pourfecto.ContinuousActuator,Pourfecto.SingleRepeater}((1u"µL",2u"µL"),(1u"µL",2u"µL"),1)],[Pourfecto.Channel(2u"µL")],trues(1,1))
        deck = [UnconstrainedPosition("Deck",true,true,"square")]
        config = Pourfecto.Configuration{RegisteredInstrument}(head,deck)
        name = "test_registered_instrument"
        try
            Pourfecto.register_instrument!(config;name=name)
            @test Pourfecto.configurations[name] === config
            err = @test_throws ErrorException Pourfecto.register_instrument!(config;name=name)
            @test occursin("already registered",err.value.msg) && occursin("override=true",err.value.msg)
            @test Pourfecto.configurations[name] === config
            replacement = Pourfecto.Configuration{RegisteredInstrument}(head,deck)
            @test_logs (:warn,r"overwriting existing configuration") Pourfecto.register_instrument!(replacement;name=name,override=true)
            @test Pourfecto.configurations[name] === replacement
        finally
            delete!(Pourfecto.configurations,name)
        end
    end
end
