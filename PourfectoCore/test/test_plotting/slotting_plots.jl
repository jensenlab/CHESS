using PourfectoCore, CHESSCore, CHESSRendering, Test

@testset "deck pictures" begin
    d = configurations["cobra_default"].deck
    lw1 = build_location(loc"DeepWP96")
    lw2 = build_location(loc"WP96")
    s = PourfectoCore.SlottingDict(lw1 => (d[1],1), lw2 => (d[2],1))
    sc = slotting_scene(configurations["cobra_default"],s)
    @test sc isa CHESSRendering.Scene
    @test count(p -> p.role == :item, sc.prims) == 2
    @test occursin("<svg", CHESSRendering.to_svg(sc.prims,sc.width,sc.height))

    for k in ("nimbus_default","mantis_default","single_channel_default","plate_master_default","tempest_default")
        layout = deck_layout(configurations[k])
        @test !isempty(layout.slots)
        @test slotting_scene(configurations[k],PourfectoCore.SlottingDict()) isa CHESSRendering.Scene
    end

    @test labware_scene(lw2;well_heatmap=true) isa CHESSRendering.Scene

    # the instrument product's slot centres give the true spacing: the Nimbus positions are laid out left to right
    layout = deck_layout(configurations["nimbus_default"])
    pos(n) = only(filter(s -> s.name == n, layout.slots))
    a, b = pos("TubeRack50ML_WellNames_0003"), pos("TubeRack50ML_WellNames_0004")
    @test b.x - a.x > 100.0   # the gap between positions is capped, so the pitch is no longer drawn to scale
    @test any(s -> s.fixture == "not available", layout.slots)
    # a configuration without an instrument product is arranged from the deck array
    @test deck_layout(configurations["single_channel_default"]) isa CHESSRendering.SlotLayout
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

@testset "deck pictures: no overlaps, no clipped names" begin
    box(s) = (s.x - s.w/2, s.y - s.h/2, s.x + s.w/2, s.y + s.h/2)
    overlap(a,b) = a[1] < b[3] && b[1] < a[3] && a[2] < b[4] && b[2] < a[4]
    for k in ("cobra_default","mantis_default","tempest_default","nimbus_default","nimbus_four_channel_default")
        layout = deck_layout(configurations[k])
        for (i,a) in enumerate(layout.slots), b in layout.slots[i+1:end]
            @test !overlap(box(a),box(b))
        end
        for s in layout.slots
            @test box(s)[1] >= 0 && box(s)[3] <= layout.width && box(s)[2] >= 0 && box(s)[4] <= layout.height
        end
        sc = slotting_scene(configurations[k],PourfectoCore.SlottingDict())
        for p in sc.prims
            p isa CHESSRendering.Label || continue
            x0,y0,x1,y1 = CHESSRendering.bounds(p)
            @test x0 >= 0 && x1 <= sc.width && y0 >= 0 && y1 <= sc.height
        end
    end
    # the empty stretch of the Cobra deck between its two positions is shortened
    cobra = deck_layout(configurations["cobra_default"])
    @test cobra.height < 290
end

