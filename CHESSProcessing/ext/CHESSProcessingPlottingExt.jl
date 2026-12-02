"""
    CHESSProcessingPlottingExt

Restores the `CHESSQC`-era QC plotting (`plot_plate_data`/`plot_control_data`), generalized onto
the `(data, present, role_masks)` shape `correct.jl`'s `_plate_role_data` already builds, and drawn
on `CHESSRendering`'s shared grid skeleton rather than a bare `heatmap`/categorical `scatter`. Loads
only when `CHESSRendering` is also `using`'d -- `CHESSProcessing`'s base package has no
dependency.
"""
module CHESSProcessingPlottingExt

using CHESSProcessing, CHESSRendering, PlateMaps, RunMaps

import CHESSProcessing: _plate_role_data

function CHESSProcessing.plot_plate_data(run_map::RunMap, plate_maps::AbstractVector{<:Pair},
                                          values::AbstractDict;
                                          relations::AbstractVector=[:positive,:negative],
                                          nodes::Union{Nothing,AbstractVector}=nothing)
    relation_types = Symbol.(relations)
    allowed = nodes === nothing ? nothing : Set(nodes)
    results = Dict{String,CHESSRendering.Scene}()

    for (label,pm) in plate_maps
        data,present,_,_ = _plate_role_data(pm,run_map,values,relation_types,allowed)
        any(present) || continue
        masked = [present[I] ? data[I] : NaN for I in CartesianIndices(data)]
        R,C = size(pm.wells)
        results[string(label)] = CHESSRendering.grid_scene(CHESSRendering.WellGrid(R,C);values=masked,
            states=[pm.wells[I] ? nothing : :inactive for I in CartesianIndices(pm.wells)],title=string(label))
    end
    return results
end

function CHESSProcessing.plot_control_data(run_map::RunMap, plate_maps::AbstractVector{<:Pair},
                                            values::AbstractDict;
                                            relations::AbstractVector=[:positive,:negative],
                                            nodes::Union{Nothing,AbstractVector}=nothing)
    relation_types = Symbol.(relations)
    allowed = nodes === nothing ? nothing : Set(nodes)
    categories = vcat(relation_types,[:run])
    colors = CHESSRendering.role_palette(categories)
    results = Dict{String,CHESSRendering.Scene}()

    for (label,pm) in plate_maps
        data,present,role_masks,_ = _plate_role_data(pm,run_map,values,relation_types,allowed)
        any(present) || continue

        xs = Int[]; ys = Float64[]; cs = Any[]
        for I in CartesianIndices(present)
            present[I] || continue
            ridx = findfirst(r->role_masks[r][I],relation_types)
            category = ridx === nothing ? :run : relation_types[ridx]
            push!(xs,findfirst(==(category),categories))
            push!(ys,data[I])
            push!(cs,colors[category])
        end

        results[string(label)] = CHESSRendering.scatter_scene(string.(categories),xs,ys;colors=cs,title=string(label))
    end
    return results
end

end # module CHESSProcessingPlottingExt
