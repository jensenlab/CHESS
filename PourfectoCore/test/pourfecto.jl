using PourfectoCore, CHESSCore, Unitful, CSV, DataFrames, JSON, Test

@testset "pourfecto with a directory" begin
    water = string_to_component("water",Liquid)
    src = build_location(loc"Conical50","dir_source"); deposit!(children(src)[1],50u"ml"*water)
    tgt = build_location(loc"DeepWP96","dir_target")
    for i in 1:3; children(tgt)[i].stock = 200u"µL"*water; end

    @testset "writes the protocol into a new directory" begin
        mktempdir() do dir
            out = joinpath(dir,"run")
            pc = pourfecto(out,[src],[tgt],["nimbus_default"];solver_timelimit=5)
            @test pc isa Pourcast
            @test isdir(out) && isfile(joinpath(out,"pourcast.json"))
            @test !isfile(joinpath(out,"solution_quality_report.csv"))
        end
    end

    @testset "a plan that fails quality control is reported, not compiled" begin
        mktempdir() do dir
            out = joinpath(dir,"failed")
            # no slack can be below a negative tolerance, so every entry is flagged
            err = @test_throws ErrorException pourfecto(out,[src],[tgt],["nimbus_default"];solver_timelimit=5,solution_tolerance=-1.0)
            @test occursin("Pourcast failed quality control. Aborting compile and reporting errors to $out",err.value.msg)
            @test isfile(joinpath(out,"solution_quality_report.csv"))
            @test isfile(joinpath(out,"pourcast.json"))
            report = CSV.read(joinpath(out,"solution_quality_report.csv"),DataFrame)
            @test names(report) == ["stock","chemical_index","chemical","slack_value","tolerance"]
            @test nrow(report) > 0 && all(report.tolerance .== -1.0)
            @test all(report.chemical .== "water")
            @test !isdir(joinpath(out,"target_plate_images")) # compile did not run
        end
    end
end
