using Test, CHESSRendering

@testset "letter_code" begin
    @test letter_code(1) == "A"
    @test letter_code(26) == "Z"
    @test letter_code(27) == "AA"
    @test letter_code(28) == "AB"
    @test letter_code(52) == "AZ"
    @test letter_code(53) == "BA"
    @test_throws DomainError letter_code(0)
end

@testset "wellnames" begin
    names = wellnames(trues(2,3))
    @test names == ["A1" "A2" "A3"; "B1" "B2" "B3"]
end

@testset "role_palette" begin
    colors = role_palette([:positive,:negative])
    @test Set(keys(colors)) == Set([:positive,:negative])
    @test colors[:positive] != colors[:negative]
    overridden = role_palette([:positive,:negative];overrides=Dict(:positive=>"red"))
    @test overridden[:positive] == "red"

    @testset "non-Symbol keys and a named palette (group coloring)" begin
        group_colors = role_palette(1:4;palette="Pastel2")
        @test Set(keys(group_colors)) == Set(1:4)
        @test length(unique(values(group_colors))) == 4
        # default palette is unchanged for existing (Symbol-keyed, role) callers
        @test role_palette([:positive,:negative]) == role_palette([:positive,:negative];palette="Set2")
    end
end

# --- slot layouts and scenes: structural checks only (no golden files) ---

_inside(inner, outer; tol = 1e-6) = inner[1] >= outer[1] - tol && inner[2] >= outer[2] - tol &&
                                    inner[3] <= outer[3] + tol && inner[4] <= outer[4] + tol

function _checked_scene(layout, entries; kw...)
    sc = scene(layout; entries = entries, kw...)
    byref(role) = Dict(p.ref => p for p in sc.prims if p.role === role && !(p isa Label))
    slots, items = byref(:slot), byref(:item)
    return sc, slots, items
end

