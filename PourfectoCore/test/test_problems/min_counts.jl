using PourfectoCore, CHESSCore, Unitful
# Nimbus is a multi repeater: one aspiration of up to the effective capacity (979.94 µL) feeds many dispenses.
water = string_to_component("water",Liquid)

function counts_problem(volumes)
    source = build_location(loc"Conical50","min_counts_source")
    deposit!(children(source)[1],50u"ml" * water)
    target = build_location(loc"DeepWP96","min_counts_target")
    for (i,v) in enumerate(volumes)
        children(target)[i].stock = v * u"µL" * water
    end
    return source, target
end

value(pc,name) = round(Int,sum(PourfectoCore.get_pourfecto_solution_variable(pc,name)))

@testset "min_dispenses, min_aspirations, min_operations" begin
    @testset "registered as MILP objectives; min_shots is the earlier name of min_dispenses" begin
        for o in ("min_dispenses","min_aspirations","min_operations","min_shots")
            @test haskey(PourfectoCore.objectives,o)
            @test PourfectoCore._objective_MILP_[o]
        end
        @test PourfectoCore.objectives["min_shots"] === PourfectoCore.objectives["min_dispenses"]
        @test Set(keys(PourfectoCore.objectives)) == Set(keys(PourfectoCore._objective_MILP_))
    end

    @testset "a multi repeater load feeds many dispenses" begin
        source, target = counts_problem(fill(100.0,30)) # 3000 µL total, 30 dispenses
        pc = pourfecto([source],[target],["nimbus_default"];objective="min_aspirations")
        @test value(pc,:loadsN) == 4 # ceil(3000 / 979.94)
        pc = pourfecto([source],[target],["nimbus_default"];objective="min_dispenses")
        @test value(pc,:shotsN) == 30
    end

    @testset "min_operations counts both, weighted" begin
        source, target = counts_problem(fill(100.0,30))
        pc = pourfecto([source],[target],["nimbus_default"];objective="min_operations")
        @test value(pc,:loadsN) == 4
        @test value(pc,:shotsN) == 30
        pc = pourfecto([source],[target],["nimbus_default"];objective="min_operations",aspirate_weight=5.0,dispense_weight=0.5)
        @test value(pc,:loadsN) == 4
        @test value(pc,:shotsN) == 30
    end

    @testset "a load above the effective capacity needs another aspiration" begin
        source, target = counts_problem([979.0,979.0]) # 1958 µL: two loads, each under 979.94
        pc = pourfecto([source],[target],["nimbus_default"];objective="min_aspirations")
        @test value(pc,:loadsN) == 2
        source, target = counts_problem([500.0,479.0]) # 979 µL: one load
        pc = pourfecto([source],[target],["nimbus_default"];objective="min_aspirations")
        @test value(pc,:loadsN) == 1
    end

    @testset "the weights must be non-negative and not both zero" begin
        source, target = counts_problem([100.0])
        @test_throws ArgumentError pourfecto([source],[target],["nimbus_default"];objective="min_operations",aspirate_weight=0.0,dispense_weight=0.0)
        @test_throws ArgumentError pourfecto([source],[target],["nimbus_default"];objective="min_operations",aspirate_weight=-1.0)
    end
end
