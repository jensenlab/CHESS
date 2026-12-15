using PourfectoCore, CHESSCore, Unitful

@testset "in-place labware name gating and same_well_pairs" begin
    plate_a = build_location(loc"WP96")
    plate_b = build_location(loc"WP96") # independently built -> distinct random name

    # distinct labware: unaffected by in-place gating either way
    @test PourfectoCore.all_unique_labware_names([plate_a],[plate_b])
    @test PourfectoCore.unambiguous_labware_names([plate_a],[plate_b])

    # same physical labware used as both source and target
    @test !PourfectoCore.all_unique_labware_names([plate_a],[plate_a]) # blocked by default
    @test PourfectoCore.unambiguous_labware_names([plate_a],[plate_a]) # allowed when opted in

    # genuine ambiguity (a name repeated within one side alone) is never allowed
    @test !PourfectoCore.unambiguous_labware_names([plate_a,plate_a],[plate_b])
    @test !PourfectoCore.unambiguous_labware_names([plate_a],[plate_b,plate_b])

    swp = PourfectoCore.same_well_pairs([plate_a],[plate_a])
    @test length(swp) == length(vec(wells(plate_a)))
    @test all(p -> p[1] == p[2], swp) # same object queried on both sides -> identity mapping

    @test isempty(PourfectoCore.same_well_pairs([plate_a],[plate_b])) # no shared labware name -> nothing pinned

    caps = PourfectoCore.target_well_capacities([plate_a])
    @test length(caps) == length(vec(wells(plate_a)))
end

@testset "scheduler rejects shared labware names unless allow_in_place" begin
    plate = build_location(loc"WP96")
    c = [configurations["p200_default"],configurations["plate_master_default"]]

    @test_throws ErrorException PourfectoCore.scheduler([plate],[plate],c)
    @test_throws ErrorException PourfectoCore.scheduler([plate],[plate],c;allow_in_place=false)
    @test_throws ErrorException PourfectoCore.scheduler([plate,plate],[plate],c;allow_in_place=true) # ambiguous within sources alone
end