@testset "SlotLayout and scene" begin
    cobra = SlotLayout("Cobra deck", 470, 262,
                       [sbs_slot("Source", 235, 66; accepts = ["WP384"]), sbs_slot("Destination", 235, 186)]; front = :bottom)
    es = [Entry("Source", "Stock plate, 384-well"; kind = "WP384", details = ["Barcode" => "q7mk4r2"]),
          Entry("Destination", "Assay plate 12"; kind = "WP96")]

    @testset "SBS slots have the plate's proportions plus an even margin" begin
        s = cobra.slots[1]
        @test (s.w, s.h) == SBS_SLOT
        @test isapprox(s.w - SBS_FOOTPRINT[1], 6.0) && isapprox(s.h - SBS_FOOTPRINT[2], 6.0)
    end

    @testset "items sit inside their slots, which sit inside the panel" begin
        sc, slots, items = _checked_scene(cobra, es)
        panel = only(p for p in sc.prims if p.role === :panel)
        @test Set(keys(items)) == Set(["Source", "Destination"])
        for (ref, it) in items
            @test _inside(bounds(it), bounds(slots[ref]))
            @test _inside(bounds(slots[ref]), bounds(panel))
        end
        # a plate keeps the plate's proportions
        w, h = SBS_FOOTPRINT
        it = items["Source"]
        @test isapprox(it.w / it.h, w / h; rtol = 1e-6)
    end

    @testset "text stays inside its box and every entry has a legend row" begin
        sc, slots, items = _checked_scene(cobra, es)
        for p in sc.prims
            p isa Label && p.role in (:name, :number) && @test _inside(bounds(p), bounds(items[p.ref]))
        end
        rows = Set(p.ref for p in sc.prims if p.role === :legend && p.ref != "header")
        @test rows == Set(join(e.path, "/") for e in es)
        @test all(p.x >= 0 && p.x <= sc.width for p in sc.prims if p isa Label)
        @test all(_inside(bounds(p), (0, 0, sc.width, sc.height)) for p in sc.prims)
    end

    @testset "a name that does not fit is replaced by its number" begin
        long = "A very long sample name that cannot possibly fit inside a tube slot at any size"
        sl, w, h = auto_slots([(34.0, 34.0)])
        sc = scene(SlotLayout("Bench", w, h, sl); entries = [Entry("1", long; kind = "Conical50")])
        @test any(p -> p isa Label && p.role === :number, sc.prims)
        @test !any(p -> p isa Label && p.role === :name, sc.prims)
        @test any(p -> p isa Label && p.role === :legend && p.text == display_name(long), sc.prims)
    end

    @testset "fit_text ladder" begin
        @test fit_text("Water", 20, 10) == (["Water"], 5.0)
        ls, fs = fit_text("Neutralization 7 solution", 30, 20)
        @test fs >= 3.0 && length(ls) <= 4
        @test all(text_width(l, fs) <= 30 for l in ls)
        @test fit_text("Supercalifragilisticexpialidocious", 10, 10) === nothing
    end

    @testset "bad placements are rejected" begin
        @test_throws ArgumentError scene(cobra; entries = [Entry("Source", "x"; kind = "WP96")])      # kind not accepted
        @test_throws KeyError scene(cobra; entries = [Entry("Nowhere", "x")])
        @test_throws ArgumentError scene(cobra; entries = [Entry("Destination", "x"), Entry("Destination", "y")])
        fixed = SlotLayout("Deck", 200, 120, [sbs_slot("Waste", 100, 60; fixture = "Waste")])
        @test_throws ArgumentError scene(fixed; entries = [Entry("Waste", "x")])
        @test_throws ArgumentError SlotLayout("Dup", 10, 10, [Slot("a", 1, 1, 2, 2), Slot("a", 5, 5, 2, 2)])
    end

    @testset "slot helpers" begin
        g = grid_slots(2, 3; x0 = 20, y0 = 20, dx = 36, dy = 36, w = 30, h = 30, shape = :circle)
        @test [s.name for s in g] == ["A1", "A2", "A3", "B1", "B2", "B3"]
        @test (g[6].x, g[6].y) == (92.0, 56.0)
        r = ring_slots(4; cx = 0, cy = 0, radius = 50, w = 10, h = 10)
        @test isapprox(r[1].y, -50; atol = 1e-9) && isapprox(r[2].x, 50; atol = 1e-9)
        p = pile_slots(3; x = 10, y = 10, dy = -4, w = 20, h = 20)
        @test [s.y for s in p] == [10.0, 6.0, 2.0]
        sl, w, h = auto_slots([SBS_SLOT, SBS_SLOT, SBS_SLOT]; maxwidth = 300)
        @test sl[3].y > sl[1].y                    # wrapped onto a second row
        @test all(s.x - s.w / 2 >= 0 && s.x + s.w / 2 <= w && s.y + s.h / 2 <= h for s in sl)
    end

    @testset "nested slots resolve through the path" begin
        rack = Slot("Rack", 100, 60, 90, 60; inner = grid_slots(1, 2; x0 = -20, y0 = 0, dx = 40, dy = 0, w = 30, h = 30, shape = :circle))
        deck = SlotLayout("Deck", 200, 120, [rack])
        s, x, y = find_slot(deck, ("Rack", "A2"))
        @test (x, y) == (120.0, 60.0)
        sc, slots, items = _checked_scene(deck, [Entry(["Rack", "A2"], "Tube")])
        @test _inside(bounds(items["Rack/A2"]), bounds(slots["Rack"]))
    end

    @testset "svg output" begin
        svg = to_svg(scene(cobra; entries = es, theme = :dark))
        @test startswith(svg, "<svg ") && endswith(strip(svg), "</svg>")
        @test occursin("Stock Plate, 384-Well", svg)
        @test_throws ArgumentError scene_theme(:sepia)
    end
end

