@testset "Action list" begin
    acts = action_list()
    @test names(acts) == ["step","kind","channel","labware","well","volume"]
    @test nrow(acts) == 0

    push_action!(acts,1,:tip_change,1)
    push_action!(acts,2,:aspirate,1;labware="src",well="A1",volume=100)
    push_action!(acts,3,:dispense,1;labware="tgt",well="B2",volume=40.5)
    push_action!(acts,3,:dispense,2;labware="tgt",well="B3",volume=10)
    push_action!(acts,4,:flush,1)
    push_action!(acts,5,:wash,1)
    @test nrow(acts) == 6
    @test acts.kind == [:tip_change,:aspirate,:dispense,:dispense,:flush,:wash]
    @test ismissing(acts.labware[1]) && acts.volume[1] == 0.0
    @test acts.volume[3] == 40.5
    @test validate_actions(acts) === acts

    @test_throws ArgumentError push_action!(acts,1,:squirt,1)
    @test_throws ArgumentError push_action!(acts,0,:wash,1)
    @test_throws ArgumentError push_action!(acts,1,:wash,0)
    @test_throws ArgumentError push_action!(acts,1,:aspirate,1;volume=5)                     # no location
    @test_throws ArgumentError push_action!(acts,1,:dispense,1;labware="t",well="A1")        # no volume
    @test_throws ArgumentError push_action!(acts,1,:dispense,1;labware="t",well="A1",volume=-1)
    @test_throws ArgumentError push_action!(acts,1,:wash,1;labware="t",well="A1")             # a wash has no location
    @test_throws ArgumentError push_action!(acts,1,:flush,1;volume=5)
    @test nrow(acts) == 6 # a rejected row is not added

    @test_throws ArgumentError validate_actions(DataFrame(step=[1]))
    bad = DataFrame(step=[1],kind=[:aspirate],channel=[1],labware=[missing],well=[missing],volume=[0.0])
    @test_throws ArgumentError validate_actions(bad)
end
