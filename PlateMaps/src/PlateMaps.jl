module PlateMaps

using Random,
DataFrames,
JSON,
CHESSRendering,
JuMP,
Gurobi,
PrecompileTools,
RunMaps

import DataFrames: DataFrame

include("types.jl")
include("utils.jl")
include("interface.jl")
include("planning/strategy.jl")
include("planning/partition.jl")
include("planning/shapes.jl")
include("planning/place.jl")
include("interface/dataframe_interface.jl")
include("interface/json_interface.jl")
include("visualization/visualize_plate.jl")
include("planning/plan.jl")
include("planning/serialize.jl")
include("runmaps.jl")

#types.jl
export PlateMap, PlateMapError, describe_node, wells_from_product
#interface.jl
export nodes, well_position
#planning/strategy.jl
export PlacementStrategy, PlacementStep, PlacementMethod, PlacementSolver, ReplicatePolicy, RandomFill,
    Coverage, MeanDistance, Maximin, LatinHypercube, Hybrid, ExchangeSearch, IntegerProgram, SameBlock, ReplicatePlates,
    spread, randomly, inner_wells, controls_then_random
#planning/place.jl
export BlockGeometry, role_score
#planning/plan.jl
export PlatePlan, plan_plates
#planning/partition.jl
export set_optimizer!
#planning/serialize.jl
export plan_to_json, json_to_plan, PLACEMENT_REGISTRY
#interface/dataframe_interface.jl
export platemaps_from_dataframe
#interface/json_interface.jl
export platemap_to_json, json_to_platemap, platemaps_to_json, json_to_platemaps, NODE_TYPE_REGISTRY
#visualization
export plate_scene

include("precompile.jl")

end # module PlateMaps