@testset "grid_scene" begin
    g = WellGrid(8, 12; name = "96-well plate")
    @testset "defaults follow the SBS plate" begin
        @test (g.width, g.height) == SBS_FOOTPRINT
        @test isapprox(g.x0, 14.38; atol = 1e-9) && isapprox(g.y0, 11.24; atol = 1e-9)
        @test (g.dx, g.dy) == (9.0, 9.0) && g.shape === :circle
        @test WellGrid(16, 24).dx == 4.5 && WellGrid(16, 24).shape === :rect
        big = WellGrid(20, 30)
        @test big.width > SBS_FOOTPRINT[1] && big.height > SBS_FOOTPRINT[2]
        @test_throws ArgumentError WellGrid(0, 3)
        @test_throws ArgumentError WellGrid(2, 2; shape = :star)
    end

    @testset "wells sit inside the plate and labels inside wells" begin
        vals = [float(r * c) for r in 1:8, c in 1:12]
        lbl = [string(round(Int, vals[r, c])) for r in 1:8, c in 1:12]
        sc = grid_scene(g; values = vals, labels = lbl, bar_title = "Volume (µL)")
        panel = only(p for p in sc.prims if p.role === :panel)
        wells = Dict(p.ref => p for p in sc.prims if p.role === :well)
        @test length(wells) == 96
        @test all(_inside(bounds(w), bounds(panel)) for w in values(wells))
        for p in sc.prims
            p isa Label && p.role === :label && @test _inside(bounds(p), bounds(wells[p.ref]))
        end
        @test count(p -> p.role === :label, sc.prims) == 96
        @test all(_inside(bounds(p), (0, 0, sc.width, sc.height)) for p in sc.prims)
        @test any(p -> p isa Label && p.role === :colorbar && p.text == "Volume (µL)", sc.prims)
    end

    @testset "states, halos, fills and missing values" begin
        vals = Matrix{Union{Missing,Float64}}(fill(1.0, 8, 12)); vals[1, 1] = missing; vals[1, 2] = NaN
        st = Matrix{Any}(fill(nothing, 8, 12)); st[8, 12] = :inactive; st[2, 2] = :highlight
        ha = Matrix{Any}(fill(nothing, 8, 12)); ha[3, 3] = "#d1342f"
        fl = Matrix{Any}(fill(nothing, 8, 12)); fl[4, 4] = "#66c2a5"
        sc = grid_scene(g; values = vals, states = st, halos = ha, fills = fl)
        well(ref) = only(p for p in sc.prims if p.role === :well && p.ref == ref)
        @test well("A1").fill == well("A2").fill == LIGHT.slot          # empty wells are plain
        @test well("H12").fill == "url(#hatch)"
        @test well("D4").fill == "#66c2a5"                              # a fill beats a value
        @test well("B2").stroke == LIGHT.accent
        @test [p.ref for p in sc.prims if p.role === :halo] == ["C3"]
        @test occursin("<pattern id=\"hatch\"", to_svg(sc))
        @test !occursin("<pattern", to_svg(grid_scene(g)))
    end

    @testset "colour limits" begin
        flat = fill(5.0, 8, 12)                                          # all equal: must not divide by zero
        sc = grid_scene(g; values = flat)
        @test all(startswith(p.fill, "#") for p in sc.prims if p.role === :well)
        @test_throws DimensionMismatch grid_scene(g; values = ones(2, 2))
    end

    @testset "ramps" begin
        @test length(ramp("Blues").stops) == 9
        light, dark = ramp("Blues"), ramp("Blues"; theme = :dark)
        @test CHESSRendering.luminance(light.stops[1]) > CHESSRendering.luminance(light.stops[end])
        @test CHESSRendering.luminance(dark.stops[end]) > CHESSRendering.luminance(dark.stops[1])     # more is brighter
        rb = ramp("RdBu", n = 11; theme = :dark)
        @test CHESSRendering.luminance(rb.stops[6]) < CHESSRendering.luminance(rb.stops[1])           # midpoint is dark
        @test CHESSRendering.sample(light, 0.0) == light.stops[1] && CHESSRendering.sample(light, 1.0) == light.stops[end]
    end

    @testset "single well and layout conversion" begin
        one = grid_scene(WellGrid(1, 1; pitch = 0.0 + 60, well = 50.0); values = reshape([3.0], 1, 1))
        @test !any(p -> p.role === :axis, one.prims)
        lay = SlotLayout(g)
        @test length(lay.slots) == 96 && lay.slots[1].name == "A1" && lay.slots[end].name == "H12"
        @test (lay.slots[13].x, lay.slots[13].y) == well_xy(g, 2, 1)
    end
end

