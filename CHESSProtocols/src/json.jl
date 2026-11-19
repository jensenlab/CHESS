# Canonical JSON: the single serialization used for content hashes and for the files themselves.
# Object keys are sorted, numbers use Julia's shortest round-trip form, and `indent == 0` gives the
# compact form that is hashed. Values are `Dict`, `Vector`, `String`, `Integer`, finite `AbstractFloat`,
# `Bool` and `nothing`.

function _json_string(io::IO, s::AbstractString)
    print(io, '"')
    for c in s
        if c == '"'
            print(io, "\\\"")
        elseif c == '\\'
            print(io, "\\\\")
        elseif c == '\n'
            print(io, "\\n")
        elseif c == '\r'
            print(io, "\\r")
        elseif c == '\t'
            print(io, "\\t")
        elseif c < ' ' || c == '\u7f'
            print(io, "\\u", lpad(string(UInt16(c), base = 16), 4, '0'))
        else
            print(io, c)
        end
    end
    print(io, '"')
end

function _write_json(io::IO, x, indent::Int, level::Int)
    nl(l) = indent == 0 ? "" : "\n" * repeat(" ", indent * l)
    if x === nothing
        print(io, "null")
    elseif x isa Bool
        print(io, x ? "true" : "false")
    elseif x isa Integer
        print(io, x)
    elseif x isa AbstractFloat
        isfinite(x) || throw(ProtocolFormatError("non-finite number $x cannot be written as JSON"))
        print(io, x)
    elseif x isa AbstractString
        _json_string(io, x)
    elseif x isa Symbol
        _json_string(io, String(x))
    elseif x isa AbstractDict
        ks = sort!(String[string(k) for k in keys(x)])
        length(ks) == length(x) || throw(ProtocolFormatError("object keys collide after conversion to strings"))
        isempty(ks) && return print(io, "{}")
        byname = Dict{String,Any}(string(k) => v for (k, v) in x)
        print(io, '{')
        for (i, k) in enumerate(ks)
            i > 1 && print(io, ',')
            print(io, nl(level + 1))
            _json_string(io, k)
            print(io, indent == 0 ? ":" : ": ")
            _write_json(io, byname[k], indent, level + 1)
        end
        print(io, nl(level), '}')
    elseif x isa AbstractVector
        isempty(x) && return print(io, "[]")
        print(io, '[')
        for (i, v) in enumerate(x)
            i > 1 && print(io, ',')
            print(io, nl(level + 1))
            _write_json(io, v, indent, level + 1)
        end
        print(io, nl(level), ']')
    else
        throw(ProtocolFormatError("value of type $(typeof(x)) cannot be written as JSON"))
    end
end

"""
    canonical_json(x; indent=0) -> String

Serialize `x` (dictionaries, vectors, strings, numbers, booleans, `nothing`) with sorted object keys.
`indent=0` is the compact canonical form that [`protocol_hash`](@ref) hashes; a positive `indent`
gives the same content laid out for reading.
"""
function canonical_json(x; indent::Integer = 0)
    io = IOBuffer()
    _write_json(io, x, Int(indent), 0)
    return String(take!(io))
end

# Convert parsed JSON (whatever container types the parser returns) to Dict{String,Any}/Vector{Any}.
function _normalize(x)
    if x isa AbstractDict
        return Dict{String,Any}(string(k) => _normalize(v) for (k, v) in x)
    elseif x isa AbstractVector
        return Any[_normalize(v) for v in x]
    else
        return x
    end
end

function _parse_json(text::AbstractString)
    try
        return _normalize(JSON.parse(text))
    catch e
        e isa ProtocolFormatError && rethrow()
        throw(ProtocolFormatError("malformed JSON: $(sprint(showerror, e))"))
    end
end
