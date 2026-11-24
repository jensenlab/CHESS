"""
    Facet

Abstract type of the optional, typed groups of facts a product can carry beyond its core: [`Optics`](@ref),
[`Thermal`](@ref), [`Gripping`](@ref) and [`Sealing`](@ref) are defined here, and a package may define more
for the product types it cares about. A facet is an immutable struct whose fields are Unitful quantities,
`Symbol`s from a closed list, or `Bool`s, and `missing` when a fact is unknown. A product without a facet
has no facts of that kind; there is no default.

A facet type `F` is added to a product registry with `register_facet!(registry, key, F)` and read from the
data file table `[key]` by a method `CHESSCore.parse_facet(::Type{F}, fields)`. The table is a value
group, so it carries a `source`. A package other than CHESSCore registers its facets from `__init__`.
"""
abstract type Facet end

# registry name => (facet key => facet type)
const facet_types = Dict{Symbol,Dict{Symbol,DataType}}()

"""
    register_facet!(registry, key, F)

Allow entries of the registry called `registry` (such as `:labware` or `:heads`) to carry a facet of type
`F <: Facet` under the data file table `[key]`. Registering a key twice replaces it.
"""
function register_facet!(registry::Symbol,key::Symbol,::Type{F}) where {F<:Facet}
    get!(facet_types,registry,Dict{Symbol,DataType}())[key] = F
    nothing
end

"""
    facet_keys(registry)

The facet keys registered for the registry called `registry`, sorted.
"""
facet_keys(registry::Symbol) = sort!(collect(keys(get(facet_types,registry,Dict{Symbol,DataType}()))))

"""
    parse_facet(F, fields)

Build a facet of type `F` from the value group table `fields`. Extended by each facet type; use the
`read_*` helpers and [`read_choice`](@ref).
"""
function parse_facet end

"""
    read_choice(fields, key, choices; required=false)

The string at `key` as a `Symbol`, which must be one of `choices` (symbols). `missing` when absent and not
`required`.
"""
function read_choice(r::Fields,key::AbstractString,choices;required::Bool=false)
    v = read_string(r,key;required)
    v === missing && return missing
    s = Symbol(v)
    s in choices || fail(r,key,"\"$v\" is not one of $(join(choices,", "))")
    s
end

# Read the facets registered for `rname` out of the entry table `r`: the facets by key, and the source of each.
function _read_facets(rname::Symbol,r::Fields)
    facets = (;)
    sources = (;)
    for key in facet_keys(rname)
        g = read_group(r,string(key))
        g === missing && continue
        F = facet_types[rname][key]
        facet = parse_facet(F,g.fields)
        facet isa F || throw(ArgumentError("parse_facet for $F returned a $(typeof(facet))"))
        try
            validate(facet)
        catch e
            e isa ArgumentError || rethrow()
            fail(g.fields,nothing,e.msg)
        end
        facets = merge(facets,NamedTuple{(key,)}((facet,)))
        sources = merge(sources,NamedTuple{(key,)}((g.source,)))
    end
    facets, sources
end

"""
    Optics(wall_colour, bottom, uv_transparent, bottom_thickness)

How a product looks to a reader: the colour of its walls (`:clear`, `:black` or `:white`), its bottom
(`:clear`, `:black`, `:white` or `:open`), whether it transmits ultraviolet light, and the thickness of the
bottom for imaging. Unknown values are `missing`. A scheduler checks a [`ReadKind`](@ref) against these.

```toml
[optics]
wall_colour = "black"
bottom = "clear"
uv_transparent = false
bottom_thickness = "0.19 mm"
[optics.source]
kind = "document"
document = "Vendor specification sheet"
revision = "2024"
```
"""
struct Optics <: Facet
    wall_colour::Union{Missing,Symbol}
    bottom::Union{Missing,Symbol}
    uv_transparent::Union{Missing,Bool}
    bottom_thickness::Union{Missing,Unitful.Length}
end

const optics_colours = (:clear,:black,:white)
const optics_bottoms = (:clear,:black,:white,:open)

function _read_optional_bool(r::Fields,key::AbstractString)
    v = _take(r,key)
    v === missing && return missing
    v isa Bool || fail(r,key,"must be true or false, got $(repr(v))")
    v
end

function parse_facet(::Type{Optics},r::Fields)
    Optics(read_choice(r,"wall_colour",optics_colours),read_choice(r,"bottom",optics_bottoms),
        _read_optional_bool(r,"uv_transparent"),read_quantity(r,"bottom_thickness",u"mm"))
end

validate(::Facet) = nothing
function validate(o::Optics)
    ismissing(o.bottom_thickness) || o.bottom_thickness > zero(o.bottom_thickness) ||
        throw(ArgumentError("optics bottom thickness must be positive"))
end

"""
    Thermal(wall_thickness, bottom_thickness)

The thickness of a product's walls and bottom, which sets how fast heat crosses them in a thermal cycler.
Unknown values are `missing`.
"""
struct Thermal <: Facet
    wall_thickness::Union{Missing,Unitful.Length}
    bottom_thickness::Union{Missing,Unitful.Length}
end

parse_facet(::Type{Thermal},r::Fields) =
    Thermal(read_quantity(r,"wall_thickness",u"mm"),read_quantity(r,"bottom_thickness",u"mm"))

"""
    Gripping(surface, flange_width)

How a gripper takes a product: the `surface` it closes on (`:wall`, `:flange`, `:skirt` or `:lid`) and the
width of the flange, when there is one. Unknown values are `missing`.
"""
struct Gripping <: Facet
    surface::Union{Missing,Symbol}
    flange_width::Union{Missing,Unitful.Length}
end

const gripping_surfaces = (:wall,:flange,:skirt,:lid)
parse_facet(::Type{Gripping},r::Fields) =
    Gripping(read_choice(r,"surface",gripping_surfaces),read_quantity(r,"flange_width",u"mm"))

"""
    Sealing(lid, seal)

How a product is closed: the `lid` (`:none`, `:lid`, `:cap`, `:screw_cap`, `:snap_cap`) and the `seal`
(`:none`, `:adhesive_film`, `:heat_seal`, `:mat`, `:septum`) it takes or comes with. Unknown values are
`missing`.
"""
struct Sealing <: Facet
    lid::Union{Missing,Symbol}
    seal::Union{Missing,Symbol}
end

const sealing_lids = (:none,:lid,:cap,:screw_cap,:snap_cap)
const sealing_seals = (:none,:adhesive_film,:heat_seal,:mat,:septum)
parse_facet(::Type{Sealing},r::Fields) =
    Sealing(read_choice(r,"lid",sealing_lids),read_choice(r,"seal",sealing_seals))

"""
    facet(entry, key)

The facet stored under `key` (such as `:optics`) in a product, or `missing` when the product has none.
"""
facet(e::RegistryEntry,key::Symbol) = get(e.facets,key,missing)

"""
    facet_source(entry, key)

The [`Source`](@ref) of the facet `key`, or `missing` when the product has none.
"""
facet_source(e::RegistryEntry,key::Symbol) = get(e.sources,key,missing)
