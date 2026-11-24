"""
    Predicate(parse, check)

A named test of whether product facts meet a standard, used by [`HoldingInterface`](@ref)s.
`parse(fields)` reads the predicate's parameters from the data file table and returns them as a
`NamedTuple`; `check(parameters, facts)` returns `true`, `false`, or `missing` when `facts` lacks what the
test needs. Register one with [`register_predicate!`](@ref).
"""
struct Predicate
    parse::Function
    check::Function
end

const predicates = Dict{Symbol,Predicate}()

"""
    register_predicate!(name, parse, check)

Register the [`Predicate`](@ref) `name`, usable as `kind` of a holding interface's `[predicate]` table.
"""
function register_predicate!(name::Symbol,parse::Function,check::Function)
    predicates[name] = Predicate(parse,check)
    nothing
end

# `footprint`: length and width within a tolerance of a standard footprint, in either order of the two sides
register_predicate!(:footprint,
    r -> (length = read_quantity(r,"length",u"mm";required=true),
          width = read_quantity(r,"width",u"mm";required=true),
          tolerance = read_quantity(r,"tolerance",u"mm";required=true)),
    function (p,facts)
        l, w = get(facts,:length,missing), get(facts,:width,missing)
        (ismissing(l) || ismissing(w)) && return missing
        abs(l-p.length) <= p.tolerance && abs(w-p.width) <= p.tolerance
    end)

"""
    HoldingInterface(name, description, predicate, parameters, sources)

A declared way a slot grips an occupant, such as `SBSFootprint`. A slot lists the interfaces it accepts and
a product lists the interfaces it presents; using a name that is not registered is an error. `description`
documents the interface and is required. `predicate`, when given, names a registered [`Predicate`](@ref)
with its `parameters`, which tests product facts against the standard the interface follows;
[`check_interface`](@ref) applies it. The predicate's parameters are a value group, so they carry a source
(the standard).

Data file (`interfaces/SBSFootprint.toml`):

```toml
description = "Outer footprint of a microplate, per the SLAS/ANSI standard"

[predicate]
kind = "footprint"
length = "127.76 mm"
width = "85.48 mm"
tolerance = "0.5 mm"
[predicate.source]
kind = "document"
document = "ANSI/SLAS 1-2004 Microplates: Footprint Dimensions"
revision = "2004"
```
"""
struct HoldingInterface <: RegistryEntry
    name::String
    description::String
    predicate::Union{Missing,Symbol}
    parameters::Union{Missing,NamedTuple}
    sources::NamedTuple
end

registry_name(::Type{HoldingInterface}) = :interfaces

function parse_entry(::Type{HoldingInterface},name::String,r::Fields)
    description = read_string(r,"description")
    group = read_group(r,"predicate")
    group === missing && return HoldingInterface(name,description,missing,missing,(;))
    kind = read_string(group.fields,"kind")
    haskey(predicates,Symbol(kind)) || fail(group.fields,"kind","unknown predicate \"$kind\"; registered: "*join(sort!(string.(keys(predicates))),", "))
    parameters = predicates[Symbol(kind)].parse(group.fields)
    HoldingInterface(name,description,Symbol(kind),parameters,(predicate = group.source,))
end

"""
    check_interface(interface, facts)

Test `facts` (a `NamedTuple` or `Dict` keyed by `Symbol`, such as `(length = 127.8u"mm", width = 85.4u"mm")`)
against the interface's predicate. Returns `true` or `false`, or `missing` when the interface has no
predicate or `facts` lacks what the predicate needs.
"""
function check_interface(i::HoldingInterface,facts)
    ismissing(i.predicate) && return missing
    predicates[i.predicate].check(i.parameters,facts)
end

"""
    require_interfaces(names)

The [`HoldingInterface`](@ref)s registered under `names`. A name that is not registered is an error:
holding interfaces are a closed, documented vocabulary.
"""
require_interfaces(names) = map(n -> lookup_entry(HoldingInterface,n),names)
