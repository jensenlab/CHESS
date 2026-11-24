# registry name => (family name => builder)
const families = Dict{Symbol,Dict{String,Function}}()

"""
    register_family!(registry, name, builder)

Register a family builder for the registry called `registry`. An entry in a data file that sets
`family = "name"` takes the table returned by `builder(parameters)` as its defaults, where `parameters` is
the `Dict` in the entry's `[family_args]` table; the values written in the entry override the builder's.
The builder returns a table in the same form as a data file (quantities as strings, groups with sources),
so builder output goes through the same validation as written values. Registering a name twice with a
different builder replaces it.
"""
function register_family!(registry::Symbol,name::AbstractString,builder::Function)
    get!(families,registry,Dict{String,Function}())[String(name)] = builder
    nothing
end

"""
    family_names(registry)

The family builders registered for the registry called `registry`, sorted.
"""
family_names(registry::Symbol) = sort!(collect(keys(get(families,registry,Dict{String,Function}()))))

# Apply `family` and `family_args` of the table `r` (if any): the builder's table becomes the defaults and
# the values written in the entry override them. The entry's table is replaced by the merged table.
function _apply_family(rname::Symbol,r::Fields)
    if !haskey(r.table,"family")
        haskey(r.table,"family_args") && fail(r,"family_args","given without a family")
        return nothing
    end
    fam = read_string(r,"family")
    args = _take(r,"family_args")
    args === missing || args isa AbstractDict || fail(r,"family_args","must be a table of parameters, got $(repr(args))")
    builder = get(get(families,rname,Dict{String,Function}()),fam,nothing)
    if builder === nothing
        known = family_names(rname)
        fail(r,"family","unknown family \"$fam\" for registry $rname; " * (isempty(known) ? "none are registered" : "registered: "*join(known,", ")))
    end
    built = try
        builder(args === missing ? Dict{String,Any}() : Dict{String,Any}(args))
    catch e
        e isa Union{ArgumentError,KeyError} || rethrow()
        fail(r,"family_args","family \"$fam\" rejected its parameters: " * (e isa KeyError ? "missing parameter $(repr(e.key))" : e.msg))
    end
    built isa AbstractDict || fail(r,"family","family \"$fam\" must return a table")
    explicit = Dict{String,Any}(k=>v for (k,v) in r.table if k ∉ ("family","family_args"))
    merged = _deep_merge(Dict{String,Any}(built),explicit)
    empty!(r.table)
    merge!(r.table,merged)
    nothing
end
