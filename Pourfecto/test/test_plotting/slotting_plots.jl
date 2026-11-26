using Pourfecto, CHESSCore, CHESSRendering, Test

@testset "deck pictures" begin
    d = configurations["cobra"].deck
    lw1 = build_location(loc"DeepWP96")
    lw2 = build_location(loc"WP96")
    s = Pourfecto.SlottingDict(lw1 => (d[1],1), lw2 => (d[2],1))
    sc = slotting_scene(d,s)
    @test sc isa CHESSRendering.Scene
    @test count(p -> p.role == :item, sc.prims) == 2
    @test occursin("<svg", CHESSRendering.to_svg(sc.prims,sc.width,sc.height))

    for k in ("nimbus","mantis","single_channel","plate_master","tempest")
        layout = deck_layout(configurations[k].deck)
        @test !isempty(layout.slots)
        @test slotting_scene(configurations[k].deck,Pourfecto.SlottingDict()) isa CHESSRendering.Scene
    end

    g = labware_grid(lw2)
    @test size(g) == (8,12)
    @test labware_scene(lw2;grid=g,well_heatmap=true) isa CHESSRendering.Scene
end
