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
# registry name => facet keys whose entries keep the data table (see `RawFacet`)
const lazy_facets = Dict{Symbol,Set{Symbol}}()

"""
    RawFacet(key, file, table)

The data table of a facet that no registered facet type has claimed, or that its package registered with
`lazy=true`. A library loads when its lab module registers, which can be before the package that owns a
facet has defined its type, so the table is kept as read and an entry's hash covers the table itself. The
owner's type reads it with [`facet`](@ref), which parses it on each call.
"""
struct RawFacet <: Facet
    key::Symbol
    file::String
    table::Dict{String,Any}
end

canonical(f::RawFacet) = "raw("*canonical(f.key)*","*canonical(f.table)*")" # the file path is not identity

"""
    register_facet!(registry, key, F; lazy=false)

Allow entries of the registry called `registry` (such as `:labware` or `:heads`) to carry a facet of type
`F <: Facet` under the data file table `[key]`. Registering a key twice replaces it.

With `lazy=true` entries keep the table as a [`RawFacet`](@ref) and [`facet`](@ref) parses it on use. A
package that defines a facet for data in another package's library registers it this way, because that
library loads before the package's `__init__` runs. Entries already loaded are parsed once to check them,
so a table that does not fit the type is an error at registration.
"""
function register_facet!(registry::Symbol,key::Symbol,::Type{F};lazy::Bool=false) where {F<:Facet}
    get!(facet_types,registry,Dict{Symbol,DataType}())[key] = F
    lazy ? push!(get!(lazy_facets,registry,Set{Symbol}()),key) : delete!(get!(lazy_facets,registry,Set{Symbol}()),key)
    if lazy && haskey(registries,registry)
        for e in values(registries[registry].entries)
            get(e.facets,key,nothing) isa RawFacet && facet(e,key)
        end
    end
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
function _parse_facet(F::Type,g::Group)
    facet = parse_facet(F,g.fields)
    facet isa F || throw(ArgumentError("parse_facet for $F returned a $(typeof(facet))"))
    try
        validate(facet)
    catch e
        e isa ArgumentError || rethrow()
        fail(g.fields,nothing,e.msg)
    end
    facet
end

function _read_facets(rname::Symbol,r::Fields)
    facets = (;)
    sources = (;)
    for key in facet_keys(rname)
        g = read_group(r,string(key))
        g === missing && continue
        F = facet_types[rname][key]
        facet = _parse_facet(F,g)
        if key in get(lazy_facets,rname,Set{Symbol}())
            # the table is kept as read, with no source of its own, so the entry's identity is the same
            # whether its library loaded before or after the facet type registered
            facets = merge(facets,NamedTuple{(key,)}((RawFacet(key,r.file,Dict{String,Any}(g.fields.table)),)))
            continue
        end
        facets = merge(facets,NamedTuple{(key,)}((facet,)))
        sources = merge(sources,NamedTuple{(key,)}((g.source,)))
    end
    # tables no facet type claims belong to a package that has not registered its facet yet
    for k in sort!(collect(setdiff(keys(r.table),r.used)))
        r.table[k] isa AbstractDict || continue
        push!(r.used,k)
        facets = merge(facets,NamedTuple{(Symbol(k),)}((RawFacet(Symbol(k),r.file,Dict{String,Any}(r.table[k])),)))
    end
    facets, sources
end

# The facet of a raw table, parsed by the registered type; `missing` when no type is registered for it.
function _resolve_facet(e::RegistryEntry,f::RawFacet)
    rname = registry_name(typeof(e))
    F = get(get(facet_types,rname,Dict{Symbol,DataType}()),f.key,nothing)
    F === nothing && return missing, missing
    t = Fields(f.file,String[string(f.key)],Dict{String,Any}(f.table),Set{String}(),Fields[])
    g = Group(t,read_source(t))
    parsed = _parse_facet(F,g)
    _check_unused(t)
    parsed, g.source
end

"""
    unclaimed_facets()

The facet tables of registered entries that no registered facet type claims, as `(registry, entry, key)`
tuples. A misspelt facet name shows up here.
"""
function unclaimed_facets()
    out = Tuple{Symbol,String,Symbol}[]
    for (rname,reg) in registries, (n,e) in reg.entries
        hasproperty(e,:facets) || continue
        for (k,f) in pairs(e.facets)
            f isa RawFacet && !haskey(get(facet_types,rname,Dict{Symbol,DataType}()),k) && push!(out,(rname,n,k))
        end
    end
    sort!(out)
