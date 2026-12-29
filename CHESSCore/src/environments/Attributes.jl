
"""
    struct UnknownValue end

Sentinel type for an attribute value that is actively indeterminate (e.g. a broken sensor), as
distinct from `missing` ("no local opinion, defer to an ancestor's value"). Use the singleton
[`Unknown`](@ref).

See also: [`isunknown`](@ref)
"""
struct UnknownValue end

"""
    const Unknown = UnknownValue()

Singleton representing an actively-indeterminate attribute value. Unlike `missing`, an `Unknown`
value is inserted into a computed [`environment`](@ref) and propagates/overrides like a normal value
— it asserts "unknown here" down to descendants, rather than silently deferring to an ancestor.
"""
const Unknown = UnknownValue()

"""
    isunknown(x::Attribute)

Return `true` if `x`'s value is the [`Unknown`](@ref) sentinel. Mirrors `ismissing`.
"""
isunknown(x) = x isa UnknownValue

"""
    struct AttributeKind

A named, interned, immutable value describing a *kind* of environmental attribute (e.g.
`:Temperature`, `:Humidity`), Defined with [`add_attribute_kind!`](@ref).

Fields:
- `name`: the kind's unique identifier.
- `unit`: canonical storage unit (e.g. `u"°C"`) — values are converted to this unit on construction.
"""
struct AttributeKind
    name::Symbol
    unit::Unitful.Units
end

Base.show(io::IO,k::AttributeKind) = print(io,"AttributeKind(",k.name,")")

# AttributeKind is a named, interned, shared value -- deepcopy must never duplicate it (see the
# identical rationale on ReadKind.deepcopy_internal).
Base.deepcopy_internal(k::AttributeKind,::IdDict) = k

"""
    const attribute_kinds::Dict{Symbol,AttributeKind}

Registry of every [`AttributeKind`](@ref) defined with [`add_attribute_kind!`](@ref) or bound as a constant
in a registered lab module, keyed by name. Look up a single kind with [`@attr_str`](@ref)
(`attr"Temperature"`) rather than indexing this directly.
"""
const attribute_kinds = Dict{Symbol,AttributeKind}()

"""
    add_attribute_kind!(name, unit) -> AttributeKind

Define the [`AttributeKind`](@ref) `name` with canonical storage unit `unit` and add it to
[`attribute_kinds`](@ref). The kind is returned and is callable as a constructor, so a library or script
binds it to a name of its own:

```julia-repl
julia> using Unitful
julia> const Temperature = add_attribute_kind!(:Temperature, u"°C");

julia> Temperature(10u"°C")
10.0 °C
```

Defining a name again with the same unit returns the kind already registered. A different unit throws
`DuplicateEntryError`. In a lab module, bind the result to a `const` so that
[`register_lab`](@ref) finds it when the module is loaded.

See also: [`Attribute`](@ref), [`@attr_str`](@ref)
"""
function add_attribute_kind!(name::Union{Symbol,AbstractString},unit::Unitful.Units)
    n = Symbol(name)
    k = AttributeKind(n,unit)
    _register_kind!(:attribute_kinds,attribute_kinds,k)
end

# Add `k` to `table`, or return the equal kind already there.
function _register_kind!(table::Symbol,target::AbstractDict,k)
    old = get(target,k.name,nothing)
    if old !== nothing
        _same_definition(old,k) || throw(DuplicateEntryError(table,string(k.name),"","",
            _definers(m -> _kind_constants(m,typeof(k)),k.name,Main),"the session"))
        return old
    end
    target[k.name] = k
end

"""
    mutable struct Attribute

`Attribute` values define the environmental properties of [`Location`](@ref) objects. There is a
single concrete `Attribute` type for every environmental variable — the specific kind
(`Temperature`, `Humidity`, ...) is carried as data (an [`AttributeKind`](@ref)), not as a distinct
Julia type.

`value` is one of:
- a `Real`: a concrete reading, stored in `kind.unit`.
- `missing`: no local opinion — [`environment`](@ref) defers to an inherited value.
- [`Unknown`](@ref): actively indeterminate — asserts "unknown" down to descendants.
"""
mutable struct Attribute
    const kind::AttributeKind
    value::Union{Real,Missing,UnknownValue}
    function Attribute(kind::AttributeKind,value::Union{Unitful.Quantity,Missing,UnknownValue})
        val = value isa UnknownValue ? value :
              ismissing(value)       ? missing :
              Unitful.ustrip(Unitful.uconvert(kind.unit,value))
        new(kind,val)
    end
end

(k::AttributeKind)(value::Union{Unitful.Quantity,Missing,UnknownValue}) = Attribute(k,value)

"""
    value(x::Attribute)

Access the `value` property of an [`Attribute`](@ref)
"""
value(x::Attribute)=x.value

"""
    attribute_kind(x::Attribute)

Access the [`AttributeKind`](@ref) of an [`Attribute`](@ref)
"""
attribute_kind(x::Attribute)=x.kind

"""
    attribute_unit(x::Attribute)

Access the canonical unit of an [`Attribute`](@ref)
"""
attribute_unit(x::Attribute)=x.kind.unit

"""
    quantity(x::Attribute)

Return the quantity of an [`Attribute`](@ref). Returns `missing`/[`Unknown`](@ref) unchanged if the
attribute's value is `missing`/`Unknown`.
"""
function quantity(x::Attribute)
    v = value(x)
    (ismissing(v) || isunknown(v)) && return v
    return v * attribute_unit(x)
end

attrstr_check_bool(::AttributeKind) = true
attrstr_check_bool(::Any) = false

"""
    @attr_str(kind)

String macro to recall an [`AttributeKind`](@ref) defined with [`add_attribute_kind!`](@ref) by name,
mirroring [`@loc_str`](@ref) (and sharing its lookup machinery). Defining a kind doesn't `export` its
name (to avoid flooding the namespace of anyone who `using`s a lab module with dozens of
kind names), so this is the collision-safe way to look one up without needing to `using` the specific
lab module that defined it.

Example:
```julia-repl
julia> attr"Temperature"
AttributeKind(Temperature)
```
"""
macro attr_str(kind)
    # Bare Symbol lookup, not Meta.parse -- see the comment in @spc_str (Chemicals.jl) for why.
    sym = Symbol(kind)
    labmods = [CHESSCore]
    for m in CHESSCore.labmodules
        if isdefined(__module__, nameof(m)) && getfield(__module__, nameof(m)) === m
            push!(labmods, m)
        end
    end
    esc(lookup_named_value(labmods, sym, attrstr_check_bool))
end



Base.show(io::IO,x::Attribute;digits=2) = isunknown(value(x)) ? print(io,"Unknown") : print(io,round(quantity(x),digits=digits))

function ==(x::Attribute,y::Attribute)
    return x.kind===y.kind && quantity(x)==quantity(y)
end

function Base.hash(a::Attribute,h::UInt)
    hash(a.kind,hash(quantity(a),h))
end

const AttributeDict=Dict{Symbol,Attribute}




"""
    set_attribute!(x::AttributeDict,attribute::Attribute)

Set the value for key `attribute.kind.name` of `dict` to `attribute`.

This method keeps each attribute under the name of its own kind, so the key and the attribute always match.
"""
function set_attribute!(dict::AttributeDict,attribute::Attribute)
    dict[attribute.kind.name]=attribute ;
    nothing
end
