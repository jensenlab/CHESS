# Helpers shared by the version 1 step types: parameter parsing, quantity formatting and the child-step
# builder that composites use.

_biomass_dim() = Unitful.dimension(CHESSCore.string_to_unit("OD*mL"))
_isvolume(q) = Unitful.dimension(q) == Unitful.dimension(u"mL")
_ismass(q) = Unitful.dimension(q) == Unitful.dimension(u"g")
_istime(q) = Unitful.dimension(q) == Unitful.dimension(u"s")
_isbiomass(q) = Unitful.dimension(q) == _biomass_dim()

# Unitful reads a bare "h" as the Planck constant and "min" as Base.min, so the time abbreviations are spelled out.
const _UNIT_ALIASES = Dict("h" => "hr", "min" => "minute")

"""
    parse_quantity(x) -> Unitful quantity

Parse a quantity written as `"50 µL"` or `"1.5e-3 g"` (a number and a unit). A quantity passes through.
Throws [`StepError`](@ref) for anything else. Units are those of Unitful and the lab units (`OD`).
"""
parse_quantity(x::Unitful.AbstractQuantity) = x
function parse_quantity(x)
    x isa AbstractString || throw(StepError("a quantity must be a string such as \"50 µL\", got $(typeof(x))"))
    m = match(r"^\s*([-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)\s*(\S.*?)\s*$", x)
    isnothing(m) && throw(StepError("cannot read \"$x\" as a quantity such as \"50 µL\""))
    num = occursin(r"[.eE]", m[1]) ? parse(Float64, m[1]) : parse(Int, m[1])
    unit = get(_UNIT_ALIASES, m[2], m[2])
    u = try
        CHESSCore.string_to_unit(unit)
    catch
        throw(StepError("unknown unit \"$(m[2])\" in \"$x\""))
    end
    return num * u
end

"""
    quantity_string(q) -> String

Write a quantity as a step parameter string such as `"50.0 μL"`. The number is written in full, so
[`parse_quantity`](@ref) reads it back to the same value.
"""
# Unitful writes exponents as superscripts on macOS and as `^-1` elsewhere unless told otherwise, so the unit is written
# with superscripts here; a protocol file and its rendered documents are then the same on every platform.
quantity_string(q::Unitful.AbstractQuantity) = string(ustrip(q), " ", sprint(show, Unitful.unit(q); context = :fancy_exponent => true))

_describe_kind = Dict(:volume => "a volume", :mass => "a mass", :time => "a duration",
                      :amount => "a volume, a mass or a biomass")
function _kind_ok(kind::Symbol, q)
    kind === :volume && return _isvolume(q)
    kind === :mass && return _ismass(q)
    kind === :time && return _istime(q)
    kind === :amount && return _isvolume(q) || _ismass(q) || _isbiomass(q)
    kind === :any && return true
    error("unknown quantity kind $kind")
end

const _CLASSES = ("liquid", "solid", "organism", "solution")

_wrap(f, key) = try
    f()
catch e
    e isa StepError ? throw(StepError("parameter \"$key\": $(e.msg)")) : rethrow()
end

# Parse the value `v` of parameter `key` as `kind`:
# :loc :volume :mass :time :amount :any_quantity :bool :string :int :posint :number :class :component :attribute_kind :read_kind :facet
function _value(ctx, key::AbstractString, kind::Symbol, v)
    _wrap(key) do
        if kind === :loc
            return require_role!(ctx, parse_locref(v))
        elseif kind in (:volume, :mass, :time, :amount)
            q = parse_quantity(v)
            _kind_ok(kind, q) || throw(StepError("must be $(_describe_kind[kind]), got $(v)"))
            return q
        elseif kind === :quantity
            return parse_quantity(v)
        elseif kind === :bool
            v isa Bool || throw(StepError("must be true or false"))
            return v
        elseif kind === :string
            v isa AbstractString && !isempty(v) || throw(StepError("must be a nonempty string"))
            return String(v)
        elseif kind === :int
            v isa Integer && !(v isa Bool) || throw(StepError("must be an integer"))
            return Int(v)
        elseif kind === :number
            v isa Real && !(v isa Bool) || throw(StepError("must be a number"))
            return v
        elseif kind === :class
            v isa AbstractString && lowercase(v) in _CLASSES ||
                throw(StepError("must be one of $(join(_CLASSES, ", ")), got $(repr(v))"))
            return Symbol(lowercase(v))
        elseif kind === :component
            v isa AbstractString || throw(StepError("must be a reagent or organism name"))
            return _component(v)
        elseif kind === :attribute_kind
            v isa AbstractString || throw(StepError("must be an attribute name"))
            k = get(CHESSCore.attribute_kinds, Symbol(v), nothing)
            isnothing(k) && throw(StepError("unknown attribute \"$v\""))
            return k
        elseif kind === :read_kind
            v isa AbstractString || throw(StepError("must be a read kind name"))
            k = get(CHESSCore.read_kinds, Symbol(v), nothing)
            isnothing(k) && throw(StepError("unknown read kind \"$v\""))
            return k
        elseif kind === :facet
            v isa AbstractString && v in ("sterile", "locked", "active") ||
                throw(StepError("must be one of sterile, locked, active, got $(repr(v))"))
            return Symbol(v)
        end
        error("unknown parameter kind $kind")
    end
