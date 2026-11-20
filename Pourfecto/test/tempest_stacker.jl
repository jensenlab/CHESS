using Pourfecto, CHESSCore, Unitful, SCIP, DataFrames

@testset "Tempest stacker: several target plates in one protocol" begin
    @test Pourfecto.TEMPEST_STACK_CAPACITY == 12
    @test Pourfecto.tempest_main.slots == (1,12)

    A = string_to_component("A",Solid)
    water = string_to_component("water",Liquid)
    sources = Labware[]
    con = build_location(location_kinds[:Conical15],"A")
    deposit!(children(con)[1],3u"g"*A + 15u"ml"*water)
    push!(sources,con)
    for k in 1:2
        con = build_location(location_kinds[:Conical50],"water$k")
        deposit!(children(con)[1],45u"ml"*water)
        push!(sources,con)
    end

    plates = Labware[]
    for p in 1:3
        plate = build_location(location_kinds[:WP96])
        for row in 1:8, col in 1:12
            children(plate)[row,col].stock = (p*row)*u"mg"*A + (100+10*col)*u"µl"*water
        end
        push!(plates,plate)
    end

    pc = pourfecto(sources,plates,["tempest"])
    mktempdir() do dir
        compile(dir,pc)
        for (root,_,files) in walkdir(dir)
            mdl = filter(f -> endswith(f,".mdl.txt"),files)
            isempty(mdl) && continue
            lines = split(read(joinpath(root,only(mdl)),String),"\r\n")
            @test lines[end] == ""
            lines = lines[1:end-1]
            @test lines[1] == "LP:PT3-96-Assay.pd.txt.pd.txt"
            @test length(lines) == 4
            for (i,l) in enumerate(lines[2:end])
                f = split(l,'\t')
                @test f[1] == "P:$i" && f[2] == "TP:1"
                @test startswith(f[3],"DL:") && endswith(f[3],".dl.txt")
                @test isfile(joinpath(root,f[3][4:end]))
            end
        end
    end
end
