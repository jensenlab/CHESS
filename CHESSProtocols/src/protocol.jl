const FORMAT_NAME = "chess-protocol"
const FORMAT_VERSION = 1

"""
    Role(name, description="")

A named input of a protocol (medium, vessel, probe, titrant). Steps refer to roles by name; a target
binds each role to a concrete location when the protocol is compiled.
"""
struct Role
    name::String
    description::String
end
Role(name::AbstractString; description::AbstractString = "") = Role(String(name), String(description))

"""
    Step(id, type, version, params)

One technician-level step of a [`Protocol`](@ref). `id` identifies the step within its protocol and is
stable across revisions (the trace and carry-over key on it). `type` and `version` select a registered
[`StepType`](@ref); `params` is the step type's JSON-valued parameter dictionary.
"""
struct Step
    id::String
    type::String
    version::Int
    params::Dict{String,Any}
end
Step(id::AbstractString, type::AbstractString, version::Integer, params::AbstractDict = Dict{String,Any}()) =
    Step(String(id), String(type), Int(version), _normalize(params))
Step(id::AbstractString, type::AbstractString; version::Integer = 1, params...) =
    Step(id, type, version, Dict{String,Any}(string(k) => v for (k, v) in params))

"""
    Protocol(name, steps; revision=1, description="", roles=Role[], after=String[])

The human-centric, pre-compiled source document. `name` is the base name; `revision` distinguishes
files of the same protocol (`titration.r1.json`, `titration.r2.json`, see [`protocol_filename`](@ref)).
Steps run in order. `roles` declares the names steps may refer to. `after` lists the base names of the
protocols of the same experiment that this stage follows: its execution waits until they are complete,
while compiling it does not (see [`stage_order`](@ref) and [`compile_directory`](@ref)).
"""
struct Protocol
    name::String
    revision::Int
    description::String
    roles::Vector{Role}
    steps::Vector{Step}
    after::Vector{String}
end
function Protocol(name::AbstractString, steps::AbstractVector{Step};
        revision::Integer = 1, description::AbstractString = "", roles::AbstractVector = Role[],
        after::AbstractVector = String[])
    rs = Role[r isa Role ? r : Role(r) for r in roles]
    return Protocol(String(name), Int(revision), String(description), rs, Vector{Step}(steps), String[String(a) for a in after])
end

"""
    protocol_filename(name, revision) -> String

File name for one revision of a protocol, e.g. `"titration.r2.json"`.
"""
protocol_filename(name::AbstractString, revision::Integer) = string(name, ".r", revision, ".json")

"""
    protocol_dict(p::Protocol) -> Dict{String,Any}

The JSON-level content of `p`. Optional empty fields are omitted so equal protocols have one form.
"""
function protocol_dict(p::Protocol)
    d = Dict{String,Any}(
        "format" => FORMAT_NAME,
        "format_version" => FORMAT_VERSION,
        "name" => p.name,
        "revision" => p.revision,
        "steps" => Any[Dict{String,Any}("id" => s.id, "type" => s.type, "version" => s.version,
                                         "params" => s.params) for s in p.steps],
    )
    isempty(p.description) || (d["description"] = p.description)
    isempty(p.after) || (d["after"] = Any[a for a in p.after])
    isempty(p.roles) || (d["roles"] = Any[
        isempty(r.description) ? Dict{String,Any}("name" => r.name) :
        Dict{String,Any}("name" => r.name, "description" => r.description) for r in p.roles])
    return d
end

function _field(d::AbstractDict, key::String, T::Type, where_::String)
    haskey(d, key) || throw(ProtocolFormatError("$where_: missing field \"$key\""))
    v = d[key]
    v isa T || throw(ProtocolFormatError("$where_: field \"$key\" must be $(T), got $(typeof(v))"))
    return v
end

