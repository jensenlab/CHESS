"""
    Fields

A table of a data file being read: its file, its TOML path, and the keys the entry type has read so far.
Keys left unread when the entry is built are reported as unknown fields, which catches misspelt keys.
"""
mutable struct Fields
    file::String
    path::Vector{String}
    table::Dict{String,Any}
    used::Set{String}
    children::Vector{Fields}
end
Fields(file::AbstractString,table::AbstractDict) = Fields(String(file),String[],Dict{String,Any}(table),Set{String}(),Fields[])

"""
    fail(fields, key, message)

Throw a [`RegistryLoadError`](@ref) for `key` in the table `fields`. `key` may be `nothing` for an error
about the table as a whole.
"""
fail(r::Fields,key,message::AbstractString) = throw(RegistryLoadError(r.file,r.path,key === nothing ? nothing : String(key),String(message)))

function _take(r::Fields,key::AbstractString)
    push!(r.used,key)
    get(r.table,key,missing)
end

"""
    read_string(fields, key; required=true)

The string at `key`, or `missing` if it is absent and not `required`.
"""
function read_string(r::Fields,key::AbstractString;required::Bool=true)
    v = _take(r,key)
    if v === missing
        required && fail(r,key,"required field is missing")
        return missing
    end
    v isa AbstractString || fail(r,key,"must be a string, got $(repr(v))")
    isempty(strip(v)) && fail(r,key,"must not be empty")
    String(v)
end

# Evaluates a unit expression (`mm`, `mL/s`, `m^2`) by lookup. `Unitful.uparse` is avoided because it `eval`s into
# `Unitful`, which is an error when a registry loads from a module `__init__` during another package's precompilation.
function _unit_value(ex)
    if ex isa Symbol
        for mod in (Unitful,JensenLabUnits)
            isdefined(mod,ex) && (v = getfield(mod,ex); v isa Unitful.Units && return v)
        end
        error("unknown unit $ex")
    elseif ex isa Number
        ex
    elseif ex isa Expr && ex.head === :call && ex.args[1] in (:*,:/,:^)
        f = getfield(Base,ex.args[1])
        foldl(f,map(_unit_value,ex.args[2:end]))
    else
        error("unsupported unit expression $ex")
    end
end

"""
    parse_quantity(text)

Parse a quantity written as a number and a unit, such as `"127.76 mm"` or `"135 °C"`. Throws
`ArgumentError` for a malformed number or unknown unit.
"""
function parse_quantity(text::AbstractString)
    m = match(r"^\s*([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)\s+(\S.*?)\s*$",text)
    m === nothing && throw(ArgumentError("\"$text\" is not a quantity; write a number, a space and a unit, as in \"127.76 mm\""))
    unit = try
        _unit_value(Meta.parse(m[2]))
    catch
        throw(ArgumentError("unknown unit \"$(m[2])\" in \"$text\""))
    end
    unit isa Unitful.Units || throw(ArgumentError("\"$(m[2])\" in \"$text\" is not a unit"))
    parse(Float64,m[1])*unit
end

"""
    read_quantity(fields, key, dimension_unit; required=false)

The quantity at `key`, written as a string with a unit (`"127.76 mm"`), checked to have the dimension of
`dimension_unit` (for example `u"mm"`). An absent value is `missing`, which reads as unknown, unless
`required`.
"""
function read_quantity(r::Fields,key::AbstractString,dimension_unit::Unitful.Units;required::Bool=false)
    v = _take(r,key)
    if v === missing
        required && fail(r,key,"required field is missing")
        return missing
    end
    v isa AbstractString || fail(r,key,"must be a quantity string with a unit, as in \"127.76 mm\", got $(repr(v))")
    q = try
        parse_quantity(v)
    catch e
        e isa ArgumentError || rethrow()
        fail(r,key,e.msg)
    end
    Unitful.dimension(q) == Unitful.dimension(dimension_unit) ||
        fail(r,key,"\"$v\" has dimension $(Unitful.dimension(q)) but $(Unitful.dimension(dimension_unit)) is expected")
    q
end

"""
    read_table(fields, key; required=false)

The sub-table at `key` as [`Fields`](@ref), or `missing` if absent and not `required`.
"""
function read_table(r::Fields,key::AbstractString;required::Bool=false)
    v = _take(r,key)
    if v === missing
        required && fail(r,key,"required table is missing")
        return missing
    end
    v isa AbstractDict || fail(r,key,"must be a table, got $(repr(v))")
    child = Fields(r.file,String[r.path;key],Dict{String,Any}(v),Set{String}(),Fields[])
    push!(r.children,child)
    child
end

