using Pourfecto, CHESSCore, CHESSRendering, Test

@testset "deck pictures" begin
    d = configurations["cobra"].deck
    lw1 = build_location(loc"DeepWP96")
    lw2 = build_location(loc"WP96")
    s = Pourfecto.SlottingDict(lw1 => (d[1],1), lw2 => (d[2],1))
    sc = slotting_scene(configurations["cobra"],s)
    @test sc isa CHESSRendering.Scene
    @test count(p -> p.role == :item, sc.prims) == 2
    @test occursin("<svg", CHESSRendering.to_svg(sc.prims,sc.width,sc.height))

    for k in ("nimbus","mantis","single_channel","plate_master","tempest")
        layout = deck_layout(configurations[k])
        @test !isempty(layout.slots)
        @test slotting_scene(configurations[k],Pourfecto.SlottingDict()) isa CHESSRendering.Scene
    end

    @test labware_scene(lw2;well_heatmap=true) isa CHESSRendering.Scene

    # the instrument product's slot centres give the true spacing: the Nimbus positions are on a 150 mm pitch
    layout = deck_layout(configurations["nimbus"])
    pos(n) = only(filter(s -> s.name == n, layout.slots))
    a, b = pos("TubeRack50ML_WellNames_0003"), pos("TubeRack50ML_WellNames_0004")
    @test b.x - a.x ≈ 150.0
    @test any(s -> s.fixture == "not available", layout.slots)
    # a configuration without an instrument product is arranged from the deck array
    @test deck_layout(configurations["single_channel"]) isa CHESSRendering.SlotLayout
end

@testset "well grids from the product" begin
    plate = well_grid(build_location(loc"WP96"))
    @test (plate.width, plate.height) == CHESSRendering.SBS_FOOTPRINT
    @test (plate.x0, plate.y0, plate.dx) == (14.38, 11.24, 9.0)
    wp384 = well_grid(build_location(loc"WP384"))
    @test (wp384.dx, wp384.x0) == (4.5, 12.13)
    reservoir = well_grid(build_location(loc"DeepReservoir"))
    @test size(reservoir) == (1,1) && reservoir.ww > 100        # a single well fills the footprint
    @test well_grid(build_location(loc"WP96"); pitch = 10.0).dx == 10.0   # keywords override
end
