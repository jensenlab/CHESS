using PourfectoCore, CHESSCore, Unitful, DataFrames, CSV, Preferences, Test
using PourfectoCore.TestUtils

# The compilers of the individual instruments validate the labware they are given and its slotting.
@testset "Instrument compilers" begin
    @testset "Mantis convert_design" begin
        mantis = PourfectoCore.configurations["mantis_default"]
        position(name) = only(filter(p -> p.name == name,PourfectoCore.deck(mantis)))
        main, lc3 = position("Main"), position("LC3")
        src = build_location(loc"Conical15","mantis_source")
        tgt1 = build_location(loc"WP96","mantis_target1")
        tgt2 = build_location(loc"WP96","mantis_target2")
        design = DataFrame(zeros(1,96),:auto); design[1,7] = 5.0
        ok = PourfectoCore.SlottingDict(src=>(lc3,1),tgt1=>(main,1))

        out,names = PourfectoCore.convert_design(design,[src],[tgt1],ok,mantis)
        @test out == design
        @test names == ["mantis_source_"*CHESSCore.name(only(children(src)))]

        # the LC3 position only aspirates and Main only dispenses
        swapped = PourfectoCore.SlottingDict(src=>(main,1),tgt1=>(main,2))
        err = @test_throws ErrorException PourfectoCore.convert_design(design,[src],[tgt1],swapped,mantis)
        @test occursin("mantis_source cannot be used as a source in its slotted location",err.value.msg)
        err = @test_throws ErrorException PourfectoCore.convert_design(design,[src],[tgt1],PourfectoCore.SlottingDict(src=>(lc3,1),tgt1=>(lc3,2)),mantis)
        @test occursin("mantis_target1 cannot be used as a target in its slotted location",err.value.msg)

        # one target plate at a time
        two = DataFrame(zeros(1,192),:auto)
        err = @test_throws ErrorException PourfectoCore.convert_design(two,[src],[tgt1,tgt2],PourfectoCore.SlottingDict(src=>(lc3,1),tgt1=>(main,1),tgt2=>(main,2)),mantis)
        @test occursin("Mantis only supports a single target labware",err.value.msg)
    end

    @testset "Nimbus convert_design names the wells the design reads" begin
        nimbus = PourfectoCore.configurations["nimbus_default"]
        water = string_to_component("water",Liquid)
        # design rows and columns follow `stocks(labware)`, so the indices are taken from where stocks put in
        # known wells turn up
        function design_index(lw,row,col)
            lw[row,col].stock = 1u"mL"*water
            i = only(findall(s -> !(s isa CHESSCore.Empty),stocks(lw)))
            lw[row,col].stock = CHESSCore.Empty()
            return i
        end

        plate_src = build_location(loc"DeepWP96","nimbus_plate_source")
        conical = build_location(loc"Conical50","nimbus_conical_target")
        slotting = PourfectoCore.slotting_greedy([plate_src,conical],nimbus)
        design = DataFrame(zeros(96,1),:auto)
        design[design_index(plate_src,3,1),1] = 100.0 # C1
        design[design_index(plate_src,2,4),1] = 50.0  # B4
        df = PourfectoCore.convert_design(design,[plate_src],[conical],slotting,nimbus)
        @test Dict(zip(df[!,"Source Position ID"],df[!,"Volume (uL)"])) == Dict("C1"=>100.0,"B4"=>50.0)

        conical_src = build_location(loc"Conical50","nimbus_conical_source")
        plate_tgt = build_location(loc"DeepWP96","nimbus_plate_target")
        slotting = PourfectoCore.slotting_greedy([conical_src,plate_tgt],nimbus)
        design = DataFrame(zeros(1,96),:auto)
        design[1,design_index(plate_tgt,2,1)] = 100.0  # B1
        design[1,design_index(plate_tgt,8,12)] = 50.0  # H12
        df = PourfectoCore.convert_design(design,[conical_src],[plate_tgt],slotting,nimbus)
        @test Dict(zip(df[!,"Destination Position ID"],df[!,"Volume (uL)"])) == Dict("B1"=>100.0,"H12"=>50.0)
    end

    @testset "Cobra write_instrument_files rejects several plates" begin
        cobra = PourfectoCore.configurations["cobra_default"]
        s1,s2 = build_location(loc"DeepWP96","cobra_s1"),build_location(loc"DeepWP96","cobra_s2")
        t1,t2 = build_location(loc"WP96","cobra_t1"),build_location(loc"WP96","cobra_t2")
        design = DataFrame(zeros(96,96),:auto)
        mktempdir() do dir
            out = joinpath(dir,"cobra_protocol")
            err = @test_throws ArgumentError PourfectoCore.write_instrument_files(out,design,[s1,s2],[t1],cobra,PourfectoCore.slotting_greedy([s1,t1],cobra))
            @test occursin("only supports a single source labware",err.value.msg)
            @test isdir(out) # the directory is created before the labware are checked
            err = @test_throws ArgumentError PourfectoCore.write_instrument_files(out,design,[s1],[t1,t2],cobra,PourfectoCore.slotting_greedy([s1,t1],cobra))
            @test occursin("only supports a single target",err.value.msg)
        end
    end

    @testset "Cobra path preference" begin
        cobra = PourfectoCore.configurations["cobra_default"]
        before = get(cobra.settings,"cobra_path",nothing)
        persisted = Preferences.load_preference(PourfectoCore,"cobra_path",nothing) # leave a path the user persisted as it was
        try
            settings = PourfectoCore.InstrumentSettings(Dict{String,Any}("cobra_path"=>"X:\\default\\"))
            # no persisted path: the settings entry keeps its own
            isnothing(persisted) && @test PourfectoCore.apply_preferences!(PourfectoCore.Cobra,settings)["cobra_path"] == "X:\\default\\"
            @test PourfectoCore.set_cobra_path!("D:\\Protocols\\") == "D:\\Protocols\\"
            @test cobra.settings["cobra_path"] == "D:\\Protocols\\"
            # a persisted path replaces the one of any settings entry
            s2 = PourfectoCore.InstrumentSettings(Dict{String,Any}("cobra_path"=>"X:\\default\\"))
            @test PourfectoCore.apply_preferences!(PourfectoCore.Cobra,s2)["cobra_path"] == "D:\\Protocols\\"
        finally
            isnothing(persisted) ? Preferences.delete_preferences!(PourfectoCore,"cobra_path";force=true) : Preferences.set_preferences!(PourfectoCore,"cobra_path"=>persisted;force=true)
            isnothing(before) ? delete!(cobra.settings,"cobra_path") : (cobra.settings["cobra_path"] = before)
        end
    end

    @testset "human_configuration ranges" begin
        cfg = human_configuration(min_volume=500u"µL",max_volume=2u"L",min_mass=10u"mg",max_mass=2u"kg")
        vol,mass = pistons(head(cfg))
        @test PourfectoCore.piston_dimension(vol) == :volume && PourfectoCore.piston_dimension(mass) == :mass
        @test vol.asp == (500u"µL",2u"L") && mass.asp == (10u"mg",2u"kg")
        @test test_instrument_interface(cfg)
        @test_throws ErrorException human_configuration(min_volume=2u"mL",max_volume=1u"mL")
        @test_throws ErrorException human_configuration(min_volume=0u"mL")
        @test_throws ErrorException human_configuration(min_mass=0u"mg")
    end
end
