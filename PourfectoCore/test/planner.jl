
## Pourcast to json 

using PourfectoCore, CSV, DataFrames , Unitful,CHESSCore

srcs1_vc = CSV.read("test/test_stocks/sources1_vc.csv",DataFrame)
srcs1_vc_units = CSV.read("test/test_stocks/sources1_vc_units.csv",DataFrame)
tgts1_vc = CSV.read("test/test_stocks/targets1_vc.csv",DataFrame)
tgts1_vc_units = CSV.read("test/test_stocks/targets1_vc_units.csv",DataFrame)


sources = df_to_stock(srcs1_vc,srcs1_vc_units)
targets = df_to_stock(tgts1_vc,tgts1_vc_units)



pc = PourfectoCore.planner(sources,targets;priority=PourfectoCore.PriorityDict("A" => UInt(2)))


j = PourfectoCore.pourcast_to_json(pc) 

pc2 =PourfectoCore.json_to_pourcast(j) 




## node connections 
using PourfectoCore, CSV, DataFrames , Unitful,CHESSCore

c = [configurations["p200_default"],configurations["plate_master_default"]]
sl = CHESSCore.build_location(loc"DeepWP96")
tl = CHESSCore.build_location(loc"WP96")




asp_nodes = PourfectoCore.compute_flow_nodes(PourfectoCore.AspNode,c,[sl])
disp_nodes = PourfectoCore.compute_flow_nodes(PourfectoCore.DispNode,c,[tl])
flow_connections = PourfectoCore.compute_flow_connections(PourfectoCore.well_names(sl),PourfectoCore.well_names(tl),asp_nodes,disp_nodes)
## scheduler 
using PourfectoCore, CSV, DataFrames , Unitful,CHESSCore

srcs1_lvc = CSV.read("test/test_stocks/sources1_lvc.csv",DataFrame)
srcs1_lvc_units = CSV.read("test/test_stocks/sources1_lvc_units.csv",DataFrame)

tgts1_lvc = CSV.read("test/test_stocks/targets1_lvc.csv",DataFrame)
tgts1_lvc_units = CSV.read("test/test_stocks/targets1_vc_units.csv",DataFrame)

sl = df_to_labware(srcs1_lvc,srcs1_lvc_units)
tl = df_to_labware(tgts1_lvc,tgts1_lvc_units)

c = [configurations["p200_default"],configurations["plate_master_default"]]

pc = PourfectoCore.scheduler(sl,tl,c)





