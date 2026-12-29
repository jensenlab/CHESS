using PourfectoCore, CHESSCore, Unitful, SCIP, DataFrames

@testset "Tempest stacker: several target plates in one protocol" begin
    # the output stack of the Tempest holds 12 plates; one protocol fills several of them

    A = string_to_component("A",Solid)
    water = string_to_component("water",Liquid)
    sources = Labware[]
    con = build_location(loc"Conical50","A")
    deposit!(children(con)[1],3u"g"*A + 15u"ml"*water)
    push!(sources,con)
    for k in 1:2
        con = build_location(loc"Conical50","water$k")
        deposit!(children(con)[1],45u"ml"*water)
        push!(sources,con)
    end

    plates = Labware[]
    for p in 1:3
        plate = build_location(loc"WP96")
        for row in 1:8, col in 1:12
            plate[row,col].stock = (p*row)*u"mg"*A + (100+10*col)*u"µl"*water
        end
        push!(plates,plate)
    end

    pc = pourfecto(sources,plates,["tempest_default"];solver_timelimit=5)
    mktempdir() do dir
        PourfectoCore.compile(dir,pc)
        n_mdl = 0
        for (root,_,files) in walkdir(dir)
            mdl = filter(f -> endswith(f,".mdl.txt"),files)
            isempty(mdl) && continue
            n_mdl += 1
            lines = split(read(joinpath(root,only(mdl)),String),"\r\n")
            @test lines[end] == ""
            lines = lines[1:end-1]
            @test lines[1] == "LP:placeholder_96.pd.txt.pd.txt"
            @test length(lines) == 4
            for (i,l) in enumerate(lines[2:end])
                f = split(l,'\t')
                @test f[1] == "P:$i" && f[2] == "TP:1"
                @test startswith(f[3],"DL:") && endswith(f[3],".dl.txt")
                @test isfile(joinpath(root,f[3][4:end]))
            end
        end
        @test n_mdl == 1
    end
end
