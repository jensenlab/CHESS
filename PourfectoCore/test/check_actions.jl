abstract type HookExample <: InstrumentModel end

@testset "Action list check" begin
    nimbus = configurations["nimbus_default"]
    src = [build_location(loc"Conical50","check_a"),build_location(loc"Conical50","check_b")]
    tgt = [build_location(loc"DeepWP96")]
    tname = CHESSCore.name(tgt[1])
    design = zeros(2,96); design[1,1] = 100; design[1,2] = 50; design[2,2] = 200

    good = action_list()
    push_action!(good,1,:tip_change,1)
    push_action!(good,2,:aspirate,1;labware="check_a",well="A1",volume=150)
    push_action!(good,3,:dispense,1;labware=tname,well="A1",volume=100)
    push_action!(good,4,:dispense,1;labware=tname,well="B1",volume=50)
    push_action!(good,5,:tip_change,1)
    push_action!(good,6,:aspirate,1;labware="check_b",well="A1",volume=200)
    push_action!(good,7,:dispense,1;labware=tname,well="B1",volume=200)

    @test isempty(action_problems(good,design,src,tgt,nimbus))
    @test check_actions(good,design,src,tgt,nimbus) === good
    @test isempty(action_problems(good,DataFrame(design,:auto),src,tgt,nimbus))
    problems(a) = action_problems(a,design,src,tgt,nimbus)
    mutated(f) = (a = copy(good); f(a); a)

    # delivery
    @test any(contains("receives"),problems(mutated(a -> a.volume[3] = 90.0)))
    @test any(contains("should receive"),problems(good[1:4,:]))
    @test_throws ErrorException check_actions(good[1:4,:],design,src,tgt,nimbus)

    # a blowout to the waste is not delivery, and a flush frees the channel
    waste = copy(good); push_action!(waste,8,:aspirate,1;labware="check_b",well="A1",volume=100)
    push_action!(waste,9,:dispense,1;labware="waste",well="A1",volume=100)
    @test isempty(problems(waste))
    push_action!(waste,10,:aspirate,1;labware="check_b",well="A1",volume=30)
    push_action!(waste,11,:dispense,1;labware="waste",well="A1",volume=10) # below the minimum, but to waste
    @test isempty(problems(waste))

    # volume limits: the Nimbus piston reaches 25 to 1000 µL
    low = action_list()
    push_action!(low,1,:aspirate,1;labware="check_a",well="A1",volume=30)
    push_action!(low,2,:dispense,1;labware=tname,well="A1",volume=20)
    push_action!(low,3,:dispense,1;labware=tname,well="A2",volume=10)
    @test count(contains("outside the piston range"),action_problems(low,zeros(2,96),src,tgt,nimbus)) == 2
    high = action_list()
    push_action!(high,1,:aspirate,1;labware="check_a",well="A1",volume=1200)
    @test any(contains("outside the piston range"),action_problems(high,zeros(2,96),src,tgt,nimbus))

    # capacity: two aspirates of the same source add up
    over = action_list()
    push_action!(over,1,:aspirate,1;labware="check_a",well="A1",volume=600)
    push_action!(over,2,:aspirate,1;labware="check_a",well="A1",volume=600)
    @test any(contains("over its capacity"),action_problems(over,zeros(2,96),src,tgt,nimbus))

    # contamination, overdraw, unknown source, unknown channel, shared step
    mix = copy(good); mix = mutated(a -> a.kind[5] = :flush) # flush instead of tip change still empties
    @test isempty(problems(mix))
    nomix = action_list()
    push_action!(nomix,1,:aspirate,1;labware="check_a",well="A1",volume=100)
    push_action!(nomix,2,:aspirate,1;labware="check_b",well="A1",volume=100)
    @test any(contains("another source"),action_problems(nomix,zeros(2,96),src,tgt,nimbus))
    draw = action_list()
    push_action!(draw,1,:aspirate,1;labware="check_a",well="A1",volume=100)
    push_action!(draw,2,:dispense,1;labware=tname,well="A1",volume=200)
    @test any(contains("holding"),action_problems(draw,zeros(2,96),src,tgt,nimbus))
    ghost = action_list()
    push_action!(ghost,1,:aspirate,1;labware=tname,well="A1",volume=100)
    @test any(contains("not a source"),action_problems(ghost,zeros(2,96),src,tgt,nimbus))
    ch2 = action_list(); push_action!(ch2,1,:aspirate,2;labware="check_a",well="A1",volume=100)
    @test any(contains("has 1 channels"),action_problems(ch2,zeros(2,96),src,tgt,nimbus))
    twice = action_list()
    push_action!(twice,1,:aspirate,1;labware="check_a",well="A1",volume=100)
    push_action!(twice,1,:dispense,1;labware=tname,well="A1",volume=100)
    @test any(contains("more than once"),action_problems(twice,zeros(2,96),src,tgt,nimbus))

    # four channels come from the settings, and the author hook sees the rows of one step
    four = configurations["nimbus_four_channel_default"]
    @test channel_count(four) == 4 && channel_count(nimbus) == 1
    par = action_list()
    push_action!(par,1,:aspirate,1;labware="check_a",well="A1",volume=100)
    push_action!(par,1,:aspirate,4;labware="check_b",well="A1",volume=100)
    @test isempty(action_problems(par,zeros(2,96),src,tgt,four))
    hooked = Configuration{HookExample}(Head{HookExample}([Piston{ContinuousActuator,MultiRepeater}((25u"µL",1000u"µL"),(25u"µL",1000u"µL"),1)],[PourfectoCore.PipetteChannel(1000u"µL")],trues(1,1)),
        [UnconstrainedPosition("Deck",true,true,"square")],InstrumentSettings("n_channels"=>4))
    @test isempty(action_problems(par,zeros(2,96),src,tgt,hooked))
    PourfectoCore.check_step(::Configuration{HookExample},rows::AbstractDataFrame) = nrow(rows) < 2
    @test any(contains("hardware rule"),action_problems(par,zeros(2,96),src,tgt,hooked))
    @test_throws ArgumentError action_problems(good,zeros(3,96),src,tgt,nimbus)
end
