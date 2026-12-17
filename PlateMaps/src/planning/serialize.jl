# Saving a plan. Run names keep their types: integers, strings, symbols, and tuples or named tuples of
# these.

_encode(x::Union{Nothing,Bool,Int,Float64,String}) = x
_encode(x::Integer) = Int(x)
_encode(x::AbstractString) = String(x)
_encode(x::Symbol) = Dict("s" => String(x))
_encode(x::Tuple) = Dict("t" => Any[_encode(v) for v in x])
_encode(x::NamedTuple) = Dict("n" => Any[Any[String(k), _encode(v)] for (k, v) in pairs(x)])
_encode(x) = throw(ArgumentError(
    "a run name or group key of type $(typeof(x)) cannot be saved; use integers, strings, symbols or tuples of these"))

_decode(x) = x
_decode(x::Integer) = x isa Bool ? x : Int(x)
function _decode(d::AbstractDict)
    haskey(d, "s") && return Symbol(d["s"])
    haskey(d, "t") && return Tuple(_decode(v) for v in d["t"])
    return NamedTuple(Symbol(k) => _decode(v) for (k, v) in d["n"])
end

"""
    PLACEMENT_REGISTRY

Placement method and solver types that a saved plan may name. Add a new type here to save plans that
use it.
"""
const PLACEMENT_REGISTRY = Dict{String,Type}(string(nameof(T)) => T for T in
    (RandomFill, Coverage, MeanDistance, Maximin, LatinHypercube, Hybrid, ExchangeSearch, IntegerProgram, SameBlock, ReplicatePlates))

_encode_setting(x) = Dict("type" => string(nameof(typeof(x))),
    "fields" => Dict(String(f) => getfield(x, f) for f in fieldnames(typeof(x))))
function _decode_setting(d)
    T = get(PLACEMENT_REGISTRY, d["type"], nothing)
    T === nothing && throw(ArgumentError("unknown type \"$(d["type"])\"; add it to PLACEMENT_REGISTRY"))
    return T((d["fields"][String(f)] for f in fieldnames(T))...)
end

_encode_mask(m) = Any[Any[Bool(m[r, c]) for c in axes(m, 2)] for r in axes(m, 1)]
_decode_mask(rows) = BitMatrix([Bool(rows[r][c]) for r in eachindex(rows), c in eachindex(rows[1])])

_encode_runmap(rm::RunMap) = Dict(
    "runs" => Any[_encode(n) for n in _sorted(RunMaps.runs(rm))],
    "edges" => Any[Dict("run" => _encode(e.run), "linked_run" => _encode(e.linked_run),
        "role" => String(e.relation_type), "metadata" => e.metadata)
        for e in sort(RunMaps.edges(rm); by = e -> (_nodekey(e.run), _nodekey(e.linked_run), e.relation_type))])
function _decode_runmap(d)
    rm = RunMap()
    foreach(n -> RunMaps.add_run!(rm, _decode(n)), d["runs"])
    for e in d["edges"]
        md = isempty(e["metadata"]) ? nothing : Dict{Symbol,Any}(Symbol(k) => v for (k, v) in e["metadata"])
        RunMaps.link!(rm, _decode(e["run"]), _decode(e["linked_run"]), e["role"]; metadata = md)
    end
    return rm
end

"""
    plan_to_json(plan::PlatePlan) -> String

Save a plan. [`json_to_plan`](@ref) reads it back with equal run names and types.
"""
function plan_to_json(plan::PlatePlan)
    s = plan.strategy
    return JSON.json(Dict(
        "version" => plan.version,
        "seed" => plan.seed,
        "strategy" => Dict("allowed" => _encode_mask(s.allowed), "copied" => String.(s.copied),
            "steps" => Any[Dict("roles" => String.(t.roles), "method" => _encode_setting(t.method),
                "solver" => _encode_setting(t.solver)) for t in s.steps],
            "replicates" => _encode_setting(s.replicates)),
        "needs" => _encode_runmap(plan.needs),
        "planned" => _encode_runmap(plan.planned),
        "origin" => Any[Any[_encode(n), _encode(plan.origin[n])] for n in _sorted(keys(plan.origin))],
        "plates" => Any[Dict("label" => plan.labels[p], "group" => _encode(plan.groups[p]),
            "wells" => _encode_mask(pm.wells),
            "occupant" => Any[Any[I[1], I[2], _encode(pm.occupant[I])]
                for I in CartesianIndices(pm.occupant) if !ismissing(pm.occupant[I])],
            "blocks" => Any[plan.blocks[p][r, :] for r in axes(plan.blocks[p], 1)])
            for (p, pm) in enumerate(plan.plates)],
    ))
end

"""
    json_to_plan(json) -> PlatePlan

Read a plan saved with [`plan_to_json`](@ref).
"""
function json_to_plan(json::AbstractString)
    d = JSON.parse(json)
    s = d["strategy"]
    steps = [PlacementStep(Symbol.(t["roles"]), _decode_setting(t["method"]), _decode_setting(t["solver"])) for t in s["steps"]]
    strategy = PlacementStrategy(_decode_mask(s["allowed"]), Symbol.(s["copied"]), steps, _decode_setting(s["replicates"]))
    plates = PlateMap{Any}[]
    for plate in d["plates"]
        wells = _decode_mask(plate["wells"])
        occupant = Matrix{Union{Missing,Any}}(missing, size(wells))
        for (r, c, n) in plate["occupant"]
            occupant[r, c] = _decode(n)
        end
        push!(plates, PlateMap{Any}(wells, occupant))
    end
    blocks = [Int[p["blocks"][r][c] for r in eachindex(p["blocks"]), c in eachindex(p["blocks"][1])] for p in d["plates"]]
    origin = Dict{Any,Any}(_decode(n) => _decode(o) for (n, o) in d["origin"])
    return PlatePlan(_decode_runmap(d["needs"]), _decode_runmap(d["planned"]), plates,
        String[p["label"] for p in d["plates"]], Any[_decode(p["group"]) for p in d["plates"]], blocks, origin,
        strategy, Int(d["seed"]), String(d["version"]))
end
