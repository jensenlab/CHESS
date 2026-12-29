# Reading a plate map together with its RunMap.

# --- identity resolution -------------------------------------------------------------------------

"""
    describe_node(pm::PlateMap, rm::RunMap, node)
    describe_node(pm::PlateMap, rm::RunMap, i, j)
    describe_node(pm::PlateMap, rm::RunMap, I::CartesianIndex)

Relationship summary for a node (or a well's occupant): `(registered=Bool, outgoing_roles=[...],
incoming_roles=[...], linked_runs=[...], linking_runs=[...])`. `RunMaps` doesn't classify nodes into a
run/control "kind" -- this reports the honest relationship structure instead: which relation_types the
node is the subject of (`outgoing_roles`) vs. the target of (`incoming_roles`), and its neighbors in each
direction. `nothing` for an empty well.
"""
function describe_node(pm::PlateMap,rm::RunMap,node)
    RunMaps.has_run(rm,node) || return (registered=false,outgoing_roles=Symbol[],incoming_roles=Symbol[],linked_runs=[],linking_runs=[])
    return (registered=true,
            outgoing_roles=RunMaps.relation_types(rm,node),
            incoming_roles=RunMaps.roles(rm,node),
            linked_runs=RunMaps.linked_runs(rm,node),
            linking_runs=RunMaps.linking_runs(rm,node))
end
function describe_node(pm::PlateMap,rm::RunMap,I::CartesianIndex)
    occ = pm[I]
    return ismissing(occ) ? nothing : describe_node(pm,rm,occ)
end
describe_node(pm::PlateMap,rm::RunMap,i,j) = describe_node(pm,rm,CartesianIndex(i,j))

# --- role-aware visualization ---------------------------------------------------------------------

"""
    plate_scene(pm::PlateMap, rm::RunMap; role_color_dict=Dict(:positive=>"blue",:negative=>"red",:blank=>"black"),
                default_color="steelblue", group_palette::String="Pastel2", theme=:light, title="")
        -> CHESSRendering.Scene

Group-and-control-aware layout picture: every occupied well is filled with its separable group's color (one
color per `RunMaps.components(rm)`, from `group_palette` -- runs sharing a control land in the same
component/color, by design, since `RunMaps` doesn't distinguish "shared" controls structurally). Any well
serving a role that's a key of `role_color_dict` (default `:positive`/`:negative`/`:blank`) additionally gets a
halo, an outline in that role's color flush inside the well, regardless of which group it belongs to -- so
controls are always recognizable by a consistent color, with the group color still visible inside. An occupant
that isn't a registered `rm` node at all (no group to assign) falls back to `default_color`. Wells not in use
are hatched and empty active wells are plain. A legend lists the groups and roles.
"""
function plate_scene(pm::PlateMap,rm::RunMap;
        role_color_dict::Dict{Symbol,<:Any}=Dict{Symbol,Any}(:positive=>"blue",:negative=>"red",:blank=>"black"),
        default_color="steelblue",group_palette::String="Pastel2",theme=:light,title::AbstractString="")
    comps = RunMaps.components(rm)
    group_of = Dict(n=>i for (i,comp) in enumerate(comps) for n in RunMaps.runs(comp))
    group_colors = CHESSRendering.role_palette(1:length(comps);palette=group_palette)

    fills = map(CartesianIndices(pm.wells)) do I
        (!pm.wells[I] || ismissing(pm[I])) && return nothing
        node = pm[I]
        haskey(group_of,node) ? group_colors[group_of[node]] : default_color
    end
    states = [pm.wells[I] ? nothing : :inactive for I in CartesianIndices(pm.wells)]
    haloframe = map(CartesianIndices(pm.wells)) do I
        (!pm.wells[I] || ismissing(pm[I])) && return nothing
        rs = RunMaps.roles(rm,pm[I])
        idx = findfirst(r->haskey(role_color_dict,r),rs)
        idx === nothing ? nothing : role_color_dict[rs[idx]]
    end

    used_groups = sort!(unique(g for g in (get(group_of,pm[I],nothing) for I in CartesianIndices(pm.wells) if pm.wells[I] && !ismissing(pm[I])) if g !== nothing))
    legend = Pair{String,String}[CHESSRendering._color(group_colors[g])=>"Group $g" for g in used_groups]
    for (role,color) in role_color_dict
        any(!isnothing,haloframe) && any(h->h==color,filter(!isnothing,vec(haloframe))) && push!(legend,CHESSRendering._color(color)=>"$role (outline)")
    end
    R,C = size(pm.wells)
    return CHESSRendering.grid_scene(CHESSRendering.WellGrid(R,C);fills=fills,states=states,halos=haloframe,legend=legend,theme=theme,title=title)
end

# --- joined DataFrame view -------------------------------------------------------------------------

"""
    DataFrame(pm::PlateMap, rm::RunMap) -> DataFrame

`DataFrame(pm)` plus `registered`, `outgoing_roles`, and `incoming_roles` columns, resolved per well via
`rm` (see [`describe_node`](@ref)).
"""
function DataFrame(pm::PlateMap,rm::RunMap)
    df = DataFrame(pm)
    registered = Vector{Union{Missing,Bool}}(missing,DataFrames.nrow(df))
    outgoing = Vector{Any}(missing,DataFrames.nrow(df))
    incoming = Vector{Any}(missing,DataFrames.nrow(df))
    for (i,occ) in enumerate(df.occupant)
        ismissing(occ) && continue
        d = describe_node(pm,rm,occ)
        registered[i] = d.registered
        outgoing[i] = d.outgoing_roles
        incoming[i] = d.incoming_roles
    end
    df.registered = registered
    df.outgoing_roles = outgoing
    df.incoming_roles = incoming
    return df
end

"""
    DataFrame(pms::AbstractVector{<:PlateMap}, rm::RunMap) -> DataFrame

Multi-plate form of [`DataFrame(pm::PlateMap, rm::RunMap)`](@ref): each plate's joined `DataFrame`,
stacked with a leading `plate` column (1-based, matching `pms`' order), same pattern as
[`DataFrame(pms::AbstractVector{<:PlateMap})`](@ref).
"""
function DataFrame(pms::AbstractVector{<:PlateMap},rm::RunMap)
    dfs = DataFrames.DataFrame[]
    for (i,pm) in enumerate(pms)
        df = DataFrame(pm,rm)
        DataFrames.insertcols!(df,1,:plate=>i)
        push!(dfs,df)
    end
    return DataFrames.vcat(dfs...)
end