end

# The reagent or organism registered under `name` in CHESSCore or any registered lab module.
function _component(name::AbstractString)
    startswith(name, "dna:") && return DNA(chopprefix(name, "dna:"))
    mods = Module[CHESSCore; CHESSCore.labmodules]
    for (parse, kw, T) in ((reagentparse, :reagent_context, Reagent), (orgparse, :org_context, Strain))
        found = try
            parse(name; (kw => mods,)...)
        catch
            nothing
        end
        found isa T && return found
    end
    throw(StepError("\"$name\" is not a registered reagent or organism"))
end

const _MISSING = :__missing_parameter__

"""
Read parameter `key` of `params` as `kind`. A missing (or null) parameter is an error unless `default`
is given, in which case `default` is returned unparsed.
"""
function _param(ctx, params, key::AbstractString, kind::Symbol; default = _MISSING, label = key)
    if !haskey(params, key) || params[key] === nothing
        default === _MISSING && throw(StepError("missing parameter \"$label\""))
        return default
    end
    return _value(ctx, label, kind, params[key])
end

# Reject parameters a step type does not define, so a misspelled optional parameter is not ignored.
function _only!(params, keys...)
    for k in Base.keys(params)
        k in keys || throw(StepError("unknown parameter \"$k\" (expected: $(join(sort!(collect(String, keys)), ", ")))"))
    end
end

# A list-valued parameter of objects: each element is checked to be an object with the given keys.
function _list(params, key; required = true, nonempty = true)
    if !haskey(params, key) || params[key] === nothing
        required && throw(StepError("missing parameter \"$key\""))
        return Any[]
    end
    v = params[key]
    v isa AbstractVector || throw(StepError("parameter \"$key\" must be a list"))
    nonempty && isempty(v) && throw(StepError("parameter \"$key\" must not be empty"))
    return v
end

function _item(params, key, i, allowed...)
    it = params[key][i]
    it isa AbstractDict || throw(StepError("parameter \"$key\"[$i] must be an object"))
    for k in Base.keys(it)
        k in allowed || throw(StepError("parameter \"$key\"[$i]: unknown field \"$k\""))
    end
    return it
end

_ls(ref::LocRef) = locref_string(ref)
_with(ref::LocRef, names...) = LocRef(ref.role, vcat(ref.path, String[String(n) for n in names]))

# Accumulates the child steps of a composite and gives each its ID, so a child (a hold) can refer to
# another.
mutable struct Children
    parent::String
    steps::Vector{Step}
end
Children(ctx::StepContext) = Children(ctx.step.id, Step[])
function add!(c::Children, type::AbstractString; version::Integer = 1, params...)
    ps = Dict{String,Any}()
    for (k, v) in params
        v === nothing && continue
        ps[string(k)] = _json_param(v)
    end
    push!(c.steps, Step(string(c.parent, ".", length(c.steps) + 1), type, version, ps))
    return last(c.steps).id
end
_json_param(x::Unitful.AbstractQuantity) = quantity_string(x)
_json_param(x::LocRef) = locref_string(x)
_json_param(x::Symbol) = String(x)
_json_param(x::AbstractVector) = Any[_json_param(v) for v in x]
_json_param(x::AbstractDict) = Dict{String,Any}(string(k) => _json_param(v) for (k, v) in x)
_json_param(x) = x
finish(c::Children) = [child_step(s.type, s.version; (Symbol(k) => v for (k, v) in s.params)...) for s in c.steps]

# The state at a location, for composites that compute amounts.
function _well(ctx, ref::LocRef, what)
    w = resolve_ref(ctx, ref)
    w isa Well || throw(StepError("$what \"$(_ls(ref))\" must be a well"))
    return w
end
# The movable thing a reference points into: the labware holding a well, or the location itself.
function _holder(ctx, ref::LocRef)
    resolve_ref(ctx, ref) isa Well && !isempty(ref.path) ? LocRef(ref.role, ref.path[1:end-1]) : ref
end
_liquid_volume(st) = sum(values(liquids(st)); init = 0u"mL")
