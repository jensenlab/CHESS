using PourfectoCore, CHESSCore, Unitful
# define three reagents for the problem 
A = string_to_component("A",Solid)
B = string_to_component("B",Solid) 
water = string_to_component("water",Liquid) 
# generate source and target labware
A_reservoir = build_location(loc"DeepReservoir")
B_reservoir = build_location(loc"DeepReservoir")
target_plate = build_location(loc"WP96")

# fill source reservoirs with liquid 
A_stock=100u"g" * A + 100u"mL" * water 
B_stock =100u"g" * B + 100u"mL" * water

wells(A_reservoir)[1].stock = 100u"g" * A + 100u"mL" * water 
wells(B_reservoir)[1].stock = 100u"g" * B + 100u"mL" * water 

# fill target plate in a checkerboard pattern 
drug_vol = 80
for row in 1:8 
    for col in 1:8 
        wells(target_plate)[row,col].stock = (drug_vol - 10*(row-1))u"µL" * A_stock + (drug_vol-10*(col-1))u"µL" * B_stock 
    end 
end 


# The test exercises both objectives and the compile step with a short solver time limit; whether the schedules are
# optimal is checked in benchmarks/checkerboard_optimum.
pc1 = pourfecto([A_reservoir,B_reservoir],[target_plate],["single_channel_default","eight_channel_vertical_default","eight_channel_horizontal_default","plate_master_default"];
solver_timelimit=5)
pc2 = pourfecto([A_reservoir,B_reservoir],[target_plate],["single_channel_default","eight_channel_vertical_default","eight_channel_horizontal_default","plate_master_default"];
objective="min_active_flow",solver_timelimit=5)








f1 = flows(pc1)
f2 = flows(pc2)


a1 = flows(pc1) .> 1e-4
a2 = flows(pc2) .> 1e-4


ps1 = planned_stocks(pc1) 
ps2 = planned_stocks(pc2)




@testset "Checkerboard Assay" begin 
    @test all_planned_approx_target(pc1;rtol=1e-3) # ensure the targets are hit within a tolerance of 0.01% 
    @test all_planned_approx_target(pc2;rtol=1e-3) # ensure the targets are all hit within a tolerance of 0.01% 
    @test sum(a1) > 0 && sum(a2) > 0 # both schedules move liquid
end 

test_pourcast_compilation("Checkerboard Compilation 1",pc1)
test_pourcast_compilation("Checkerboard Compilation 2",pc2)