@testset "vessels, holders and long names" begin
    bottle = WellGrid(1, 1; name = "Bottle", body = :round, width = 60.0, x0 = 30.0, y0 = 30.0, shape = :circle, well = 50.0, marks = [25.0])
    sc = grid_scene(bottle)
    panel = only(filter(p -> p.role === :panel, sc.prims))
    @test panel isa Disc && panel.r == 30.0
    @test count(p -> p.role === :mark, sc.prims) == 1
    @test !any(p -> p.role === :axis, sc.prims)

    rack = WellGrid(2, 3; shape = :circle, well = 20.0, pitch = 30.0, slotted = true)
    sc = grid_scene(rack)
    wells = filter(p -> p.role === :well, sc.prims)
    @test length(wells) == 6 && all(p -> p isa Box && p.dash, wells)

    @test_throws ArgumentError WellGrid(1, 1; body = :star)

    # a long title widens the picture instead of running off its edge
    sc = grid_scene(WellGrid(1, 1; body = :round, width = 20.0, name = "AVeryLongLabwareProductName"))
    title = only(filter(p -> p.role === :title, sc.prims))
    @test bounds(title)[3] <= sc.width

    # a long slot name wraps or shrinks and stays inside its picture
    layout = SlotLayout("deck", 120.0, 60.0, [Slot("TubeRack50ML_WellNames_0001_with_a_long_tail", 60.0, 30.0, 30.0, 30.0)])
    sc = scene(layout)
    cap = filter(p -> p.role === :caption, sc.prims)
    @test !isempty(cap) && all(p -> bounds(p)[1] >= 0 && bounds(p)[3] <= sc.width, cap)

    # the names of nested cells sit inside their cells
    nested = SlotLayout("deck", 100.0, 60.0, [Slot("Rack", 50.0, 30.0, 80.0, 40.0; pad = 0.0,
        inner = [Slot("A1", -20.0, 0.0, 30.0, 30.0; shape = :circle), Slot("A2", 20.0, 0.0, 30.0, 30.0; shape = :circle)])])
    sc = scene(nested)
    for p in filter(p -> p.role === :caption && p.ref != "Rack", sc.prims)
        slot = find_slot(nested, split(p.ref, "/"))
        @test abs(p.x - (6.0 + slot[2])) < 1e-9 && abs(p.y - (6.0 + 8.0 + slot[3])) < slot[1].h / 2
    end
end

@testset "readable names, slot labels and sockets" begin
    @test display_name("TubeRack50ML_WellNames_0001") == "Tube Rack 50 mL 1"
    @test display_name("input_stack") == "Input Stack"
    @test display_name("Bottle1L") == "Bottle 1 L"
    @test display_name("A12") == "A12"
    @test display_name("LC3") == "LC3"

    layout = SlotLayout("deck", 120.0, 60.0, [Slot("input_stack", 60.0, 30.0, 40.0, 30.0; label = "Input Stack")])
    cap = only(filter(p -> p.role === :caption, scene(layout).prims))
    @test cap.text == "Input Stack"

    sc = grid_scene(WellGrid(2, 3; shape = :circle, well = 20.0, pitch = 30.0, slotted = true, socket = (24.0, 24.0)))
    @test count(p -> p.role === :socket, sc.prims) == 6
    @test !any(p -> p.role === :socket, grid_scene(WellGrid(2, 3; shape = :circle, well = 20.0, pitch = 30.0, slotted = true)).prims)
end

@testset "arrange, scatter and files" begin
    g = WellGrid(2, 3)
    a, b = grid_scene(g; title = "a"), grid_scene(g; title = "b")
    both = arrange([a, b]; title = "Both")
    @test both.width >= a.width + b.width && both.height >= a.height
    @test all(_inside(bounds(p), (0, 0, both.width, both.height)) for p in both.prims)
    @test Set(p.ref for p in both.prims if p.role === :well) == Set(string(i, ":", n) for i in 1:2 for n in ("A1", "A2", "A3", "B1", "B2", "B3"))
    four = arrange([a, b, a, b]; columns = 2)
    @test four.height > a.height + 5
    @test_throws ArgumentError arrange(CHESSRendering.Scene[])

    sc = scatter_scene(["positive", "negative", "run"], [1, 2, 3, 3], [10.0, 2.0, 5.0, 6.0]; colors = ["#66c2a5", "#fc8d62", "#8da0cb", "#8da0cb"], ytitle = "Signal")
    pts = [p for p in sc.prims if p.role === :point]
    panel = only(p for p in sc.prims if p.role === :panel)
    @test length(pts) == 4 && all(_inside(bounds(p), bounds(panel)) for p in pts)
    @test pts[1].cy < pts[2].cy                      # a larger value sits higher
    @test pts[1].cx < pts[2].cx < pts[3].cx
    @test_throws DimensionMismatch scatter_scene(["a"], [1, 1], [1.0])

    mktemp() do path, io
        close(io)
        @test write_svg(path, sc) == path
        @test startswith(read(path, String), "<svg ")
    end
end
