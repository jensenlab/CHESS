using PourfectoCore, CHESSCore, Unitful, DataFrames, JSON
water = string_to_component("water",Liquid)

function precision_problem(volumes)
    source = build_location(loc"Conical50","precision_source")
    deposit!(children(source)[1],50u"ml" * water)
    target = build_location(loc"DeepWP96","precision_target")
    for (i,v) in enumerate(volumes)
        children(target)[i].stock = v * u"µL" * water
    end
    return source, target
end

@testset "dispense precision" begin
    @testset "Precision interpolates linearly and holds its end values" begin
        p = Precision([1.0,5.0],[0.01,0.05],"test")
        @test precision_cv(p,1.0) == 0.01
        @test precision_cv(p,3.0) ≈ 0.03
        @test precision_cv(p,0.1) == 0.01
        @test precision_cv(p,50.0) == 0.05
        @test_throws ArgumentError Precision([5.0,1.0],[0.01,0.05],"unsorted")
        @test_throws ArgumentError Precision([1.0],[0.01,0.05],"length")
        @test_throws ArgumentError Precision([1.0],[-0.01],"negative")
    end

    @testset "a piston carries its precision, and keeps it through JSON" begin
        @test ismissing(Piston{ContinuousActuator,SingleRepeater}((1u"µL",10u"µL"),(1u"µL",10u"µL"),1).precision)
        p = Piston{ContinuousActuator,MultiRepeater}((1u"µL",10u"µL"),(1u"µL",10u"µL"),1,Precision([1.0,10.0],[0.02,0.01],"test"))
        back = PourfectoCore.raise_piston(JSON.parse(JSON.json(p)))
        @test back.precision.volumes == [1.0,10.0]
        @test back.precision.cvs == [0.02,0.01]
        @test back.precision.source == "test"
        plain = Piston{ContinuousActuator,SingleRepeater}((1u"µL",10u"µL"),(1u"µL",10u"µL"),1)
        @test ismissing(PourfectoCore.raise_piston(JSON.parse(JSON.json(plain))).precision)
        @test_throws ArgumentError Piston{ContinuousActuator,SingleRepeater}((1u"mg",10u"mg"),(1u"mg",10u"mg"),1,Precision([1.0],[0.01],"mass"))
    end

    @testset "the Nimbus report follows from its 2% CV" begin
        source, target = precision_problem([100.0,100.0,1500.0])
        pc = pourfecto([source],[target],["nimbus_default"])
        routes = precision_report(pc)
        small = routes[routes.volume_ul .< 200,:]
        @test nrow(small) == 2
        @test all(small.dispenses .== 1)
        @test all(isapprox.(small.cv,0.02))
        @test all(isapprox.(small.sd_ul,2.0;atol=0.1))
        @test all(isapprox.(small.half_width_ul,1.96 .* small.sd_ul))
        @test all(isapprox.(small.relative_half_width,1.96*0.02;atol=1e-9))
        big = routes[routes.volume_ul .> 1000,:]
        @test big.dispenses == [2] # 1500 µL over the 979.94 µL effective capacity
        @test big.dispense_volume_ul[1] ≈ big.volume_ul[1] / 2
        @test big.sd_ul[1] ≈ sqrt(2) * 0.02 * big.dispense_volume_ul[1]
        @test all(.!routes.below_minimum)
    end

    @testset "well and instrument summaries" begin
        source, target = precision_problem([100.0,100.0,1500.0])
        pc = pourfecto([source],[target],["nimbus_default"])
        wells = precision_report(pc;by=:well)
        @test nrow(wells) == 3
        @test sum(wells.volume_ul) ≈ sum(precision_report(pc).volume_ul)
        inst = precision_report(pc;by=:instrument)
        @test inst.instrument == ["Nimbus"]
        @test inst.wells == [3]
        @test inst.max_relative_half_width[1] >= inst.median_relative_half_width[1] > 0
        @test precision_report(pc;z=2.576).half_width_ul[1] ≈ precision_report(pc).half_width_ul[1] * 2.576 / 1.96
        @test_throws ArgumentError precision_report(pc;by=:nothing)
        @test_throws ArgumentError precision_report(pc;z=0)
    end

    @testset "an instrument with no precision data reports missing, not zero" begin
        # the single channel pipette has no precision data (the Cobra, PlateMaster and manual pipettes have none yet)
        source, target = precision_problem([100.0,150.0])
        pc = pourfecto([source],[target],["single_channel_default"])
        routes = precision_report(pc)
        @test nrow(routes) > 0
        @test all(ismissing,routes.sd_ul)
        @test all(ismissing,routes.half_width_ul)
        @test ismissing(precision_report(pc;by=:well).half_width_ul[1])
        @test ismissing(precision_report(pc;by=:instrument).max_relative_half_width[1])
    end

    @testset "the Mantis table gives its reported CVs" begin
        mp = only(unique(p.precision for p in PourfectoCore.pistons(head(configurations["mantis_default"]))))
        @test precision_cv(mp,0.1) == 0.014
        @test precision_cv(mp,0.5) == 0.005
        @test precision_cv(mp,5.0) == 0.011
        @test precision_cv(mp,100.0) == 0.011
        tp = first(PourfectoCore.pistons(head(configurations["tempest_default"]))).precision
        @test precision_cv(tp,1.0) == 0.05
        # the head data states where each table comes from
        @test occursin("MANTIS",mp.source) && occursin("TEMPEST",tp.source)
    end
end
