# End to end checks of well order: stocks are put into named wells, the plan is made by `pourfecto` and
# written by `compile`, and the files must name those wells. A design built by hand would not catch a
# disagreement between the order of the design and the order of the well names.

wo_water = string_to_component("water",Liquid)
wo_row_col(r,c) = string('A'+r-1,c)
wo_well(lw,w) = only(CHESSCore.children_named(lw,w))

wo_tube() = (s = build_location(loc"Conical50","wo_water"); wo_well(s,CHESSCore.name(only(children(s)))).stock = 40u"mL"*wo_water; s)
function wo_plate_source(wellnames)
    s = build_location(loc"DeepWP96","wo_source")
    for w in wellnames
        wo_well(s,w).stock = 2u"mL"*wo_water
    end
    return s
end
function wo_target(kind,want)
    t = build_location(kind,"wo_target")
    for (w,v) in want
        wo_well(t,w).stock = (v*u"µL")*wo_water
    end
    return t
end

# wells that move if a plate is read row by row instead of column by column
wo_scattered(scale) = Dict("A3"=>scale,"C1"=>2scale,"B2"=>3scale,"E7"=>4scale,"H12"=>5scale)

function wo_add!(d,k,v)
    v > 0 && (d[k] = get(d,k,0.0)+v)
    return d
end

# destination well => volume and the source names, read back from the files of any instrument
function wo_outputs(dir)
    dest = Dict{String,Float64}()
    srcs = Set{String}()
    matrix!(lines) = for (r,l) in enumerate(lines), (c,v) in enumerate(split(strip(l),'\t'))
        wo_add!(dest,wo_row_col(r,c),parse(Float64,v))
    end
    for (d,_,files) in walkdir(dir), f in files
        path = joinpath(d,f)
        if endswith(f,".dl.txt") # Mantis and Tempest
            lines = readlines(path)
            for (i,l) in enumerate(lines)
                if startswith(l,"Reagent Name")
                    push!(srcs,split(l,'\t')[2]); matrix!(lines[i+3:i+10])
                elseif startswith(l,"Well\t")
                    push!(srcs,split(lines[i-1],'\t')[1]); matrix!(lines[i+1:i+8])
                end
            end
        elseif startswith(f,"DispenseFile") # Cobra volumes
            m = CSV.read(path,DataFrame;header=false)
            for r in 1:nrow(m), c in 1:ncol(m)
                wo_add!(dest,wo_row_col(r,c),m[r,c])
            end
        elseif endswith(f,".xml") # Cobra source position
            x = read(path,String)
            row = match(r"<Row>(.*?)</Row>",x); col = match(r"<Column>(.*?)</Column>",x)
            isnothing(row) || push!(srcs,"$(row[1])$(col[1])")
        elseif endswith(f,".csv") && f != "loading_table.csv" && f != "compile_total.csv"
            df = CSV.read(path,DataFrame)
            if "target_well" in names(df) # transfer table and protocol steps
                for r in eachrow(df)
                    wo_add!(dest,string(r.target_well),"volume" in names(df) ? r.volume : r.amount)
                    push!(srcs,string(r.source_well))
                end
            elseif "Labware Position 1" in names(df) # four-channel Nimbus
                for r in eachrow(df), k in 1:4
                    p = string(r["Labware Position $k"]); p == "None" && continue
                    r.Action == "Dispense" && wo_add!(dest,p,r["Volume $k"])
                    r.Action == "Aspirate" && push!(srcs,p)
                end
            elseif "Labware Position ID" in names(df) # single-channel Nimbus
                for r in eachrow(df)
                    r.Action == "Dispense" && wo_add!(dest,string(r["Labware Position ID"]),r["Volume (uL)"])
                    r.Action == "Aspirate" && push!(srcs,string(r["Labware Position ID"]))
                end
            end
        end
    end
    return dest,srcs
end

function wo_compile(source,target,instrument)
    pc = pourfecto([source],[target],[instrument];solver_timelimit=5)
    return mktempdir() do dir
        PourfectoCore.compile(dir,pc;insert_blowouts=false)
        wo_outputs(dir)
    end
end

wo_matches(dest,want) = keys(dest) == keys(want) && all(isapprox(dest[k],want[k];atol=max(1.0,0.02*want[k])) for k in keys(want))

