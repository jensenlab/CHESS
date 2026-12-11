import Pourfecto: convert_design, batch_design, convert_design_four_channel, batch_design_four_channel,
    best_channel_order, group_window_count, reagent_demand, transfer_rows, compute_shared_windows, DispenseWindow

# The design of the planners numbers the wells of a plate as the solver does, row by row; the compilers
# of the Nimbus number them column by column. This reorders the target wells of a design for the latter.
function column_major(design,plate)
    out = zeros(size(design))
    for w in 1:size(design,2)
        rc = Pourfecto.well_to_cartesian(Pourfecto.well_names(plate)[w][2])
        out[:,(rc[2]-1)*size(plate)[1]+rc[1]] = design[:,w]
    end
    return out
end

@testset "Ready planners" begin
    Random.seed!(7)
    plate(name) = build_location(loc"DeepWP96",name)
    conicals(names) = Labware[build_location(loc"Conical50",n) for n in names]

    @testset "transfer_rows" begin
        src = conicals(["tr_a","tr_b"]); tgt = [plate("tr_plate")]
        d = zeros(2,96); d[1,1] = 10; d[2,2] = 20
        rows = transfer_rows(d,src,tgt)
        @test rows[!,"Source Labware ID"] == ["tr_a","tr_b"] && rows[!,"Source Position ID"] == ["1","1"]
        @test rows[!,"Destination Position ID"] == ["A1","A2"] && rows[!,"Volume (uL)"] == [10.0,20.0]
        @test all(==(:DeepWP96),rows[!,"Destination Kind"])
        @test_throws ArgumentError transfer_rows(zeros(3,96),src,tgt)
    end

    @testset "single channel" begin
        nimbus = configurations["nimbus"]
        src = conicals(["sc_a","sc_b"]); tgt = [plate("sc_plate")]
        d = zeros(2,96)
        d[1,1] = 990                       # the 990 µL case on a 1000 µL channel
        d[1,2:6] .= 300; d[2,7:9] .= 200; d[2,1] = 2500
        # buffers of the Nimbus, and the waste conical of its deck
        acts = plan_single_channel(d,src,tgt,nimbus;aspirate_buffer=0.01,dead_volume_buffer=20.0)
        @test isempty(action_problems(acts,d,src,tgt,nimbus))
        shots = acts.volume[(acts.kind .== :dispense) .& (acts.labware .== CHESSCore.name(tgt[1]))]
        @test all(>=(25),shots)
        @test isapprox(sum(shots),sum(d);atol=0.5)
        @test acts.kind[1] == :tip_change
        @test count(==(:tip_change),acts.kind) >= 2 # one per source at least
        @test all(acts.channel .== 1) && allunique(acts.step)

        # blowouts go to the waste, and are off with a zero dead volume
        @test any(acts.labware .== CHESSCore.name(only(filter(r -> r.waste,reserved(nimbus))).labware))
        plain = plan_single_channel(d,src,tgt,nimbus)
        @test isempty(action_problems(plain,d,src,tgt,nimbus))
        @test count(==(:dispense),plain.kind) < count(==(:dispense),acts.kind)

        # the same batches as the Nimbus compiler: aspirate and dispense volumes in the same order
        sl = slotting_greedy(vcat(src,tgt),nimbus)
        old = batch_design(convert_design(DataFrame(column_major(d,tgt[1]),:auto),src,tgt,sl,nimbus),nimbus)
        old_vol = old[old.Action .!= "Blowout","Volume (uL)"]
        new_vol = acts.volume[(acts.kind .∈ Ref([:aspirate,:dispense])) .& (acts.labware .!= CHESSCore.name(only(filter(r -> r.waste,reserved(nimbus))).labware))]
        @test new_vol ≈ old_vol

        # washing instead of changing tips
        washed = plan_single_channel(d,src,tgt,nimbus;tip_policy=:wash)
        @test count(==(:tip_change),washed.kind) == 0 && count(==(:wash),washed.kind) >= 1
        @test isempty(action_problems(washed,d,src,tgt,nimbus))
        @test_throws ArgumentError plan_single_channel(d,src,tgt,nimbus;tip_policy=:rinse)
        @test_throws ArgumentError plan_single_channel(d,src,tgt,configurations["single_channel"];dead_volume_buffer=5)
    end

    @testset "four channels match the four-channel Nimbus" begin
        four = configurations["nimbus_four_channel"]
        src = conicals(["fc_a","fc_b","fc_c","fc_d"]); tgt = [plate("fc_plate")]
        d = zeros(4,96)
        for s in 1:4, w in 1:96
            rand() < 0.5 && (d[s,w] = rand(30:60))
        end
        d[2,3] = 1500
        names = [(CHESSCore.name(s),"1") for s in src]
        acts = plan_channels(d,src,tgt,four;row_spacing=2,channel_order=names)
        @test isempty(action_problems(acts,d,src,tgt,four))
        sl = slotting_greedy(vcat(src,tgt),four)
        df = convert_design_four_channel(DataFrame(column_major(d,tgt[1]),:auto),src,tgt,sl,four)
        keys_ = [(sl[s][1].name,Pourfecto.slot_well(sl[s][1],sl[s][2])) for s in src]
        old = batch_design_four_channel(df,four;insert_blowouts=false,aspirate_buffer=0.0,channel_order=keys_)
        @test count(==("Dispense"),old.Action) == length(unique(acts.step[(acts.kind .== :dispense)]))
        @test count(==("TipPickup"),old.Action) == length(unique(acts.step[(acts.kind .== :tip_change)]))
        @test count(==("Aspirate"),old.Action) >= length(unique(acts.step[(acts.kind .== :aspirate)]))

        # blowouts and default ordering
        with_blowouts = plan_channels(d,src,tgt,four;row_spacing=2,aspirate_buffer=0.01,dead_volume_buffer=20.0)
        @test isempty(action_problems(with_blowouts,d,src,tgt,four))
        @test cost_summary(with_blowouts,four).tips >= 4
        @test_throws ArgumentError plan_channels(d,src,tgt,four;row_spacing=2,channel_order=names[1:3])
        @test_throws ArgumentError plan_channels(d,src,tgt,four;row_spacing=2,n_channels=5)
    end

    @testset "more sources than channels, and eight channels" begin
        four = configurations["nimbus_four_channel"]
        src = conicals(["mc$i" for i in 1:6]); tgt = [plate("mc_plate")]
        d = zeros(6,96)
        for s in 1:6, w in 1:96
            rand() < 0.3 && (d[s,w] = rand(30:60))
        end
        acts = plan_channels(d,src,tgt,four;row_spacing=2)
        @test isempty(action_problems(acts,d,src,tgt,four))

        eight = configurations["eight_channel_vertical"]
        src8 = conicals(["e$i" for i in 1:9]); tgt8 = [plate("e_plate")]
        d8 = zeros(9,96)
        for s in 1:9, w in 1:96
            rand() < 0.3 && (d8[s,w] = rand(30:60))
        end
        acts8 = plan_channels(d8,src8,tgt8,eight;row_spacing=1,tip_policy=:wash)
        @test isempty(action_problems(acts8,d8,src8,tgt8,eight))
        @test maximum(acts8.channel) == 8 && count(==(:wash),acts8.kind) >= 1
        @test count(==(:tip_change),acts8.kind) == 0
    end

    @testset "channel order search" begin
        four = configurations["nimbus_four_channel"]
        demands = [reagent_demand(transfer_rows([i == j ? 40.0 : 0.0 for i in 1:6, j in 1:96][i:i,:] .* 1.0,conicals(["x"]),[plate("co_plate")]),[1],900.0) for i in 1:6]
        order,count_ = best_channel_order(demands,[1,2,3,4],4;row_spacing=2)
        @test sort(order) == [1,2,3,4] && count_ == group_window_count(demands,order,4;row_spacing=2)
        order6,count6 = best_channel_order(demands,collect(1:6),8;row_spacing=1)
        @test sort(order6) == collect(1:6) && count6 == group_window_count(demands,order6,8;row_spacing=1)
        @test count6 <= group_window_count(demands,collect(1:6),8;row_spacing=1) # never worse than the order given
    end

    @testset "shared sources" begin
        eight = configurations["eight_channel_vertical"]
        src = conicals(["sh_a","sh_b"]); tgt = [plate("sh_plate")]
        d = zeros(2,96); d[1,:] .= 40; d[2,1:10] .= 50
        acts = plan_channels(d,src,tgt,eight;row_spacing=1,shared=[("sh_a","1")])
        @test isempty(action_problems(acts,d,src,tgt,eight))
        # the shared source is dispensed by several channels at once: fewer steps than wells
        shared_steps = unique(acts.step[(acts.kind .== :dispense) .& (acts.labware .== CHESSCore.name(tgt[1]))])
        @test length(shared_steps) < 96 + 10
        @test length(unique(acts.channel[(acts.kind .== :aspirate) .& (acts.labware .== "sh_a")])) == 8
        @test_throws ArgumentError plan_channels(d,src,tgt,eight;row_spacing=1,shared=[("nope","1")])

        # a shared source dispenses a full column in one window
        items = [DispenseItem(r,CartesianIndex(r,3),40.0) for r in 1:8]
        ws = compute_shared_windows(items,8,"p",:DeepWP96,1)
        @test length(ws) == 1 && length(only(ws).active) == 8
        ws2 = compute_shared_windows(items,4,"p",:DeepWP96,2)
        @test sum(length(w.active) for w in ws2) == 8
    end
end
