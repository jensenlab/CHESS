using PourfectoCore, CHESSCore, Test

@testset "Slotting" begin
    nimbus = PourfectoCore.configurations["nimbus_default"]
    plate_position = first(filter(p -> :DeepWP96 in PourfectoCore.labware(p),PourfectoCore.deck(nimbus)))

    @testset "labware that is not on the deck's list of kinds" begin
        # the Nimbus has no labware entry for a 1 L bottle, so none of its positions admits one
        bottle = build_location(loc"Bottle1L","slotting_bottle")
        err = @test_throws ErrorException PourfectoCore.slotting_greedy([bottle],nimbus)
        @test occursin("cannot be placed on a",err.value.msg)
    end

    @testset "labware that appears twice is slotted once" begin
        conical = build_location(loc"Conical50","slotting_conical")
        # the same object listed as both a source and a target, as in an in-place transfer
        slotting = PourfectoCore.slotting_greedy([conical,conical],nimbus)
        @test length(filter(kv -> kv.first === conical,slotting)) == 1
        @test haskey(slotting,conical)
        # a different object with the same name is given the position of the first
        twin = build_location(loc"Conical50","slotting_conical")
        slotting = PourfectoCore.slotting_greedy([conical,twin],nimbus)
        @test slotting[twin] == slotting[conical]
        other = build_location(loc"Conical50","slotting_other")
        slotting = PourfectoCore.slotting_greedy([conical,twin,other],nimbus)
        @test slotting[twin] == slotting[conical] && slotting[other] != slotting[conical]
    end

    @testset "pinned labware keeps its place and its slot is not reused" begin
        a = build_location(loc"Conical50","slotting_a")
        b = build_location(loc"Conical50","slotting_b")
        position = first(filter(p -> :Conical50 in PourfectoCore.labware(p),PourfectoCore.deck(nimbus)))
        slotting = PourfectoCore.slotting_greedy([a,b],nimbus;pinned=PourfectoCore.SlottingDict(a=>(position,2)))
        @test slotting[a] == (position,2)
        @test slotting[b] != (position,2)
        @test length(unique(values(slotting))) == length(slotting) # one labware for each slot
    end

    @testset "packing_greedy" begin
        p1 = build_location(loc"DeepWP96","slotting_plate1")
        p2 = build_location(loc"DeepWP96","slotting_plate2")
        c = build_location(loc"Conical50","slotting_c")
        # a source conical and a plate share a deck
        packed = PourfectoCore.packing_greedy([(c,p1)],nimbus)
        @test length(packed) == 1 && haskey(only(packed),c) && haskey(only(packed),p1)
        # the Nimbus holds one plate, so two plates need two protocols, and no deck holds both
        packed = PourfectoCore.packing_greedy([(c,p1),(c,p2)],nimbus)
        @test length(packed) == 2
        @test all(haskey(d,c) for d in packed)
        @test Set(p for d in packed for p in (p1,p2) if haskey(d,p)) == Set([p1,p2])
        # a pairing that cannot be placed together on any deck cannot be solved
        err = @test_throws ErrorException PourfectoCore.packing_greedy([(p1,p2)],nimbus)
        @test occursin("unsolvable packing arrangement",err.value.msg)
    end
end
