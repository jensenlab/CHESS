# Canonical text of a value, used for content hashes. The text depends only on the value: quantities are
# converted to the preferred (SI) unit and rounded to 12 significant digits, dictionaries, named tuples
# and structs list their fields in alphabetical order, so reordering a declaration or writing
# "127.76 mm" as "12.776 cm" does not change it.
_canonical_float(x::Real) = (v = Float64(x); v == 0 ? "0.0" : string(round(v;sigdigits=12)))

canonical(x::AbstractString) = repr(String(x))
canonical(x::Symbol) = ":"*String(x)
canonical(x::Bool) = x ? "true" : "false"
canonical(x::Integer) = string(x)
canonical(x::AbstractFloat) = _canonical_float(x)
canonical(::Missing) = "missing"
canonical(::Nothing) = "nothing"
canonical(x::Dates.Date) = "date("*string(x)*")"
canonical(x::Unitful.AbstractQuantity) = (q = upreferred(x); "q("*_canonical_float(ustrip(q))*" "*string(unit(q))*")")
canonical(x::Union{Tuple,AbstractVector}) = "["*join(map(canonical,x),",")*"]"
function canonical(x::AbstractDict)
    items = sort!([canonical(k)*"=>"*canonical(v) for (k,v) in x])
    "{"*join(items,",")*"}"
end
function canonical(x::NamedTuple)
    "("*join(["$k="*canonical(x[k]) for k in sort!(collect(keys(x)))],",")*")"
end
function canonical(x::T) where {T}
    isstructtype(T) || throw(ArgumentError("cannot canonicalize a value of type $T"))
    names = sort!(collect(fieldnames(T)))
    string(nameof(T),"(",join(["$k="*canonical(getfield(x,k)) for k in names],","),")")
end

"""
    content_hash(entry)

The hex SHA-256 of the canonical text of the entry's identity-bearing fields
([`identity_fields`](@ref)) and its registry name. The hash is the same in every Julia session and
for every way of writing the same quantities. An entry's identity is its name together with this hash.
"""
function content_hash(entry::RegistryEntry)
    fields = identity_fields(typeof(entry))
    body = join(["$f="*canonical(getfield(entry,f)) for f in sort!(collect(fields))],";")
    bytes2hex(SHA.sha256(string(registry_name(typeof(entry)),":",body)))
end

"""
    entry_identity(entry)

The identity of `entry` as a `NamedTuple` of its stable `name` and its [`content_hash`](@ref). Runs and
protocols record identities to say which version of an entry they used.
"""
entry_identity(entry::RegistryEntry) = (name = entry.name, hash = content_hash(entry))
