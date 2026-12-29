"""
    FileTarget(roles::AbstractDict)

A [`LoweringTarget`](@ref) that behaves as a [`MemoryTarget`](@ref) over `roles` (so compiling works
against real state) and also keeps what is needed to write a JSON record of the compile: a description
of the start state, taken when the target is built, and the ordered instructions with their source
steps. Write the record with [`write_record`](@ref) or build it with [`file_record`](@ref). The record
is a preview and an archive; it is not replayed, and importing it into a database recompiles the
protocol.
"""
struct FileTarget <: LoweringTarget
    inner::MemoryTarget
    start_description::Dict{String,Any}
end

function _describe(loc::Location)
    d = Dict{String,Any}("name" => name(loc), "kind" => location_type_name(loc))
    ch = children(loc)
    isempty(ch) || (d["children"] = length(ch))
    return d
end

FileTarget(roles::AbstractDict) = FileTarget(MemoryTarget(roles),
    Dict{String,Any}(String(k) => _describe(v) for (k, v) in roles))

resolve_role(t::FileTarget, role::AbstractString, path::AbstractVector = String[]) = resolve_role(t.inner, role, path)
start_state(t::FileTarget) = start_state(t.inner)
accept!(t::FileTarget, instr::Instruction) = accept!(t.inner, instr)
record_trace!(t::FileTarget, index::Integer, source::SourceRef) = record_trace!(t.inner, index, source)
completion_source(::FileTarget) = nothing
instructions(t::FileTarget) = instructions(t.inner)
trace(t::FileTarget) = trace(t.inner)

_json_arg(x::LocRef) = locref_string(x)
_json_arg(x::Unitful.AbstractQuantity) = string(x)
_json_arg(x::Attribute) = Dict{String,Any}("kind" => String(x.kind.name),
    "value" => ismissing(x.value) ? nothing : isunknown(x.value) ? "unknown" : string(x.value * x.kind.unit))
_json_arg(x::ReadKind) = String(x.name)
_json_arg(x::AbstractDict) = Dict{String,Any}(string(k) => _json_arg(v) for (k, v) in x)
_json_arg(x::AbstractVector) = Any[_json_arg(v) for v in x]
_json_arg(x) = x

const RECORD_FORMAT = "chess-protocol-record"

"""
    file_record(target::FileTarget, protocol::Protocol) -> Dict{String,Any}

The JSON-level record of a compile of `protocol`: a `header` (protocol name, revision and hash, the
step types and versions used, and the start-state description) and the ordered `instructions`, each
with its `kind`, `args`, source `step_id` and composite `path`.
"""
function file_record(t::FileTarget, p::Protocol)
    ins = instructions(t)
    tr = trace(t)
    types = Set{String}()
    items = Any[]
    for (i, instr) in enumerate(ins)
        src = tr[i]
        item = Dict{String,Any}("index" => i, "kind" => String(instr.kind), "args" => _json_arg(instr.args))
        if !isnothing(src)
            item["step_id"] = src.step_id
            item["path"] = src.path
            union!(types, src.types)
        end
        push!(items, item)
    end
    return Dict{String,Any}(
        "header" => Dict{String,Any}(
            "format" => RECORD_FORMAT,
            "format_version" => 1,
            "protocol_name" => p.name,
            "protocol_revision" => p.revision,
            "protocol_hash" => protocol_hash(p),
            "step_types" => sort!(collect(types)),
            "start_state" => t.start_description,
        ),
        "instructions" => items,
    )
end

"""
    write_record(path, target::FileTarget, protocol::Protocol) -> String

Write [`file_record`](@ref) to `path` as indented canonical JSON and return `path`.
"""
function write_record(path::AbstractString, t::FileTarget, p::Protocol)
    write(path, canonical_json(file_record(t, p); indent = 2), "\n")
    return path
end

"""
    read_record(path) -> Dict{String,Any}

Read a compile record written by [`write_record`](@ref).
"""
function read_record(path::AbstractString)
    d = _parse_json(read(path, String))
    d isa AbstractDict && get(get(d, "header", Dict()), "format", nothing) == RECORD_FORMAT ||
        throw(ProtocolFormatError("$path is not a $RECORD_FORMAT file"))
    return d
end
