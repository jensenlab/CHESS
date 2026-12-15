using PourfectoCore, CHESSCore, Unitful, DataFrames
# The compilers validate the design and the slotting before writing files; each check must raise an ArgumentError.
@testset "slotting and design validation raise" begin
    source = build_location(loc"Conical50","validation_source")
    target = build_location(loc"DeepWP96","validation_target")
    sources, targets = Labware[source], Labware[target]
    nimbus = PourfectoCore.configurations["nimbus_default"]
    slotting = PourfectoCore.slotting_greedy(vcat(sources,targets),nimbus)
    design = DataFrame(zeros(length(source),length(target)),:auto)
    dir = mktempdir()

    @testset "a design that does not match the labware" begin
        small = DataFrame(zeros(length(source),length(target)-1),:auto)
        @test_throws ArgumentError PourfectoCore.write_instrument_files(dir,small,sources,targets,nimbus,slotting)
    end

    @testset "an unslotted labware" begin
        partial = PourfectoCore.SlottingDict(k=>v for (k,v) in slotting if k !== target)
        @test_throws ArgumentError PourfectoCore.write_instrument_files(dir,design,sources,targets,nimbus,partial)
    end

    @testset "two labware in one slot" begin
        shared = PourfectoCore.SlottingDict(k=>first(values(slotting)) for k in keys(slotting))
        @test_throws ArgumentError PourfectoCore.write_instrument_files(dir,design,sources,targets,nimbus,shared)
    end

    @testset "a deck position that is not on the instrument's deck" begin
        # a Tempest deck position is not on the Nimbus deck
        foreign = PourfectoCore.deck(PourfectoCore.configurations["tempest_default"])[1]
        off_deck = PourfectoCore.SlottingDict(k=>(foreign,1) for k in keys(slotting))
        @test_throws ArgumentError PourfectoCore.convert_design(design,sources,targets,off_deck,nimbus)
        mantis = PourfectoCore.configurations["mantis_default"]
        @test_throws ArgumentError PourfectoCore.convert_design(design,sources,targets,off_deck,mantis)
        tempest = PourfectoCore.configurations["tempest_default"]
        @test_throws ArgumentError PourfectoCore.convert_design(design,sources,targets,PourfectoCore.SlottingDict(k=>(PourfectoCore.deck(nimbus)[1],1) for k in keys(slotting)),tempest)
    end
    @testset "Cobra design checks" begin
        # a Cobra protocol needs the cobra_path setting, then a design that fits the plates
        cobra = PourfectoCore.configurations["cobra_default"]
        cobra_source = build_location(loc"DeepWP96","cobra_validation_source")
        cobra_target = build_location(loc"WP96","cobra_validation_target")
        old_path = get(cobra.settings,"cobra_path",nothing) # the run settings hold no path
        try
            cobra.settings["cobra_path"] = nothing
            ok = DataFrame(zeros(length(cobra_target),2),:auto)
            @test_throws ArgumentError PourfectoCore.design_to_protocols(dir,ok,cobra_source,cobra_target,cobra)
            cobra.settings["cobra_path"] = "C:\\Cobra\\"
            short = DataFrame(zeros(length(cobra_target)-4,2),:auto)
            @test_throws ErrorException PourfectoCore.design_to_protocols(dir,short,cobra_source,cobra_target,cobra)
            wide = DataFrame(zeros(length(cobra_target),length(cobra_source)+1),:auto)
            @test_throws ErrorException PourfectoCore.design_to_protocols(dir,wide,cobra_source,cobra_target,cobra)
        finally
            isnothing(old_path) ? delete!(cobra.settings,"cobra_path") : (cobra.settings["cobra_path"] = old_path)
        end
        # The multiple-of-four row check cannot be reached: every registered plate kind has a well count divisible by 4.
    end
end

@testset "sub-threshold transfers are reported" begin
    V = [0.0 0.0013; 5.0 0.0]
    params = PourfectoCore.ParameterDict()
    params[:min_vol_threshold] = 0.1
    params[:quiet] = false
    @test_logs (:warn,r"1 planned transfers are smaller than min_vol_threshold") @test PourfectoCore.warn_subthreshold_transfers(V,params) == 1
    params[:quiet] = true
    @test_logs @test PourfectoCore.warn_subthreshold_transfers(V,params) == 1
    params[:quiet] = false
    @test_logs @test PourfectoCore.warn_subthreshold_transfers([0.0 0.0; 5.0 0.0],params) == 0
end