"""
    protocol_from_dict(d) -> Protocol

Build a [`Protocol`](@ref) from its JSON-level content, checking the shape (not the step types; see
[`validate_protocol`](@ref)). Throws [`ProtocolFormatError`](@ref).
"""
function protocol_from_dict(d0)
    d0 isa AbstractDict || throw(ProtocolFormatError("a protocol must be a JSON object"))
    d = _normalize(d0)
    _field(d, "format", String, "protocol") == FORMAT_NAME ||
        throw(ProtocolFormatError("protocol: \"format\" must be \"$FORMAT_NAME\""))
    fv = _field(d, "format_version", Integer, "protocol")
    fv == FORMAT_VERSION || throw(ProtocolFormatError("protocol: unsupported format_version $fv (supported: $FORMAT_VERSION)"))
    name = _field(d, "name", String, "protocol")
    revision = _field(d, "revision", Integer, "protocol")
    description = get(d, "description", "")
    description isa String || throw(ProtocolFormatError("protocol: field \"description\" must be a string"))
    roles = Role[]
    for (i, r) in enumerate(get(d, "roles", Any[]))
        r isa AbstractDict || throw(ProtocolFormatError("protocol: roles[$i] must be an object"))
        desc = get(r, "description", "")
        desc isa String || throw(ProtocolFormatError("protocol: roles[$i] \"description\" must be a string"))
        push!(roles, Role(_field(r, "name", String, "roles[$i]"), desc))
    end
    steps = Step[]
    for (i, s) in enumerate(_field(d, "steps", AbstractVector, "protocol"))
        s isa AbstractDict || throw(ProtocolFormatError("protocol: steps[$i] must be an object"))
        w = "steps[$i]"
        params = get(s, "params", Dict{String,Any}())
        params isa AbstractDict || throw(ProtocolFormatError("$w: field \"params\" must be an object"))
        push!(steps, Step(_field(s, "id", String, w), _field(s, "type", String, w),
                          _field(s, "version", Integer, w), params))
    end
    after = String[]
    after_in = get(d, "after", Any[])
    after_in isa AbstractVector || throw(ProtocolFormatError("protocol: field \"after\" must be a list of protocol names"))
    for (i, a) in enumerate(after_in)
        a isa String && !isempty(a) || throw(ProtocolFormatError("protocol: after[$i] must be a protocol name"))
        a == name && throw(ProtocolFormatError("protocol: \"$name\" cannot come after itself"))
        a in after && throw(ProtocolFormatError("protocol: \"$a\" is listed twice in \"after\""))
        push!(after, a)
    end
    return Protocol(String(name), Int(revision), String(description), roles, steps, after)
end

"""
    protocol_hash(p::Protocol) -> String

SHA-256 (hex) of the canonical compact JSON of `p`. It depends only on content, not on key order,
whitespace or the file it was read from, so a database can store it to detect a changed source.
"""
protocol_hash(p::Protocol) = bytes2hex(sha256(canonical_json(protocol_dict(p))))

"""
    write_protocol(path, p::Protocol) -> String

Write `p` to `path` as indented canonical JSON and return its [`protocol_hash`](@ref). If `path` is an
existing directory, the file is named by [`protocol_filename`](@ref).
"""
function write_protocol(path::AbstractString, p::Protocol)
    isdir(path) && (path = joinpath(path, protocol_filename(p.name, p.revision)))
    write(path, canonical_json(protocol_dict(p); indent = 2), "\n")
    return protocol_hash(p)
end

"""
    read_protocol(path) -> Protocol

Read a protocol file. Throws [`ProtocolFormatError`](@ref) for malformed JSON or the wrong shape.
"""
read_protocol(path::AbstractString) = protocol_from_dict(_parse_json(read(path, String)))

Base.:(==)(a::Role, b::Role) = a.name == b.name && a.description == b.description
Base.:(==)(a::Step, b::Step) = a.id == b.id && a.type == b.type && a.version == b.version && a.params == b.params
Base.:(==)(a::Protocol, b::Protocol) = protocol_dict(a) == protocol_dict(b)
