"""
    plate_scene(pm::PlateMap; occupied_color="steelblue", theme=:light, title="") -> CHESSRendering.Scene

Basic layout picture: wells not in use are hatched, empty active wells are plain, and occupied wells are filled
with `occupied_color`. This view has no notion of what an occupant *is* (role, relationships), since `PlateMap`
doesn't store that. For a role-aware picture, see the `RunMaps` extension's `plate_scene(pm, rm)`.
"""
function plate_scene(pm::PlateMap; occupied_color="steelblue", theme=:light, title::AbstractString="")
    R,C = size(pm.wells)
    states = [pm.wells[I] ? nothing : :inactive for I in CartesianIndices(pm.wells)]
    fills = [pm.wells[I] && !ismissing(pm.occupant[I]) ? occupied_color : nothing for I in CartesianIndices(pm.wells)]
    return CHESSRendering.grid_scene(CHESSRendering.WellGrid(R,C);fills=fills,states=states,theme=theme,title=title)
end
