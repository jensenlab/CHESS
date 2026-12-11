using Pourfecto, CHESSCore, Unitful, SCIP, CSV, DataFrames

@testset "effective_capacity matches what each compiler uses" begin
    target = [build_location(loc"WP96")]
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
        con = build_location(loc"Conical50",nm)
        deposit!(children(con)[1],3u"g"*sol + 15u"ml"*water)
        push!(sources,con)
    end
    con = build_location(loc"Conical50","water")
    deposit!(children(con)[1],15u"ml"*water)
    push!(sources,con)
    plate = build_location(loc"WP96")
    for row in 1:8, col in 1:12
        plate[row,col].stock = row*u"mg"*A + col*u"mg"*B + 200u"µl"*water
    end
    # these tests compare the compiled files with the schedule, whatever its quality, so a short time limit is enough
    pc = pourfecto(sources,[plate],["tempest"];solver_timelimit=5)
    routes = count(>(0.0),Pourfecto.transfers_by_config(pc)[1])

    mktempdir() do dir
        Pourfecto.compile(dir,pc)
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

@testset "Cobra compiles the scheduled shots" begin
    water = string_to_component("water",Liquid)
    reagents = [string_to_component("R$i",Solid) for i in 1:8]
    source = build_location(loc"DeepWP96")
    for (r,reagent) in enumerate(reagents)
        source[r,1].stock = 2u"ml"*water + 2u"g"*reagent
        source[r,2].stock = 2u"ml"*water
    end
    plate = build_location(loc"WP96")
    for (i,well) in enumerate([plate[r,c] for c in 1:12 for r in 1:8]) # column by column
        well.stock = (i <= 40 ? 150 : 20)u"µL"*water
        for (r,reagent) in enumerate(reagents)
            (i + r) % 3 == 0 && (well.stock += (i % 3 == 0 ? 30 : 5)u"mg"*reagent)
        end
    end

    cobra = configurations["cobra"]
    old_path = cobra.settings["cobra_path"]
    cobra.settings["cobra_path"] = "C:\\Cobra\\"
    try
        compiled_dispenses(pc) = mktempdir() do dir
            Pourfecto.compile(dir,pc)
            n = 0
            for (root,_,files) in walkdir(dir), f in files
                occursin(r"^DispenseFile.*\.csv$",f) || continue
                n += count(>(0),Matrix(CSV.read(joinpath(root,f),DataFrame;header=false)))
            end
            return n
        end
        cap = Pourfecto.settings(cobra)["maxShot"]

        # one dispense per maxShot slice of each route's flow (rounded up), however the pass is cut
        pc = pourfecto([source],[plate],["cobra"];solver_timelimit=10)
        flows = filter(>(0.0),vec(Pourfecto.transfers_by_config(pc)[1]))
        @test compiled_dispenses(pc) == sum(ceil(Int,q / cap - 1e-9) for q in flows)

        # with min_shots the compiled dispenses never exceed the counted shots
        pc = pourfecto([source],[plate],["cobra"];objective=["min_cost_flow","min_shots"],solver_timelimit=10)
        @test compiled_dispenses(pc) <= round(Int,sum(Pourfecto.get_pourfecto_solution_variable(pc,:shotsN)))
    finally
        cobra.settings["cobra_path"] = old_path
    end
end

@testset "aspirate-side effective_capacity carries the padding" begin
    source = [build_location(loc"DeepWP96")]
    anode(key) = first(Pourfecto.compute_flow_nodes(Pourfecto.AspNode,[configurations[key]],source))
    # Nimbus: no padding, only the load reserve, so the same 979.94 µL as the dispense side
    @test Pourfecto.effective_capacity(anode("nimbus")) ≈ 979.94
    # Cobra: it draws deadPad (1.125) times what it delivers, so an 800 µL aspiration delivers 800 / 1.125
    @test Pourfecto.effective_capacity(anode("cobra")) ≈ 800 / 1.125
    @test Pourfecto.effective_capacity(anode("cobra")) > Pourfecto.settings(configurations["cobra"])["maxShot"] # the per-shot limit is a dispense-side limit
end
