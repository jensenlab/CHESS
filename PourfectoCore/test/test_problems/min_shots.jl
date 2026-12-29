using PourfectoCore, CHESSCore, Unitful
# Nimbus has one head position, so every well is its own route and the shots a route needs are
# ceil(volume / effective capacity), with the capacity at 979.94 µL.
water = string_to_component("water",Liquid)

function water_problem(volumes)
    source = build_location(loc"Conical50","min_shots_source")
    deposit!(wells(source)[1],50u"ml" * water)
    target = build_location(loc"DeepWP96","min_shots_target")
    for (i,v) in enumerate(volumes)
        wells(target)[i].stock = v * u"µL" * water
    end
    return source, target
end

shot_count(pc) = round(Int,sum(PourfectoCore.get_pourfecto_solution_variable(pc,:shotsN)))

@testset "min_shots" begin
    @testset "registered as a supplementary MILP objective" begin
        @test haskey(PourfectoCore.objectives,"min_shots")
        @test PourfectoCore._objective_MILP_["min_shots"]
        @test Set(keys(PourfectoCore.objectives)) == Set(keys(PourfectoCore._objective_MILP_))
    end

    @testset "a route over capacity counts two shots" begin
        source, target = water_problem([1500.0])
        pc = pourfecto([source],[target],["nimbus_default"];objective="min_shots")
        @test shot_count(pc) == 2
    end

    @testset "a route under capacity counts one shot" begin
        source, target = water_problem([800.0])
        pc = pourfecto([source],[target],["nimbus_default"];objective="min_shots")
        @test shot_count(pc) == 1
    end

    @testset "the capacity edge is the effective capacity, not the piston maximum" begin
        source, target = water_problem([979.0])
        @test shot_count(pourfecto([source],[target],["nimbus_default"];objective="min_shots")) == 1
        source, target = water_problem([995.0]) # under the 1000 µL piston, over the 979.94 µL effective capacity even after planning slack
        @test shot_count(pourfecto([source],[target],["nimbus_default"];objective="min_shots")) == 2
    end

    @testset "mixed routes add up" begin
        source, target = water_problem([1500.0,800.0,1900.0,300.0])
        pc = pourfecto([source],[target],["nimbus_default"];objective="min_shots")
        @test shot_count(pc) == 2 + 1 + 2 + 1
    end

    @testset "the reported flows need no more shots than were counted" begin
        # volumes at and just under whole numbers of effective capacities, where rounding the flows to 0.1 µL could tip a route into another shot.
        # The count includes a rounding margin, so it may exceed the recount from the reported flows but never fall below it; the
        # flows themselves differ between solvers, so only inequalities between the count and the recount are stable.
        volumes = [1959.88,1959.9,2939.82,979.94,3500.0]
        source, target = water_problem(volumes)
        pc = pourfecto([source],[target],["nimbus_default"];objective="min_shots")
        node = first(PourfectoCore.compute_flow_nodes(PourfectoCore.DispNode,pc.configs,[target]))
        kappa = PourfectoCore.effective_capacity(node)
        recount = sum(ceil(Int,q / kappa - 1e-9) for q in PourfectoCore.flows(pc) if q > 0.05)
        @test recount <= shot_count(pc)
        routes = count(>(0.05),PourfectoCore.flows(pc))
        @test shot_count(pc) <= recount + routes # the margin costs at most one extra shot per route
    end

    @testset "frozen after the preceding objective, and ignored unless named" begin
        source, target = water_problem([1500.0,800.0])
        default = pourfecto([source],[target],["nimbus_default"])
        @test !haskey(default.model_solution,:shotsN)
        @test default.params[:objective] == "min_cost_flow"

        both = pourfecto([source],[target],["nimbus_default"];objective=["min_cost_flow","min_shots"])
        @test shot_count(both) == 3
        @test PourfectoCore.flows(both) ≈ PourfectoCore.flows(default)
    end
end
