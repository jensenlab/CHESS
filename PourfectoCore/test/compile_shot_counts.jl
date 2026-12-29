using PourfectoCore, CHESSCore, Unitful, SCIP, CSV, DataFrames

@testset "effective_capacity matches what each compiler uses" begin
    target = [build_location(loc"WP96")]
    node(key) = first(PourfectoCore.compute_flow_nodes(PourfectoCore.DispNode,[configurations[key]],target))

    # the Mantis and Tempest compilers write one volume per well pair and never split it
    @test PourfectoCore.effective_capacity(node("tempest_default")) == PourfectoCore.maximum_shot(node("tempest_default"))
    @test PourfectoCore.effective_capacity(node("mantis_default")) == PourfectoCore.maximum_shot(node("mantis_default"))

    # the Cobra compiler splits at the maxShot setting, not at the piston limit
    cobra = configurations["cobra_default"]
    @test PourfectoCore.effective_capacity(node("cobra_default")) == PourfectoCore.settings(cobra)["maxShot"]
    @test PourfectoCore.effective_capacity(node("cobra_default")) < PourfectoCore.maximum_shot(node("cobra_default"))
    old = PourfectoCore.settings(cobra)["maxShot"]
    try
        PourfectoCore.settings(cobra)["maxShot"] = 25
        @test PourfectoCore.effective_capacity(node("cobra_default")) == 25
    finally
        PourfectoCore.settings(cobra)["maxShot"] = old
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
    pc = pourfecto(sources,[plate],["tempest_default"];solver_timelimit=5)
    routes = count(>(0.0),PourfectoCore.transfers_by_config(pc)[1])

    mktempdir() do dir
        PourfectoCore.compile(dir,pc)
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

    cobra = configurations["cobra_default"]
    old_path = get(cobra.settings,"cobra_path",nothing) # the run settings hold no path
    cobra.settings["cobra_path"] = "C:\\Cobra\\"
    try
        # the number of dispenses and the volume dispensed, summed over the compiled DispenseFiles
        compiled(pc) = mktempdir() do dir
            PourfectoCore.compile(dir,pc)
            n, volume = 0, 0.0
            for (root,_,files) in walkdir(dir), f in files
                occursin(r"^DispenseFile.*\.csv$",f) || continue
                m = Matrix(CSV.read(joinpath(root,f),DataFrame;header=false))
                n += count(>(0),m)
                volume += sum(m)
            end
            return n, volume
        end
        cap = PourfectoCore.settings(cobra)["maxShot"]

        # every flow is dispensed in full, in slices of at most maxShot: at least one dispense per slice of each flow, and
        # more where a slice is cut at the end of a pass (the cuts depend on which solution the solver returns)
        function check_compiled(pc)
            flows = filter(>(0.0),vec(PourfectoCore.transfers_by_config(pc)[1]))
            n, volume = compiled(pc)
            @test n >= sum(ceil(Int,q / cap - 1e-9) for q in flows)
            @test volume ≈ sum(flows) rtol = 1e-6
        end
        check_compiled(pourfecto([source],[plate],["cobra_default"];solver_timelimit=10))

        # a flow that is a whole number of shots plus the residue of a solver's tolerance adds no shot
        design = DataFrame(zeros(96,4),:auto)
        design[1,1] = 2cap + 1e-7
        design[2,1] = cap + 5e-7
        mktempdir() do dir
            PourfectoCore.design_to_protocols(dir,design,source,plate,cobra)
            n = 0
            for f in readdir(dir;join=true)
                occursin(r"DispenseFile.*\.csv$",f) && (n += count(>(0),Matrix(CSV.read(f,DataFrame;header=false))))
            end
            @test n == 3
        end

        # the min_shots objective changes which flows are chosen, not how a flow is compiled
        pc = pourfecto([source],[plate],["cobra_default"];objective=["min_cost_flow","min_shots"],solver_timelimit=10)
        check_compiled(pc)
        @test sum(PourfectoCore.get_pourfecto_solution_variable(pc,:shotsN)) > 0
    finally
        isnothing(old_path) ? delete!(cobra.settings,"cobra_path") : (cobra.settings["cobra_path"] = old_path)
    end
end

@testset "aspirate-side effective_capacity carries the padding" begin
    source = [build_location(loc"DeepWP96")]
    anode(key) = first(PourfectoCore.compute_flow_nodes(PourfectoCore.AspNode,[configurations[key]],source))
    # Nimbus: no padding, only the load reserve, so the same 979.94 µL as the dispense side
    @test PourfectoCore.effective_capacity(anode("nimbus_default")) ≈ 979.94
    # Cobra: it draws deadPad (1.125) times what it delivers, so an 800 µL aspiration delivers 800 / 1.125
    @test PourfectoCore.effective_capacity(anode("cobra_default")) ≈ 800 / 1.125
    @test PourfectoCore.effective_capacity(anode("cobra_default")) > PourfectoCore.settings(configurations["cobra_default"])["maxShot"] # the per-shot limit is a dispense-side limit
end
