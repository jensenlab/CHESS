using PourfectoCore, CHESSCore, Unitful, Test

@testset "Exceptions" begin
    nacl = string_to_component("NaCl",Solid)
    water = string_to_component("water",Liquid)

    @testset "ComponentShortageError" begin
        sources = [10u"mL"*water]
        targets = [30u"mL"*water]
        err = @test_throws PourfectoCore.ComponentShortageError PourfectoCore.check_inputs(sources,targets)
        @test occursin("shortage of the following components",err.value.msg)
        @test length(err.value.balances) == 1
        @test all(ustrip(b) < 0 for b in values(err.value.balances))
        # enough material: no error
        @test PourfectoCore.check_inputs([50u"mL"*water],targets) === nothing
        # through the public entry point as well
        @test_throws PourfectoCore.ComponentShortageError pourfecto(sources,targets;solver_timelimit=5)
    end

    @testset "StockCompatibilityError" begin
        src = build_location(loc"Conical50","powder_source")
        deposit!(children(src)[1],20u"g"*nacl)
        tgt = build_location(loc"Conical50","powder_target")
        children(tgt)[1].stock = 5u"g"*nacl
        # the p200 only pipettes volumes: a powder source has no configuration that can weigh it
        err = @test_throws PourfectoCore.StockCompatibilityError pourfecto([src],[tgt],["p200_default"];solver_timelimit=5)
        msg = sprint(showerror,err.value)
        @test startswith(msg,"StockCompatibilityError: the instrument configurations cannot handle every source")
        @test occursin("a powder, which must be weighed, and no configuration has a mass piston",msg)
        @test occursin("\"human\"",msg)

        # a pinned (in-place) source is never drawn, so it is not checked; neither is an empty one
        @test PourfectoCore.check_source_compatibility([20u"g"*nacl],[src],[PourfectoCore.configurations["p200_default"]];pinned=[1]) === nothing
        # a configuration with a mass piston can draw it
        @test PourfectoCore.check_source_compatibility([20u"g"*nacl],[src],[PourfectoCore.configurations["human"]]) === nothing
        # and a liquid needs a volume piston: a head with only a mass piston cannot
        mass_piston = PourfectoCore.Piston{PourfectoCore.ContinuousActuator,PourfectoCore.SingleRepeater}((1u"mg",1u"kg"),(1u"mg",1u"kg"),1)
        mass_head = PourfectoCore.Head{PourfectoCore.Human}([mass_piston],[PourfectoCore.PipetteChannel(1u"mL")],trues(1,1))
        mass_config = PourfectoCore.Configuration{PourfectoCore.Human}(mass_head,PourfectoCore.human_deck,PourfectoCore.InstrumentSettings())
        liq = build_location(loc"Conical50","liquid_source")
        err = @test_throws PourfectoCore.StockCompatibilityError PourfectoCore.check_source_compatibility([20u"mL"*water],[liq],[mass_config])
        @test occursin("a liquid, which must be measured by volume, and no configuration has a volume piston",err.value.msg)
    end
end
