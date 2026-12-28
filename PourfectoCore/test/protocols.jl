using PourfectoCore, CHESSCore, CHESSProtocols, Unitful

@testset "CHESSProtocols: a Pourcast as a pourcast step" begin
    nacl = string_to_component("NaCl", Solid)
    water = string_to_component("water", Liquid)
    function filled(name, kind, stock)
        l = build_location(CHESSCore.lookup_product(String(kind)), name)
        wells(l)[1].stock = stock
        return l
    end
    powder = filled("powder_nacl", :Conical50, 100u"g" * nacl)
    wat = filled("water", :Bottle1L, 900u"mL" * water)
    wanted = filled("stock", :Bottle1L, 5u"g" * nacl + 400u"mL" * water)
    # A Pourcast with a given transfer matrix (rows are sources, columns targets), as a solved schedule would hold:
    # 5000 mg of powder and 400000 µL of water into the one target.
    sources = [stock(wells(powder)[1]), stock(wells(wat)[1])]
    targets = [stock(wells(wanted)[1])]
    pc = Pourcast(sources, targets, [powder, wat], [wanted], PourfectoCore.Configuration[],
                  PourfectoCore.ParameterDict(:min_vol_threshold => 0.1), Dict{Symbol,Any}(:V => reshape([5000.0, 400000.0], 2, 1)), 0.0)

    ts = CHESSProtocols.pourcast_transfers(pc)
    @test length(ts) == 2
    @test [t.source.role for t in ts] == ["powder_nacl", "water"] && all(t.destination.role == "stock" for t in ts)
    @test all(length(t.source.path) == 1 && length(t.destination.path) == 1 for t in ts)
    @test ts[1].quantity ≈ 5000u"mg" && ts[2].quantity ≈ 400_000u"µL"
    # an amount of zero is not a transfer
    zero_pc = Pourcast(sources, targets, [powder, wat], [wanted], PourfectoCore.Configuration[],
                       PourfectoCore.ParameterDict(:min_vol_threshold => 0.1), Dict{Symbol,Any}(:V => reshape([0.0, 400000.0], 2, 1)), 0.0)
    @test [t.source.role for t in CHESSProtocols.pourcast_transfers(zero_pc)] == ["water"]
    # labware that do not match the stocks cannot be mapped to wells
    odd = Pourcast(sources, targets, [powder], [wanted], PourfectoCore.Configuration[],
                   PourfectoCore.ParameterDict(:min_vol_threshold => 0.1), Dict{Symbol,Any}(:V => reshape([5000.0, 400000.0], 2, 1)), 0.0)
    @test_throws CHESSProtocols.StepError CHESSProtocols.pourcast_transfers(odd)

    # the same transfers, applied to an empty target through a protocol step
    CHESSProtocols.clear_pourcasts!()
    register_pourcast!("nacl stock", pc)
    roles = Dict("powder_nacl" => powder, "water" => wat, "stock" => build_location(loc"Bottle1L", "stock"))
    c = CHESSProtocols.compile(Protocol("cast", [Step("cast", "pourcast", 1, Dict{String,Any}("cast" => "nacl stock"))]; roles = collect(keys(roles))),
                               MemoryTarget(roles))
    @test succeeded(c)
    @test count(i -> i.kind === :transfer, instructions(c.target)) == 2
    @test volume_estimate(stock(roles["stock"][1, 1])) ≈ 400u"mL" rtol = 1e-2
    @test concentration(stock(roles["stock"][1, 1]), nacl) ≈ 5u"g" / 400u"mL" rtol = 1e-2
    CHESSProtocols.clear_pourcasts!()
end

@testset "CHESSProtocols: a solved Pourcast as pourcast steps" begin
    water = string_to_component("water", Liquid)
    nacl = string_to_component("NaCl", Solid)
    src = build_location(loc"DeepWP96", "src")
    for (i, w) in enumerate(wells(src)[1:2])
        w.stock = i == 1 ? 2u"mL" * water : 2u"mL" * water + 20u"mg" * nacl
    end
    tgt = build_location(loc"WP96", "tgt")
    for (i, w) in enumerate(wells(tgt)[1:4])
        w.stock = 100u"µL" * water + (i - 1) * 1u"mg" * nacl
    end
    pc = pourfecto(Labware[src], Labware[tgt], ["cobra_default"]; solver_timelimit = 30)

    handler = build_location(loc"Cobra", "cobra")
    bench = build_location("bench")
    roles = Dict("src" => src, "tgt" => tgt, "cobra" => handler, "bench" => bench)
    steps = CHESSProtocols.pourcast_steps(pc, roles; id_prefix = "t")
    @test !isempty(steps)
    @test all(s -> s.type == "pourcast" && s.params["handler"] == "cobra", steps)
    @test all(s -> !isempty(s.params["loading"]) && !isempty(s.params["transfers"]), steps)
    @test all(m -> m["return_to"] == "bench", Iterators.flatten(s.params["loading"] for s in steps))

    # each loaded labware names its deck position, so the deck can be drawn with the layout of the handler
    @test all(m -> haskey(m, "slot"), Iterators.flatten(s.params["loading"] for s in steps))

    # a handler kind without a role in the lab cannot be resolved
    @test_throws Exception CHESSProtocols.pourcast_steps(pc, Dict("src" => src, "tgt" => tgt, "bench" => bench))
end

@testset "CHESSProtocols functions are extended, not redefined" begin
    @test PourfectoCore.compile === CHESSProtocols.compile
    @test PourfectoCore.pourcast_transfers === CHESSProtocols.pourcast_transfers
    @test PourfectoCore.pourcast_steps === CHESSProtocols.pourcast_steps
    sigs = [m.sig for m in methods(CHESSProtocols.compile)]
    @test any(s -> s <: Tuple{Any,CHESSProtocols.Protocol,Vararg}, sigs)
    @test any(s -> s <: Tuple{Any,AbstractString,PourfectoCore.Pourcast}, sigs)
end
