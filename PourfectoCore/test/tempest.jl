using PourfectoCore, CHESSCore, Unitful, DataFrames, Test

@testset "Tempest design conversion" begin
    tempest = PourfectoCore.configurations["tempest_default"]
    input_slots, output_stack = PourfectoCore.deck(tempest)[1], PourfectoCore.deck(tempest)[2]
    sources = [build_location(loc"Conical50","tempest_a"),build_location(loc"Bottle1L","tempest_b")]
    plate1 = build_location(loc"WP96","tempest_plate1")
    plate2 = build_location(loc"WP96","tempest_plate2")
    slotting = PourfectoCore.SlottingDict(sources[1]=>(input_slots,1),sources[2]=>(input_slots,2),plate1=>(output_stack,1),plate2=>(output_stack,2))

    design1 = DataFrame(zeros(2,96),:auto); design1[1,5] = 10.0; design1[2,96] = 20.0
    design2 = DataFrame(zeros(2,192),:auto); design2[1,5] = 10.0; design2[2,192] = 20.0

    @testset "one plate" begin
        design,names = PourfectoCore.convert_design(design1,sources,[plate1],slotting,tempest)
        @test design == design1
        @test names == ["tempest_a_"*CHESSCore.name(only(children(sources[1]))),"tempest_b_"*CHESSCore.name(only(children(sources[2])))]
    end

    @testset "several plates split the design by plate" begin
        designs,names = PourfectoCore.convert_design(design2,sources,[plate1,plate2],slotting,tempest)
        @test designs isa Vector{DataFrame} && length(designs) == 2
        @test size(designs[1]) == (2,96) && size(designs[2]) == (2,96)
        @test designs[1][1,5] == 10.0 && designs[2][2,96] == 20.0
        @test sum(Matrix(designs[1])) == 10.0 && sum(Matrix(designs[2])) == 20.0
        @test length(names) == 2
    end

    @testset "labware that its slot cannot use" begin
        # the output stack only dispenses: a source slotted there cannot be aspirated from
        bad_source = PourfectoCore.SlottingDict(sources[1]=>(output_stack,1),sources[2]=>(input_slots,2),plate1=>(output_stack,2))
        err = @test_throws ErrorException PourfectoCore.convert_design(design1,sources,[plate1],bad_source,tempest)
        @test occursin("cannot be used as a source in its slotted location",err.value.msg)
        # and the input slots only aspirate
        bad_target = PourfectoCore.SlottingDict(sources[1]=>(input_slots,1),sources[2]=>(input_slots,2),plate1=>(input_slots,3))
        err = @test_throws ErrorException PourfectoCore.convert_design(design1,sources,[plate1],bad_target,tempest)
        @test occursin("cannot be used as a target in its slotted location",err.value.msg)
    end

    @testset "dispense file of one plate" begin
        mktempdir() do dir
            out = joinpath(dir,"protocol")
            PourfectoCore.write_instrument_files(out,design1,sources,[plate1],tempest,slotting)
            file = joinpath(out,"protocol.dl.txt")
            @test isfile(file)
            lines = split(read(file,String),"\r\n")
            @test startswith(lines[1],"Version")
            @test any(startswith("Reagent Name"),lines)
            @test count(startswith("Reagent Name"),lines) == 2 # one block of 8 rows for each source
            @test !isfile(joinpath(out,"protocol.mdl.txt"))
        end
    end
end
