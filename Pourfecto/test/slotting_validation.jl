using Pourfecto, CHESSCore, Unitful, DataFrames
# The compilers validate the design and the slotting before writing files; each check must raise an ArgumentError.
@testset "slotting and design validation raise" begin
    source = build_location(location_kinds[:Conical50],"validation_source")
    target = build_location(location_kinds[:DeepWP96],"validation_target")
    sources, targets = Labware[source], Labware[target]
    nimbus = Pourfecto.configurations["nimbus"]
    slotting = Pourfecto.slotting_greedy(vcat(sources,targets),nimbus)
    design = DataFrame(zeros(length(source),length(target)),:auto)
    dir = mktempdir()

    @testset "a design that does not match the labware" begin
        small = DataFrame(zeros(length(source),length(target)-1),:auto)
        @test_throws ArgumentError Pourfecto.write_instrument_files(dir,small,sources,targets,nimbus,slotting)
    end

    @testset "an unslotted labware" begin
        partial = Pourfecto.SlottingDict(k=>v for (k,v) in slotting if k !== target)
        @test_throws ArgumentError Pourfecto.write_instrument_files(dir,design,sources,targets,nimbus,partial)
    end

    @testset "two labware in one slot" begin
        shared = Pourfecto.SlottingDict(k=>first(values(slotting)) for k in keys(slotting))
        @test_throws ArgumentError Pourfecto.write_instrument_files(dir,design,sources,targets,nimbus,shared)
    end

    @testset "a deck position that is not on the instrument's deck" begin
        # a Tempest deck position is not on the Nimbus deck
        foreign = Pourfecto.deck(Pourfecto.configurations["tempest"])[1]
        off_deck = Pourfecto.SlottingDict(k=>(foreign,1) for k in keys(slotting))
        @test_throws ArgumentError Pourfecto.convert_design(design,sources,targets,off_deck,nimbus)
        mantis = Pourfecto.configurations["mantis"]
        @test_throws ArgumentError Pourfecto.convert_design(design,sources,targets,off_deck,mantis)
        tempest = Pourfecto.configurations["tempest"]
        @test_throws ArgumentError Pourfecto.convert_design(design,sources,targets,Pourfecto.SlottingDict(k=>(Pourfecto.deck(nimbus)[1],1) for k in keys(slotting)),tempest)
    end
end
