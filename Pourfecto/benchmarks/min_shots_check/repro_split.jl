# Minimal reproduction: the Nimbus compiler writes more Dispense rows than the sum of ceil(V / effective capacity)
# over well pairs when several transfers share one source well. A transfer is split to fill the space left in the
# current aspirate, so a 1000 uL transfer after a 500 uL one compiles as 480 + 520 + a remainder, not 980 + 20.
#
# Usage: julia --project=Pourfecto Pourfecto/benchmarks/min_shots_check/repro_split.jl

using Pourfecto, CHESSCore, DataFrames
import Pourfecto: convert_design, batch_design, effective_capacity, compute_flow_nodes, DispNode, slotting_greedy, configurations

source = build_location(location_kinds[:Conical50], "split_repro_source")
target = build_location(location_kinds[:DeepWP96], "split_repro_target")
config = configurations["nimbus"]
slotting = slotting_greedy(vcat([source], [target]), config)
R, C = size(target)
cap = effective_capacity(first(compute_flow_nodes(DispNode, [config], [target])))

function compiled(volumes)
    design = DataFrame(zeros(1, R * C), :auto)
    for (i, v) in enumerate(volumes)
        design[1, i] = v
    end
    df = convert_design(design, [source], [target], slotting, config)
    return batch_design(df, config)
end

for volumes in ([500.0, 1000.0], [1000.0, 1000.0], [500.0, 500.0, 1000.0], [2000.0, 3000.0], [979.9, 979.9])
    out = compiled(volumes)
    disp = out[out.Action .== "Dispense", "Volume (uL)"]
    println("transfers $volumes: planned shots ", sum(ceil.(Int, volumes ./ cap .- 1e-9)), ", compiled dispenses ", length(disp), " = ", disp)
end
