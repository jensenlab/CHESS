using Pourfecto, CHESSCore, Unitful, Test

@testset "Exceptions" begin
    nacl = string_to_component("NaCl",Solid)
    water = string_to_component("water",Liquid)

    @testset "ComponentShortageError" begin
        sources = [10u"mL"*water]
        targets = [30u"mL"*water]
        err = @test_throws Pourfecto.ComponentShortageError Pourfecto.check_inputs(sources,targets)
        @test occursin("shortage of the following components",err.value.msg)
        @test length(err.value.balances) == 1
        @test all(ustrip(b) < 0 for b in values(err.value.balances))
        # enough material: no error
        @test Pourfecto.check_inputs([50u"mL"*water],targets) === nothing
        # through the public entry point as well
        @test_throws Pourfecto.ComponentShortageError pourfecto(sources,targets;solver_timelimit=5)
    end

    @testset "StockCompatibilityError" begin
        src = build_location(loc"Conical50","powder_source")
        deposit!(children(src)[1],20u"g"*nacl)
        tgt = build_location(loc"Conical50","powder_target")
        children(tgt)[1].stock = 5u"g"*nacl
        # the p200 only pipettes volumes: a powder source has no configuration that can weigh it
        err = @test_throws Pourfecto.StockCompatibilityError pourfecto([src],[tgt],["p200"];solver_timelimit=5)
        msg = sprint(showerror,err.value)
        @test startswith(msg,"StockCompatibilityError: the instrument configurations cannot handle every source")
        @test occursin("a powder, which must be weighed, and no configuration has a mass piston",msg)
        @test occursin("\"human\"",msg)

        # a pinned (in-place) source is never drawn, so it is not checked; neither is an empty one
        @test Pourfecto.check_source_compatibility([20u"g"*nacl],[src],[Pourfecto.configurations["p200"]];pinned=[1]) === nothing
        # a configuration with a mass piston can draw it
        @test Pourfecto.check_source_compatibility([20u"g"*nacl],[src],[Pourfecto.configurations["human"]]) === nothing
        # and a liquid needs a volume piston: a head with only a mass piston cannot
        mass_piston = Pourfecto.Piston{Pourfecto.ContinuousActuator,Pourfecto.SingleRepeater}((1u"mg",1u"kg"),(1u"mg",1u"kg"),1)
        mass_head = Pourfecto.Head{Pourfecto.Human}([mass_piston],[Pourfecto.Channel(1u"mL")],trues(1,1))
        mass_config = Pourfecto.Configuration{Pourfecto.Human}(mass_head,Pourfecto.human_deck,Pourfecto.InstrumentSettings())
        liq = build_location(loc"Conical50","liquid_source")
        err = @test_throws Pourfecto.StockCompatibilityError Pourfecto.check_source_compatibility([20u"mL"*water],[liq],[mass_config])
        @test occursin("a liquid, which must be measured by volume, and no configuration has a volume piston",err.value.msg)
    end
end
