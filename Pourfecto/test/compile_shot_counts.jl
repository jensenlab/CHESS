using Pourfecto, CHESSCore, Unitful, SCIP, CSV, DataFrames

@testset "effective_capacity matches what each compiler uses" begin
    target = [build_location(location_kinds[:WP96])]
    node(key) = first(Pourfecto.compute_flow_nodes(Pourfecto.DispNode,[configurations[key]],target))

    # the Mantis and Tempest compilers write one volume per well pair and never split it
    @test Pourfecto.effective_capacity(node("tempest")) == Pourfecto.maximum_shot(node("tempest"))
    @test Pourfecto.effective_capacity(node("mantis")) == Pourfecto.maximum_shot(node("mantis"))

    # the Cobra compiler splits at the maxShot setting, not at the piston limit
    cobra = configurations["cobra"]
    @test Pourfecto.effective_capacity(node("cobra")) == Pourfecto.settings(cobra)["maxShot"]
    @test Pourfecto.effective_capacity(node("cobra")) < Pourfecto.maximum_shot(node("cobra"))
    old = Pourfecto.settings(cobra)["maxShot"]
    try
        Pourfecto.settings(cobra)["maxShot"] = 25
        @test Pourfecto.effective_capacity(node("cobra")) == 25
    finally
        Pourfecto.settings(cobra)["maxShot"] = old
    end
end

@testset "Tempest compiles one dispense per scheduled route" begin
    A = string_to_component("A",Solid)
    B = string_to_component("B",Solid)
    water = string_to_component("water",Liquid)
    sources = Labware[]
    for (nm,sol) in (("A",A),("B",B))
        con = build_location(location_kinds[:Conical15],nm)
        deposit!(children(con)[1],3u"g"*sol + 15u"ml"*water)
        push!(sources,con)
    end
    con = build_location(location_kinds[:Conical50],"water")
    deposit!(children(con)[1],15u"ml"*water)
    push!(sources,con)
    plate = build_location(location_kinds[:WP96])
    for row in 1:8, col in 1:12
        children(plate)[row,col].stock = row*u"mg"*A + col*u"mg"*B + 200u"µl"*water
    end
    pc = pourfecto(sources,[plate],["tempest"])
    routes = count(>(0.0),Pourfecto.transfers_by_config(pc)[1])

    mktempdir() do dir
        compile(dir,pc)
        dispenses = 0
        for (root,_,files) in walkdir(dir), f in files
            endswith(f,".dl.txt") || continue
            for line in eachline(joinpath(root,f))
                occursin(':',line) && continue
                dispenses += count(v -> something(tryparse(Float64,v),0.0) > 0, split(strip(line),'\t'))
            end
        end
        @test dispenses == routes
    end
end
