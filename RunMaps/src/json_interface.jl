function JSON.lower(map::RunMap)
    return Dict(
        "runs" => collect(map.runs),
        "edges" => [
            Dict("run" => x.run, "linked_run" => x.linked_run, "relation_type" => String(x.relation_type), "metadata" => x.metadata)
            for x in edges(map)
        ],
    )
end

_fixup_node(v) = v
function _fixup_node(v::AbstractDict)
    if length(v) == 2 && haskey(v, "row") && haskey(v, "copy")
        return (row=Int(v["row"]), copy=Int(v["copy"]))
    end
    return v
end

# A node read with a `node_type`: a Symbol from its string, anything else converted to the type.
_typed_node(::Type{Symbol},v) = Symbol(v)
_typed_node(::Type{T},v) where T = v isa T ? v : convert(T,v)

"""
    RunMap(d::AbstractDict; node_type=nothing) -> RunMap

Reconstruct a `RunMap` from a dict of the shape produced by
`JSON.lower(::RunMap)`/[`json_to_runmap`](@ref): a top-level `"runs"` node
list (so orphan nodes round-trip) plus an `"edges"` list of
`{"run","linked_run","relation_type","metadata"}` objects.

Since JSON has no native type system beyond string/number/bool/array/object,
a node that was e.g. a `Symbol` or `UUID` before serialization comes back as
a `String` -- `N` is inferred from the parsed values' actual types, same as
the `DataFrame` reverse constructor. The one exception is a `(row=, copy=)`
composite node (used for duplicated-well identifiers), which parses to a
`Dict("row"=>..,"copy"=>..)` with no residual type information; that shape
is special-cased back into a `NamedTuple` so it round-trips correctly.

Give `node_type` (for example `Symbol`) to read every node as that type and get a `RunMap{node_type}`; the
file itself does not record the type of its nodes.
"""
function RunMap(d::AbstractDict;node_type::Union{Type,Nothing}=nothing)
    map = isnothing(node_type) ? RunMap() : RunMap{node_type}()
    node(v) = isnothing(node_type) ? _fixup_node(v) : _typed_node(node_type,v)
    for r in d["runs"]
        add_run!(map, node(r))
    end
    for e in d["edges"]
        raw_meta = get(e, "metadata", Dict())
        md = isempty(raw_meta) ? nothing : Dict(Symbol(k) => v for (k, v) in raw_meta)
        link!(map, node(e["run"]), node(e["linked_run"]), e["relation_type"]; metadata=md)
    end
    return map
end

"""
    runmap_to_json(map::RunMap) -> String

Serialize a `RunMap` to a JSON string.

See also: [`json_to_runmap`](@ref).
"""
runmap_to_json(map::RunMap) = JSON.json(map)

"""
    json_to_runmap(s::AbstractString; node_type=nothing) -> RunMap

Parse a JSON string (produced by [`runmap_to_json`](@ref)) back into a
`RunMap`. The file does not record the type of the nodes, so a `Symbol` node comes back as a `String` unless
`node_type=Symbol` is given, which reads every node as a `Symbol` and returns a `RunMap{Symbol}`. Use it to
match the run names of a [`PlateMap`](@ref) saved with its nodes as symbols.
"""
json_to_runmap(s::AbstractString;node_type::Union{Type,Nothing}=nothing) = RunMap(JSON.parse(s);node_type)

"""
    write_json(path::AbstractString, map::RunMap)

Write `map` to `path` as JSON.

See also: [`read_runmap_json`](@ref).
"""
write_json(path::AbstractString, map::RunMap) = write(path, runmap_to_json(map))

"""
    read_runmap_json(path::AbstractString; node_type=nothing) -> RunMap

Read a `RunMap` previously written with [`write_json`](@ref). `node_type` is as for [`json_to_runmap`](@ref).
"""
read_runmap_json(path::AbstractString;node_type::Union{Type,Nothing}=nothing) = json_to_runmap(read(path, String);node_type)
