# A head is a CHESSCore registry entry without a `name` field, so it has its own display method.
@testset "display of heads and configurations" begin
    piston = Piston{ContinuousActuator,SingleRepeater}((20u"µL",200u"µL"),(20u"µL",200u"µL"),1)
    h = Head{SingleChannel}([piston],[PourfectoCore.PipetteChannel(220u"µL")],trues(1,1))
    @test repr(h) == "Head{SingleChannel}(1 piston)"
    @test repr(configurations["nimbus_default"].head) == "Head{Nimbus}(\"nimbus_single_channel\", 1 piston)"
    for c in values(configurations)
        @test repr(MIME("text/plain"),c) isa String
    end
    @test repr([configurations["nimbus_default"],configurations["tempest_default"]]) isa String
end
