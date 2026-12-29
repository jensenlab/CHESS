"""
    Material(name, description, max_temperature, min_temperature, short_wavelength_cutoff, sources)

A material a labware product is made of. The properties are the ones a consumer reads: the temperature
range (`max_temperature`, `min_temperature`, from which autoclave and freezer eligibility derive) and the
shortest wavelength the material transmits (`short_wavelength_cutoff`, which decides whether it is
UV-transparent). A property no source supports is `missing`. `sources` holds the [`Source`](@ref) of
each value group, `:temperature` and `:optics`.

Data file (`materials/polypropylene.toml`):

```toml
description = "Polypropylene homopolymer"

[temperature]
max = "121 °C"
min = "-20 °C"
[temperature.source]
kind = "document"
document = "Supplier material data sheet"
revision = "B"

[optics]
short_wavelength_cutoff = "300 nm"
[optics.source]
kind = "estimate"
origin = "typical transmission edge of clear polypropylene"
```
"""
struct Material <: RegistryEntry
    name::String
    description::String
    max_temperature::Union{Missing,Unitful.Temperature}
    min_temperature::Union{Missing,Unitful.Temperature}
    short_wavelength_cutoff::Union{Missing,Unitful.Length}
    sources::NamedTuple
end

registry_name(::Type{Material}) = :materials

function parse_entry(::Type{Material},name::String,r::Fields)
    description = read_string(r,"description")
    max_t = min_t = cutoff = missing
    sources = (;)
    temperature = read_group(r,"temperature")
    if temperature !== missing
        max_t = read_quantity(temperature.fields,"max",u"K")
        min_t = read_quantity(temperature.fields,"min",u"K")
        sources = merge(sources,(temperature = temperature.source,))
    end
    optics = read_group(r,"optics")
    if optics !== missing
        cutoff = read_quantity(optics.fields,"short_wavelength_cutoff",u"nm")
        sources = merge(sources,(optics = optics.source,))
    end
    Material(name,description,max_t,min_t,cutoff,sources)
end

function validate(m::Material)
    if !ismissing(m.max_temperature) && !ismissing(m.min_temperature) && m.max_temperature <= m.min_temperature
        throw(ArgumentError("material \"$(m.name)\": max temperature $(m.max_temperature) must exceed min temperature $(m.min_temperature)"))
    end
    ismissing(m.short_wavelength_cutoff) || m.short_wavelength_cutoff > zero(m.short_wavelength_cutoff) ||
        throw(ArgumentError("material \"$(m.name)\": short wavelength cutoff must be positive"))
end

"""
    max_temperature(material)
    min_temperature(material)
    short_wavelength_cutoff(material)

A property of a [`Material`](@ref), or `missing` when it is unknown.
"""
max_temperature(m::Material) = m.max_temperature
min_temperature(m::Material) = m.min_temperature
short_wavelength_cutoff(m::Material) = m.short_wavelength_cutoff

const material_properties = (:max_temperature,:min_temperature,:short_wavelength_cutoff)
const _property_group = (max_temperature = :temperature, min_temperature = :temperature, short_wavelength_cutoff = :optics)

"""
    PropertyOverride(property, value, source)

A product's own value for a material `property` (`:max_temperature`, `:min_temperature` or
`:short_wavelength_cutoff`), with the [`Source`](@ref) that supports it, such as a printed grid that
makes a polypropylene plate not autoclavable.
"""
struct PropertyOverride{T<:Unitful.AbstractQuantity}
    property::Symbol
    value::T
    source::Source
    function PropertyOverride(property::Symbol,value::T,source::Source) where {T<:Unitful.AbstractQuantity}
        property in material_properties || throw(ArgumentError("$property is not a material property; use one of $(join(material_properties,", "))"))
        new{T}(property,value,source)
    end
end

function _override(property::Symbol,overrides)
    idx = findlast(o -> o.property === property,collect(overrides))
    idx === nothing ? nothing : collect(overrides)[idx]
end

"""
    material_property(material, property, overrides=())

The value of `property` for a product made of `material`: the product's [`PropertyOverride`](@ref) when
`overrides` has one for it, otherwise the material's value (`missing` if unknown).
"""
function material_property(m::Material,property::Symbol,overrides=())
    property in material_properties || throw(ArgumentError("$property is not a material property; use one of $(join(material_properties,", "))"))
    o = _override(property,overrides)
    o === nothing ? getproperty(m,property) : o.value
end

"""
    property_source(material, property, overrides=())

The [`Source`](@ref) of the value [`material_property`](@ref) returns, or `missing` when the value is
unknown.
"""
function property_source(m::Material,property::Symbol,overrides=())
    o = _override(property,overrides)
    o !== nothing && return o.source
    ismissing(getproperty(m,property)) ? missing : getproperty(m.sources,_property_group[property])
end
