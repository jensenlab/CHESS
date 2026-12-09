using PourfectoCore, CHESSCore, Unitful, JuMP
# define three reagents for the problem 
A = string_to_component("A",Solid)
B = string_to_component("B",Solid) 
water = string_to_component("water",Liquid) 
# generate source and target labware
A_reservoir = build_location(loc"DeepWP96")
B_reservoir = build_location(loc"DeepWP96")
AB_reservoir = build_location(loc"DeepWP96")

target_plate = build_location(loc"WP96")

# fill source reservoirs with liquid 
A_stock=2u"g" * A + 2u"mL" * water 
B_stock =2u"g" * B + 2u"mL" * water

for row in 1:8 
wells(A_reservoir)[row,1].stock = A_stock
wells(B_reservoir)[row,1].stock = B_stock
end 

wells(AB_reservoir)[1,1].stock =A_stock 
wells(AB_reservoir)[2,1].stock =B_stock 


for row in 1:8 
    wells(target_plate)[row,1].stock = 200u"µL" * A_stock 
    wells(target_plate)[row,2].stock = 200u"µL" *B_stock 
end 

src_labware = [A_reservoir,B_reservoir,AB_reservoir]
tgt_labware = [target_plate]

pc1 = pourfecto(src_labware,tgt_labware,["single_channel_default","eight_channel_vertical_default"])



pc1_json  = pourcast_to_json(pc1)

pc2 = json_to_pourcast(pc1_json)

pc2_json = pourcast_to_json(pc2) 


function write_read_json_roundtrip(pc::Pourcast; basename::AbstractString="pourcast.json")
    mktempdir() do dir
        path = joinpath(dir, basename)
        open(path, "w") do io
            write(io, pourcast_to_json(pc))
        end
        pc2 = json_to_pourcast(read(path, String))
        @testset "Pourcast JSON file round-trip" begin

    # ---- Act: write to temp dir and read back ---

    # ---- Assert: file exists and essential structure matches ----
    @test isfile(path)
    @test typeof(pc2) == typeof(pc)
    @test transfers(pc2) == transfers(pc)
    @test flows(pc2) == flows(pc)
    @test slacks(pc2) == slacks(pc)
    @test all(isapprox.(planned_stocks(pc2), planned_stocks(pc)))
        end
    end
end


write_read_json_roundtrip(pc1)

@testset "Configuration.instrument links Layer 2 to a real instrument product" begin
    @test CHESSCore.name(configurations["nimbus_default"].instrument) == "Nimbus"
    @test CHESSCore.name(configurations["mantis_default"].instrument) == "Mantis"
    @test CHESSCore.name(configurations["tempest_default"].instrument) == "Tempest"
    @test CHESSCore.name(configurations["cobra_default"].instrument) == "Cobra"
    @test CHESSCore.name(configurations["plate_master_default"].instrument) == "PlateMaster"
    @test isnothing(configurations["single_channel_default"].instrument) # handheld pipette -- no instrument product
    @test CHESSCore.name(configurations["nimbus_default"]) == "Nimbus"
    @test CHESSCore.name(configurations["single_channel_default"]) == string(SingleChannel)

    # kind round-trips through config_to_json/json_to_config -- pc1's own configs (single_channel,
    # eight_channel_vertical) only exercise the `kind === nothing` case above, so check a kind-bearing
    # config directly too.
    cfg = configurations["nimbus_default"]
    cfg2 = PourfectoCore.json_to_config(PourfectoCore.config_to_json(cfg))
    @test CHESSCore.name(cfg2.instrument) == CHESSCore.name(cfg.instrument)

    cfg_nothing = configurations["single_channel_default"]
    cfg_nothing2 = PourfectoCore.json_to_config(PourfectoCore.config_to_json(cfg_nothing))
    @test isnothing(cfg_nothing2.instrument)
end