end

"""
    Optics(wall_colour, bottom, uv_transparent, bottom_thickness, bottom_material)

How a product looks to a reader: the colour of its walls (`:clear`, `:black` or `:white`), its bottom
(`:clear`, `:black`, `:white` or `:open`), whether it transmits ultraviolet light, the thickness of the
bottom for imaging, and the [`Material`](@ref) of the bottom (such as glass, polystyrene or cyclic olefin
copolymer; a reference to an entry of the material library). Unknown values are `missing`. A scheduler
checks a [`ReadKind`](@ref) against these.

```toml
[optics]
wall_colour = "black"
bottom = "clear"
uv_transparent = false
bottom_thickness = "0.19 mm"
bottom_material = "cyclic_olefin_copolymer"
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
    bottom_material::Union{Missing,Material}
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
        _read_optional_bool(r,"uv_transparent"),read_quantity(r,"bottom_thickness",u"mm"),
        read_reference(r,"bottom_material",Material;required=false))
end

validate(::Facet) = nothing
function validate(o::Optics)
    ismissing(o.bottom_thickness) || o.bottom_thickness > zero(o.bottom_thickness) ||
        throw(ArgumentError("optics bottom thickness must be positive"))
end

"""
    Thermal(wall_thickness, bottom_thickness, thermal_contact)

The thickness of a product's walls and bottom, which sets how fast heat crosses them in a thermal cycler,
and how it sits on a block: `thermal_contact` is `:skirted`, `:semi_skirted` or `:unskirted`. Unknown values
are `missing`; in a data file the contact may be omitted or written `"unknown"`, and both read as `missing`.
"""
struct Thermal <: Facet
    wall_thickness::Union{Missing,Unitful.Length}
    bottom_thickness::Union{Missing,Unitful.Length}
    thermal_contact::Union{Missing,Symbol}
end

const thermal_contacts = (:skirted,:semi_skirted,:unskirted)
function _read_thermal_contact(r::Fields)
    v = read_string(r,"thermal_contact";required=false)
    (v === missing || v == "unknown") && return missing
    c = Symbol(v)
    c in thermal_contacts || fail(r,"thermal_contact","\"$v\" is not one of $(join(thermal_contacts,", ")), or unknown")
    c
end

parse_facet(::Type{Thermal},r::Fields) =
    Thermal(read_quantity(r,"wall_thickness",u"mm"),read_quantity(r,"bottom_thickness",u"mm"),_read_thermal_contact(r))

"""
    Gripping(surface, flange_width, skirt_height)

How a gripper takes a product: the `surface` it closes on (`:wall`, `:flange`, `:skirt` or `:lid`), the
width of the flange, when there is one, and the height of the skirt, which matters when the surface is
the skirt. Unknown values are `missing`.
"""
struct Gripping <: Facet
    surface::Union{Missing,Symbol}
    flange_width::Union{Missing,Unitful.Length}
    skirt_height::Union{Missing,Unitful.Length}
end

const gripping_surfaces = (:wall,:flange,:skirt,:lid)
parse_facet(::Type{Gripping},r::Fields) =
    Gripping(read_choice(r,"surface",gripping_surfaces),read_quantity(r,"flange_width",u"mm"),read_quantity(r,"skirt_height",u"mm"))
function validate(g::Gripping)
    ismissing(g.skirt_height) || g.skirt_height > zero(g.skirt_height) ||
        throw(ArgumentError("gripping skirt height must be positive"))
end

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
function facet(e::RegistryEntry,key::Symbol)
    f = get(e.facets,key,missing)
    f isa RawFacet ? first(_resolve_facet(e,f)) : f
end

"""
    facet_source(entry, key)

The [`Source`](@ref) of the facet `key`, or `missing` when the product has none.
"""
function facet_source(e::RegistryEntry,key::Symbol)
    f = get(e.facets,key,missing)
    f isa RawFacet ? last(_resolve_facet(e,f)) : get(e.sources,key,missing)
end
