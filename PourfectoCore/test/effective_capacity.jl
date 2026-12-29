import PourfectoCore: effective_capacity, compiler_reserve, compute_flow_nodes, AspNode, DispNode, maximum_shot,
    convert_design, batch_design, four_channel_capacities, NIMBUS_ASPIRATE_BUFFER, NIMBUS_DEAD_VOLUME_BUFFER, nimbus_rounding_margin

@testset "effective_capacity" begin
    source = build_location(loc"Conical50","effective_capacity_source")
    target = build_location(loc"DeepWP96","effective_capacity_target")

    @testset "instruments without a compiler reserve keep their maximum shot" begin
        for name in ["single_channel_default","eight_channel_vertical_default","plate_master_default"]
            config = configurations[name]
            for node in vcat(compute_flow_nodes(AspNode,[config],[source]),compute_flow_nodes(DispNode,[config],[target]))
                @test effective_capacity(node) == maximum_shot(node)
            end
        end
    end

    @testset "Nimbus reserves aspirate buffer, dead volume and rounding margin" begin
        @test compiler_reserve(PourfectoCore.Nimbus) ≈ 0.01 + 20.0 + 0.05
        @test compiler_reserve(PourfectoCore.NimbusFourChannel) ≈ 0.01 + 20.0 + 0.05
        for name in ["nimbus_default","nimbus_four_channel_default"]
            config = configurations[name]
            for node in vcat(compute_flow_nodes(AspNode,[config],[source]),compute_flow_nodes(DispNode,[config],[target]))
                @test effective_capacity(node) ≈ 979.94
            end
        end
    end

    @testset "planner and compiler split at the same volume" begin
        # the single-channel Nimbus compiler splits a transfer into a second dispense just above the effective capacity
        config = configurations["nimbus_default"]
        node = first(compute_flow_nodes(DispNode,[config],[target]))
        sources = Labware[source]
        targets = Labware[target]
        slotting = slotting_greedy(vcat(sources,targets),config)
        R,C = size(target)
        function dispenses(volume)
            design = DataFrame(zeros(1,R*C),:auto)
            design[1,1] = volume
            df = convert_design(design,sources,targets,slotting,config)
            return count(==("Dispense"),batch_design(df,config).Action)
        end
        @test dispenses(effective_capacity(node) - 0.05) == 1
        @test dispenses(effective_capacity(node) + 0.05) == 2

        # the four channel compiler reports its capacity directly
        config4 = configurations["nimbus_four_channel_default"]
        node4 = first(compute_flow_nodes(DispNode,[config4],[target]))
        @test four_channel_capacities(config4)[2] ≈ effective_capacity(node4)

        # both read the same constants, which changing the compiler's keyword defaults alone would not move
        @test maximum_shot(node) - effective_capacity(node) ≈ NIMBUS_ASPIRATE_BUFFER + NIMBUS_DEAD_VOLUME_BUFFER + nimbus_rounding_margin()
    end
end