"""
    read_tables(fields, key; required=false)

The array of tables at `key` (`[[key]]` in the data file) as a vector of [`Fields`](@ref), or `missing` if
absent and not `required`. Element `i` reports its path as `key[i]`.
"""
function read_tables(r::Fields,key::AbstractString;required::Bool=false)
    v = _take(r,key)
    if v === missing
        required && fail(r,key,"required array of tables is missing")
        return missing
    end
    (v isa AbstractVector && all(x -> x isa AbstractDict,v)) || fail(r,key,"must be an array of tables ([[$key]]), got $(repr(v))")
    map(enumerate(v)) do (i,t)
        child = Fields(r.file,String[r.path;"$key[$i]"],Dict{String,Any}(t),Set{String}(),Fields[])
        push!(r.children,child)
        child
    end
end

"""
    read_integer(fields, key; required=false, default=missing)

The integer at `key`; `default` (or `missing`) when absent and not `required`.
"""
function read_integer(r::Fields,key::AbstractString;required::Bool=false,default=missing)
    v = _take(r,key)
    if v === missing
        required && fail(r,key,"required field is missing")
        return default
    end
    v isa Integer || fail(r,key,"must be an integer, got $(repr(v))")
    Int(v)
end

"""
    read_bool(fields, key; default=false)

The boolean at `key`, or `default` when absent.
"""
function read_bool(r::Fields,key::AbstractString;default::Bool=false)
    v = _take(r,key)
    v === missing && return default
    v isa Bool || fail(r,key,"must be true or false, got $(repr(v))")
    v
end

"""
    read_strings(fields, key; required=false)

The array of non-empty strings at `key`; an empty vector when absent and not `required`.
"""
function read_strings(r::Fields,key::AbstractString;required::Bool=false)
    v = _take(r,key)
    if v === missing
        required && fail(r,key,"required field is missing")
        return String[]
    end
    (v isa AbstractVector && all(x -> x isa AbstractString && !isempty(strip(x)),v)) || fail(r,key,"must be an array of non-empty strings, got $(repr(v))")
    String.(v)
end

"""
    read_source(fields)

The [`Source`](@ref) given in the `source` sub-table of `fields`. The table has `kind` `"document"` (with
`document` and `revision`), `"measured"` (with `by` and `date`) or `"estimate"` (with `origin`). A missing
`source` table is an error.
"""
function read_source(r::Fields)
    s = read_table(r,"source")
    s === missing && fail(r,"source","value group has no source; add a [$(join([r.path;"source"],"."))] table, or remove the values the source does not support")
    kind = read_string(s,"kind")
    if kind == "document"
        DocumentSource(read_string(s,"document"),read_string(s,"revision"))
    elseif kind == "measured"
        by = read_string(s,"by")
        date = _take(s,"date")
        date isa Dates.Date || fail(s,"date","must be a TOML date such as 2025-03-01, got $(repr(date))")
        MeasuredSource(by,date)
    elseif kind == "estimate"
        EstimateSource(read_string(s,"origin"))
    else
        fail(s,"kind","unknown source kind \"$kind\"; use \"document\", \"measured\" or \"estimate\"")
    end
end

"""
    Group(fields, source)

A value group read by [`read_group`](@ref): the table of values and the source that supports them.
"""
struct Group
    fields::Fields
    source::Source
end

"""
    read_group(fields, key)

Read the value group at `key`: a table of values with a `source` sub-table. Returns a [`Group`](@ref), or
`missing` when the group is absent, in which case none of its values are known. A group with values and no
source, or with a source and no values, is an error.
"""
function read_group(r::Fields,key::AbstractString)
    g = read_table(r,key)
    g === missing && return missing
    src = read_source(g)
    any(k -> k != "source",keys(g.table)) || fail(g,nothing,"value group has a source but no values; remove it or add its values")
    Group(g,src)
end

"""
    read_reference(fields, key, E; required=true)

The name at `key`, resolved to the entry of type `E` registered under it. An undeclared name is an error
naming the file and field.
"""
function read_reference(r::Fields,key::AbstractString,::Type{E};required::Bool=true) where {E<:RegistryEntry}
    n = read_string(r,key;required)
    n === missing && return missing
    try
        lookup_entry(E,n)
    catch e
        e isa Union{UnknownEntryError,AmbiguousEntryError} || rethrow()
        fail(r,key,sprint(showerror,e))
    end
end

function _check_unused(r::Fields)
    unknown = sort!(collect(setdiff(keys(r.table),r.used)))
    isempty(unknown) || fail(r,first(unknown),"unknown field")
    foreach(_check_unused,r.children)
end

# Merge `over` onto `base`; nested tables merge key by key, any other value in `over` replaces the one in `base`.
function _deep_merge(base::AbstractDict,over::AbstractDict)
    out = Dict{String,Any}(base)
    for (k,v) in over
        out[k] = (haskey(out,k) && out[k] isa AbstractDict && v isa AbstractDict) ? _deep_merge(out[k],v) : v
    end
    out
end
