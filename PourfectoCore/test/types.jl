using PourfectoCore, CHESSCore, Unitful, Test

struct BareInstrument <: PourfectoCore.InstrumentModel end

@testset "Types" begin
    @testset "piston type parameters" begin
        multi = PourfectoCore.Piston{PourfectoCore.ContinuousActuator,PourfectoCore.MultiRepeater}((1u"µL",100u"µL"),(1u"µL",100u"µL"),1)
        single = PourfectoCore.Piston{PourfectoCore.DiscreteActuator,PourfectoCore.SingleRepeater}((1u"µL",100u"µL"),(1u"µL",100u"µL"),1)
        @test PourfectoCore.repeater_style(multi) == PourfectoCore.MultiRepeater
        @test PourfectoCore.repeater_style(single) == PourfectoCore.SingleRepeater
        @test PourfectoCore.actuator_type(multi) == PourfectoCore.ContinuousActuator
        @test PourfectoCore.actuator_type(single) == PourfectoCore.DiscreteActuator
    end

    @testset "deck positions" begin
        conical = build_location(loc"Conical50","c")
        wp = build_location(loc"WP96","p")

        empty_pos = EmptyPosition("blocked")
        free = UnconstrainedPosition("bench",true,false,"rectangle")
        only_conicals = ConstrainedPosition("rack",Set([:Conical50]),(2,3),false,true,"circle")

        @test PourfectoCore.slot_grid(empty_pos) == (0,0)
        @test PourfectoCore.slot_grid(free) == (4,6)
        @test PourfectoCore.slot_grid(only_conicals) == (2,3)

        @test PourfectoCore.labware(empty_pos) == Set{Symbol}()
        @test PourfectoCore.labware(free) === nothing
        @test PourfectoCore.labware(only_conicals) == Set([:Conical50])

        # an empty position can do nothing; the others report their own flags
        @test !PourfectoCore.can_aspirate(empty_pos) && !PourfectoCore.can_dispense(empty_pos)
        @test PourfectoCore.can_aspirate(free) && !PourfectoCore.can_dispense(free)
        @test !PourfectoCore.can_aspirate(only_conicals) && PourfectoCore.can_dispense(only_conicals)

        # admissibility follows the declared kinds
        @test !PourfectoCore.can_place(conical,empty_pos)
        @test PourfectoCore.can_place(conical,free) && PourfectoCore.can_place(wp,free)
        @test PourfectoCore.can_place(conical,only_conicals)
        @test !PourfectoCore.can_place(wp,only_conicals)
        @test PourfectoCore.can_place(conical,[empty_pos,only_conicals])
        @test !PourfectoCore.can_place(wp,[empty_pos,only_conicals])
    end

    @testset "default mask" begin
        cfg = PourfectoCore.configurations["p200_default"]
        wp = build_location(loc"WP96","p")
        m = PourfectoCore.Mask(PourfectoCore.head(cfg),wp,(x,y,z)->true,(x,y,z)->false,(1,2),(3,4))
        @test PourfectoCore.head(m) === PourfectoCore.head(cfg)
        @test PourfectoCore.labware(m) === wp
        @test PourfectoCore.asp(m)(1,1,1) && !PourfectoCore.disp(m)(1,1,1)
        @test PourfectoCore.asp_positions(m) == (1,2)
        @test PourfectoCore.disp_positions(m) == (3,4)

        # without a mask function the mask admits nothing and has no positions
        # (every instrument of the library defines its own Mask method, so this one uses an instrument model without)
        bare = PourfectoCore.Head{BareInstrument}([PourfectoCore.Piston{PourfectoCore.ContinuousActuator,PourfectoCore.SingleRepeater}((1u"µL",2u"µL"),(1u"µL",2u"µL"),1)],[PourfectoCore.PipetteChannel(2u"µL")],trues(1,1))
        trivial = PourfectoCore.Mask(bare,wp)
        @test !PourfectoCore.can_operate(bare,wp)
        @test PourfectoCore.asp_positions(trivial) == (0,0) && PourfectoCore.disp_positions(trivial) == (0,0)
        @test !PourfectoCore.asp(trivial)(1,2,3) && !PourfectoCore.disp(trivial)(1,2,3)
    end

    @testset "head construction" begin
        piston = PourfectoCore.Piston{PourfectoCore.ContinuousActuator,PourfectoCore.SingleRepeater}((10u"µL",200u"µL"),(10u"µL",200u"µL"),1)
        ch = PourfectoCore.PipetteChannel(220u"µL")
        # mask and routing sizes must match the pistons and channels
        @test_throws ErrorException PourfectoCore.Head{PourfectoCore.Human}([piston],[ch],trues(2,1))
        @test_throws ErrorException PourfectoCore.Head{PourfectoCore.Human}([piston],[ch],trues(1,1),[ch,ch],trues(1,2),trues(1,1))
        @test_throws ErrorException PourfectoCore.Head{PourfectoCore.Human}([piston],[ch],trues(1,1),[ch,ch],trues(1,2),trues(2,2))
        h = PourfectoCore.Head{PourfectoCore.Human}([piston],[ch],trues(1,1))
        @test h.channel_routing == trues(1,1) # identity routing for a one-channel head
        # a head built in code has no product behind it
        @test CHESSCore.product(h) === nothing
        @test endswith(CHESSCore.name(h),"Human")
        @test isempty(CHESSCore.actuatable_attributes(h))
        @test isempty(CHESSCore.performable_operations(h))
        @test isempty(CHESSCore.readable_types(h))
        @test CHESSCore.is_capable(h)
    end

    @testset "model solution variables" begin
        water = string_to_component("water",Liquid)
        pc = pourfecto([10u"mL"*water],[5u"mL"*water];solver_timelimit=5)
        name = first(keys(model_solution(pc)))
        @test PourfectoCore.get_pourfecto_solution_variable(pc,name) === model_solution(pc)[name]
        @test_throws KeyError PourfectoCore.get_pourfecto_solution_variable(pc,:not_a_variable)
    end
end