@testset "Well order" begin
    @testset "design and well names follow stocks" begin
        plate = build_location(loc"DeepWP96","wo_order")
        @test last.(PourfectoCore.well_names(plate))[1:9] == ["A1","B1","C1","D1","E1","F1","G1","H1","A2"]
        @test last.(PourfectoCore.well_names(plate)) == CHESSCore.name.(vec(wells(plate))) == PourfectoCore.labware_well_names(plate).well
    end

    @testset "head positions of the eight-channel heads" begin
        plate = build_location(loc"DeepWP96","wo_heads")
        positions(instrument) = Dict(n.position => Set((w,ch) for (_,w,ch) in PourfectoCore.well_connections(n))
            for n in PourfectoCore.compute_flow_nodes(PourfectoCore.DispNode,[configurations[instrument]],[plate]))
        # vertical: position k is column k, channel 1 at row A
        vertical = positions("eight_channel_vertical_default")
        @test vertical == Dict(c => Set((wo_row_col(r,c),r) for r in 1:8) for c in 1:12)
        # horizontal: the eight channels run along a row, starting at columns 1 to 5
        horizontal = positions("eight_channel_horizontal_default")
        @test horizontal == Dict(r+8offset => Set((wo_row_col(r,offset+ch),ch) for ch in 1:8) for r in 1:8 for offset in 0:4)
    end

    @testset "$instrument" for (instrument,source,kind,want,sources) in [
            ("nimbus_default",wo_tube,loc"DeepWP96",wo_scattered(100.0),nothing),
            ("nimbus_four_channel_default",wo_tube,loc"DeepWP96",wo_scattered(100.0),nothing),
            ("single_channel_default",wo_tube,loc"DeepWP96",wo_scattered(100.0),nothing),
            ("p200_default",wo_tube,loc"DeepWP96",wo_scattered(30.0),nothing),
            ("human",wo_tube,loc"DeepWP96",wo_scattered(2000.0),nothing),
            ("mantis_default",wo_tube,loc"WP96",wo_scattered(5.0),nothing),
            ("tempest_default",wo_tube,loc"WP96",wo_scattered(100.0),nothing),
            ("eight_channel_vertical_default",() -> wo_plate_source([wo_row_col(r,2) for r in 1:8]),loc"DeepWP96",
                Dict(wo_row_col(r,3)=>50.0 for r in 1:8),Set(wo_row_col(r,2) for r in 1:8)),
            ("eight_channel_horizontal_default",() -> wo_plate_source([wo_row_col(2,c) for c in 1:8]),loc"DeepWP96",
                Dict(wo_row_col(3,c)=>50.0 for c in 3:10),Set(wo_row_col(2,c) for c in 1:8)),
            ("plate_master_default",() -> wo_plate_source([wo_row_col(r,c) for r in 1:8 for c in 1:12]),loc"DeepWP96",
                Dict(wo_row_col(r,c)=>50.0 for r in 1:8 for c in 1:12),Set(wo_row_col(r,c) for r in 1:8 for c in 1:12)),
            # the Cobra aspirates with rows A and E, four channels apart
            ("cobra_default",() -> wo_plate_source(["E2"]),loc"WP96",wo_scattered(5.0),Set(["E2"])),
        ]
        cobra_settings = configurations["cobra_default"].settings
        cobra_path = get(cobra_settings,"cobra_path",nothing) # the run settings hold no path
        configurations["cobra_default"].settings["cobra_path"] = "C:\\Cobra\\"
        try
            dest,srcs = wo_compile(source(),wo_target(kind,want),instrument)
            @test wo_matches(dest,want)
            isnothing(sources) || @test srcs == sources
        finally
            isnothing(cobra_path) ? delete!(cobra_settings,"cobra_path") : (cobra_settings["cobra_path"] = cobra_path)
        end
    end

    @testset "multi-well source of $instrument" for instrument in ["nimbus_default","nimbus_four_channel_default"]
        # the deck has no room for a second plate, so the target is a tube, written as its rack slot
        dest,srcs = wo_compile(wo_plate_source(["C2"]),wo_target(loc"Conical50",Dict(CHESSCore.name(only(children(wo_tube())))=>500.0)),instrument)
        @test collect(values(dest)) ≈ [500.0]
        @test srcs == Set(["C2"])
    end

    @testset "ready planners on a pourfecto plan" begin
        source = wo_tube()
        target = wo_target(loc"DeepWP96",wo_scattered(100.0))
        config = configurations["nimbus_default"]
        pc = pourfecto([source],[target],["nimbus_default"];solver_timelimit=5)
        design = only(PourfectoCore.transfers_by_config(pc))
        actions = PourfectoCore.plan_single_channel(design,[source],[target],config)
        written = Dict{String,Float64}()
        for row in eachrow(actions[(actions.kind .== :dispense) .& (actions.labware .== "wo_target"),:])
            wo_add!(written,row.well,row.volume)
        end
        @test wo_matches(written,wo_scattered(100.0))
    end
end
