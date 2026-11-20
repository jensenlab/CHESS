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
    @testset "Cobra design checks" begin
        # a Cobra protocol needs the cobra_path setting, then a design that fits the plates
        cobra = Pourfecto.configurations["cobra"]
        cobra_source = build_location(location_kinds[:DeepWP96],"cobra_validation_source")
        cobra_target = build_location(location_kinds[:WP96],"cobra_validation_target")
        old_path = cobra.settings["cobra_path"]
        try
            cobra.settings["cobra_path"] = nothing
            ok = DataFrame(zeros(length(cobra_target),2),:auto)
            @test_throws ArgumentError Pourfecto.design_to_protocols(dir,ok,cobra_source,cobra_target,cobra)
            cobra.settings["cobra_path"] = "C:\\Cobra\\"
            short = DataFrame(zeros(length(cobra_target)-4,2),:auto)
            @test_throws ErrorException Pourfecto.design_to_protocols(dir,short,cobra_source,cobra_target,cobra)
            wide = DataFrame(zeros(length(cobra_target),length(cobra_source)+1),:auto)
            @test_throws ErrorException Pourfecto.design_to_protocols(dir,wide,cobra_source,cobra_target,cobra)
        finally
            cobra.settings["cobra_path"] = old_path
        end
        # The multiple-of-four row check cannot be reached: every registered plate kind has a well count divisible by 4.
    end
end

@testset "sub-threshold transfers are reported" begin
    V = [0.0 0.0013; 5.0 0.0]
    params = Pourfecto.ParameterDict()
    params[:min_vol_threshold] = 0.1
    params[:quiet] = false
    @test_logs (:warn,r"1 planned transfers are smaller than min_vol_threshold") @test Pourfecto.warn_subthreshold_transfers(V,params) == 1
    params[:quiet] = true
    @test_logs @test Pourfecto.warn_subthreshold_transfers(V,params) == 1
    params[:quiet] = false
    @test_logs @test Pourfecto.warn_subthreshold_transfers([0.0 0.0; 5.0 0.0],params) == 0
end
