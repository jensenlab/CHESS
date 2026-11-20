using Pourfecto, CHESSCore, CHESSProtocols, Unitful

@testset "CHESSProtocols: a Pourcast as a pourcast step" begin
    nacl = string_to_component("NaCl", Solid)
    water = string_to_component("water", Liquid)
    function filled(name, kind, stock)
        l = build_location(location_kinds[kind], name)
        children(l)[1].stock = stock
        return l
    end
    powder = filled("powder_nacl", :Conical50, 100u"g" * nacl)
    wat = filled("water", :Bottle1L, 900u"mL" * water)
    wanted = filled("stock", :Bottle1L, 5u"g" * nacl + 400u"mL" * water)
    # A Pourcast with a given transfer matrix (rows are sources, columns targets), as a solved schedule would hold:
    # 5000 mg of powder and 400000 µL of water into the one target.
    sources = [stock(children(powder)[1]), stock(children(wat)[1])]
    targets = [stock(children(wanted)[1])]
    pc = Pourcast(sources, targets, [powder, wat], [wanted], Pourfecto.Configuration[],
                  Pourfecto.ParameterDict(:min_vol_threshold => 0.1), Dict{Symbol,Any}(:V => reshape([5000.0, 400000.0], 2, 1)), 0.0)

    ts = CHESSProtocols.pourcast_transfers(pc)
    @test length(ts) == 2
    @test [t.source.role for t in ts] == ["powder_nacl", "water"] && all(t.destination.role == "stock" for t in ts)
    @test all(length(t.source.path) == 1 && length(t.destination.path) == 1 for t in ts)
    @test ts[1].quantity ≈ 5000u"mg" && ts[2].quantity ≈ 400_000u"µL"
    # an amount of zero is not a transfer
    zero_pc = Pourcast(sources, targets, [powder, wat], [wanted], Pourfecto.Configuration[],
                       Pourfecto.ParameterDict(:min_vol_threshold => 0.1), Dict{Symbol,Any}(:V => reshape([0.0, 400000.0], 2, 1)), 0.0)
    @test [t.source.role for t in CHESSProtocols.pourcast_transfers(zero_pc)] == ["water"]
    # labware that do not match the stocks cannot be mapped to wells
    odd = Pourcast(sources, targets, [powder], [wanted], Pourfecto.Configuration[],
                   Pourfecto.ParameterDict(:min_vol_threshold => 0.1), Dict{Symbol,Any}(:V => reshape([5000.0, 400000.0], 2, 1)), 0.0)
    @test_throws CHESSProtocols.StepError CHESSProtocols.pourcast_transfers(odd)

    # the same transfers, applied to an empty target through a protocol step
    CHESSProtocols.clear_pourcasts!()
    register_pourcast!("nacl stock", pc)
    roles = Dict("powder_nacl" => powder, "water" => wat, "stock" => build_location(location_kinds[:Bottle1L], "stock"))
    c = CHESSProtocols.compile(Protocol("cast", [Step("cast", "pourcast", 1, Dict{String,Any}("cast" => "nacl stock"))]; roles = collect(keys(roles))),
                               MemoryTarget(roles))
    @test succeeded(c)
    @test count(i -> i.kind === :transfer, instructions(c.target)) == 2
    @test volume_estimate(stock(roles["stock"][1, 1])) ≈ 400u"mL" rtol = 1e-2
    @test concentration(stock(roles["stock"][1, 1]), nacl) ≈ 5u"g" / 400u"mL" rtol = 1e-2
    CHESSProtocols.clear_pourcasts!()
end
