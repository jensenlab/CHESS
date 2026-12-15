import PourfectoCore: convert_design, batch_design, convert_design_four_channel, batch_design_four_channel

@testset "Splitting respects the minimum volume" begin
    item(v) = DispenseItem(1,CartesianIndex(1,1),v)
    volumes(items) = [i.volume for i in items]

    @test volumes(split_oversized([item(2500)],1000)) == [1000,1000,500] # unchanged without a minimum
    @test volumes(split_oversized([item(2500)],1000;minimum=25)) == [1000,1000,500]
    @test volumes(split_oversized([item(990)],980;minimum=25)) == [965,25]
    @test volumes(split_oversized([item(990)],980)) == [980,10]
    @test volumes(split_oversized([item(2010)],1000;minimum=25)) == [1000,985,25]
    @test volumes(split_oversized([item(20)],980;minimum=25)) == [20] # already below the minimum: left to the check
    @test sum(volumes(split_oversized([item(990.3)],979.94;minimum=25))) ≈ 990.3
    @test all(>=(25),volumes(split_oversized([item(v) for v in 981:1100],979.94;minimum=25)))

    # the 990 µL case on the 1000 µL channel of both Nimbus instruments: no shot below the 25 µL minimum
    source = build_location(loc"Conical50","minimum_split_source")
    target = build_location(loc"DeepWP96","minimum_split_target")
    design = DataFrame(zeros(1,96),:auto); design[1,1] = 990

    config = configurations["nimbus_default"]
    slotting = slotting_greedy([source,target],config)
    df = convert_design(design,[source],[target],slotting,config)
    acts = batch_design(df,config)
    shots = acts[acts.Action .== "Dispense","Volume (uL)"]
    @test sum(shots) ≈ 990
    @test all(>=(25),shots) && length(shots) == 2

    config4 = configurations["nimbus_four_channel_default"]
    slotting4 = slotting_greedy([source,target],config4)
    df4 = convert_design_four_channel(design,[source],[target],slotting4,config4)
    acts4 = batch_design_four_channel(df4,config4)
    disp_rows = acts4[acts4.Action .== "Dispense",:]
    shots4 = filter(>(0),vcat([disp_rows[!,"Volume $c"] for c in 1:4]...))
    @test sum(shots4) ≈ 990
    @test all(>=(25),shots4) && length(shots4) == 2
end
