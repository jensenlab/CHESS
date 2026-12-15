using Pourfecto, CHESSCore, Unitful, Test

struct BareInstrument <: Pourfecto.InstrumentModel end

@testset "Types" begin
    @testset "piston type parameters" begin
        multi = Pourfecto.Piston{Pourfecto.ContinuousActuator,Pourfecto.MultiRepeater}((1u"µL",100u"µL"),(1u"µL",100u"µL"),1)
        single = Pourfecto.Piston{Pourfecto.DiscreteActuator,Pourfecto.SingleRepeater}((1u"µL",100u"µL"),(1u"µL",100u"µL"),1)
        @test Pourfecto.repeater_style(multi) == Pourfecto.MultiRepeater
        @test Pourfecto.repeater_style(single) == Pourfecto.SingleRepeater
        @test Pourfecto.actuator_type(multi) == Pourfecto.ContinuousActuator
        @test Pourfecto.actuator_type(single) == Pourfecto.DiscreteActuator
    end

    @testset "deck positions" begin
        conical = build_location(loc"Conical50","c")
        wp = build_location(loc"WP96","p")

        empty_pos = EmptyPosition("blocked")
        free = UnconstrainedPosition("bench",true,false,"rectangle")
        only_conicals = ConstrainedPosition("rack",Set([:Conical50]),(2,3),false,true,"circle")

        @test Pourfecto.slots(empty_pos) == (0,0)
        @test Pourfecto.slots(free) == (4,6)
        @test Pourfecto.slots(only_conicals) == (2,3)

        @test Pourfecto.labware(empty_pos) == Set{Symbol}()
        @test Pourfecto.labware(free) === nothing
        @test Pourfecto.labware(only_conicals) == Set([:Conical50])

        # an empty position can do nothing; the others report their own flags
        @test !Pourfecto.can_aspirate(empty_pos) && !Pourfecto.can_dispense(empty_pos)
        @test Pourfecto.can_aspirate(free) && !Pourfecto.can_dispense(free)
        @test !Pourfecto.can_aspirate(only_conicals) && Pourfecto.can_dispense(only_conicals)

        # admissibility follows the declared kinds
        @test !Pourfecto.can_place(conical,empty_pos)
        @test Pourfecto.can_place(conical,free) && Pourfecto.can_place(wp,free)
        @test Pourfecto.can_place(conical,only_conicals)
        @test !Pourfecto.can_place(wp,only_conicals)
        @test Pourfecto.can_place(conical,[empty_pos,only_conicals])
        @test !Pourfecto.can_place(wp,[empty_pos,only_conicals])
    end

    @testset "default mask" begin
        cfg = Pourfecto.configurations["p200"]
        wp = build_location(loc"WP96","p")
        m = Pourfecto.Mask(Pourfecto.head(cfg),wp,(x,y,z)->true,(x,y,z)->false,(1,2),(3,4))
        @test Pourfecto.head(m) === Pourfecto.head(cfg)
        @test Pourfecto.labware(m) === wp
        @test Pourfecto.asp(m)(1,1,1) && !Pourfecto.disp(m)(1,1,1)
        @test Pourfecto.asp_positions(m) == (1,2)
        @test Pourfecto.disp_positions(m) == (3,4)

        # without a mask function the mask admits nothing and has no positions
        # (every instrument of the library defines its own Mask method, so this one uses an instrument model without)
        bare = Pourfecto.Head{BareInstrument}([Pourfecto.Piston{Pourfecto.ContinuousActuator,Pourfecto.SingleRepeater}((1u"µL",2u"µL"),(1u"µL",2u"µL"),1)],[Pourfecto.Channel(2u"µL")],trues(1,1))
        trivial = Pourfecto.Mask(bare,wp)
        @test !Pourfecto.can_operate(bare,wp)
        @test Pourfecto.asp_positions(trivial) == (0,0) && Pourfecto.disp_positions(trivial) == (0,0)
        @test !Pourfecto.asp(trivial)(1,2,3) && !Pourfecto.disp(trivial)(1,2,3)
    end

    @testset "head construction" begin
        piston = Pourfecto.Piston{Pourfecto.ContinuousActuator,Pourfecto.SingleRepeater}((10u"µL",200u"µL"),(10u"µL",200u"µL"),1)
        ch = Pourfecto.Channel(220u"µL")
        # mask and routing sizes must match the pistons and channels
        @test_throws ErrorException Pourfecto.Head{Pourfecto.Human}([piston],[ch],trues(2,1))
        @test_throws ErrorException Pourfecto.Head{Pourfecto.Human}([piston],[ch],trues(1,1),[ch,ch],trues(1,2),trues(1,1))
        @test_throws ErrorException Pourfecto.Head{Pourfecto.Human}([piston],[ch],trues(1,1),[ch,ch],trues(1,2),trues(2,2))
        h = Pourfecto.Head{Pourfecto.Human}([piston],[ch],trues(1,1))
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
        @test Pourfecto.get_pourfecto_solution_variable(pc,name) === model_solution(pc)[name]
        @test_throws KeyError Pourfecto.get_pourfecto_solution_variable(pc,:not_a_variable)
    end
end
