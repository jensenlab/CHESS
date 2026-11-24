# Parts shared by the product entry types: identity fields, well specifications and materials by part.

# The identity every product carries, read from the top level of the entry table.
function _read_identity(r::Fields)
    (vendor = read_string(r,"vendor"),
     catalog_number = read_string(r,"catalog_number"),
     product_name = read_string(r,"product_name"),
     manufacturer_number = read_string(r,"manufacturer_number";required=false),
     notes = read_string(r,"notes";required=false))
end

# Read the value group `key` holding a shape at `[key.shape]`; returns (shape, source) or (missing, missing).
function _read_shape_group(r::Fields,key::AbstractString)
    g = read_group(r,key)
    g === missing && return missing, missing
    shape = read_shape(g.fields,"shape";required=true)
    shape, g.source
end

# The A1-corner-origin extent facts of a body shape, keyed the way interface predicates read them.
function _body_facts(body)
    ismissing(body) && return (;)
    x, y, z = dimensions(bounding_box(body))
    (length = x, width = y, height = z)
end

# Check each presented interface against the body facts; an interface whose predicate fails is an error.
function _check_presented(name::AbstractString,interfaces,body)
    facts = _body_facts(body)
    for i in interfaces
        check_interface(lookup_entry(HoldingInterface,i),facts) === false &&
            throw(ArgumentError("product \"$name\" presents interface \"$i\" but its body $(body) does not meet the interface's predicate"))
    end
end

"""
    WellSpec(shape, capacity, working_volume)

The wells of a product, shared by all its fused slots: the precise `shape` of one well (or `missing` when
only the capacity is known), the stated `capacity` as brim volume, and the `working_volume` the vendor
recommends (`missing` when not stated). Registration checks the capacity against the shape: a plain
[`Box`](@ref) is a coarse upper bound, and any other shape must hold a volume within 20 % of the stated
capacity.
"""
struct WellSpec
    shape::Union{Missing,Shape}
    capacity::Unitful.Volume
    working_volume::Union{Missing,Unitful.Volume}
end

const well_capacity_tolerance = 0.2

function validate(w::WellSpec)
    w.capacity > zero(w.capacity) || throw(ArgumentError("well capacity must be positive, got $(w.capacity)"))
    ismissing(w.working_volume) || 0u"mL" < w.working_volume <= w.capacity ||
        throw(ArgumentError("well working volume $(w.working_volume) must be positive and at most the capacity $(w.capacity)"))
    if !ismissing(w.shape)
        v = volume(w.shape)
        if w.shape isa Box
            w.capacity <= v*(1+well_capacity_tolerance) ||
                throw(ArgumentError("well capacity $(w.capacity) exceeds the volume $(v) of its box shape"))
        else
            abs(w.capacity-v) <= well_capacity_tolerance*v ||
                throw(ArgumentError("well capacity $(w.capacity) is not consistent with its shape ($(w.shape) holds $(v)); check the units or the shape"))
        end
    end
end

# Reads `[well]`: a value group with `capacity`, optional `working_volume` and `[well.shape]`.
function _read_well(r::Fields)
    g = read_group(r,"well")
    g === missing && return missing, missing
    shape = read_shape(g.fields,"shape")
    capacity = read_quantity(g.fields,"capacity",u"mL";required=true)
    working = read_quantity(g.fields,"working_volume",u"mL")
    w = WellSpec(shape,capacity,working)
    try
        validate(w)
    catch e
        e isa ArgumentError || rethrow()
        fail(g.fields,nothing,e.msg)
    end
    w, g.source
end

"""
    PartMaterial(material, overrides, source)

The [`Material`](@ref) a named part of a product is made of, any [`PropertyOverride`](@ref)s the product has
for that part (each with its own source), and the [`Source`](@ref) of the assignment.
"""
struct PartMaterial
    material::Material
    overrides::Vector{PropertyOverride}
    source::Source
end

const _override_dimension = (max_temperature = u"K", min_temperature = u"K", short_wavelength_cutoff = u"nm")

# Reads `[materials.<part>]` groups: `material`, optional `[[materials.<part>.overrides]]`, `[materials.<part>.source]`.
function _read_materials(r::Fields)
    t = read_table(r,"materials")
    t === missing && return Dict{String,PartMaterial}()
    parts = Dict{String,PartMaterial}()
    for part in sort!(collect(keys(t.table)))
        g = read_group(t,part)
        material = read_reference(g.fields,"material",Material)
        overrides = PropertyOverride[]
        for o in coalesce(read_tables(g.fields,"overrides"),Fields[])
            prop = read_choice(o,"property",material_properties;required=true)
            value = read_quantity(o,"value",_override_dimension[prop];required=true)
            src = read_source(o)
            push!(overrides,PropertyOverride(prop,value,src))
        end
        parts[part] = PartMaterial(material,overrides,g.source)
    end
    parts
end

# Slots that are fused take the well shape as their envelope when they do not give one.
function _with_well_envelopes(slots::Vector{Slot},well)
    (ismissing(well) || ismissing(well.shape)) && return slots
    map(slots) do s
        s.fused && ismissing(s.envelope) ? Slot(s.name,s.centre,s.form,well.shape,true,s.accepts,s.rotations) : s
    end
end

# Reads `[layout]`: a value group holding the `[[layout.slots]]` list.
function _read_layout(r::Fields)
    g = read_group(r,"layout")
    g === missing && return Slot[], missing
    slots = read_slots(g.fields,"slots";required=true)
    slots, g.source
end

function _read_interfaces(r::Fields,key::AbstractString="interfaces")
    names = read_strings(r,key)
    for n in names
        try
            lookup_entry(HoldingInterface,n)
        catch e
            e isa UnknownEntryError || rethrow()
            fail(r,key,sprint(showerror,e))
        end
    end
    sort!(unique(names))
end

_set_source(sources::NamedTuple,key::Symbol,src) = ismissing(src) ? sources : merge(sources,NamedTuple{(key,)}((src,)))

"""
    LabwareProduct

A specific physical item: a plate, tube, rack, bottle, tip box or fixture. It is the modeled entity; a black
and a clear 96-well plate are two products. Fields:

- identity: `name` (stable registry name), `vendor`, `catalog_number`, `product_name`, optional
  `manufacturer_number` and `notes` (`notes` is not part of the content hash);
- structure: `body`, the outer [`Shape`](@ref); `slots`, the explicit slot list; `well`, the
  [`WellSpec`](@ref) shared by the fused slots (`missing` when not known);
- `interfaces`: the holding interfaces the product presents, checked against its body by each interface's
  predicate;
- `materials`: a [`PartMaterial`](@ref) per named part;
- `sterile`: whether it is supplied sterile (`missing` when unknown); sterility of an instance is state;
- `facets`: the optional [`Facet`](@ref) groups present, such as [`Optics`](@ref);
- `sources`: the [`Source`](@ref) of each value group (`body`, `layout`, `well`, `supply`, each facet, and
  `materials` for the sources of the parts).

Value groups are tables with a `source`; a value no source supports is left out and reads as `missing`.

Data file (`labware/example_plate.toml`):

```toml
vendor = "Example Vendor"
catalog_number = "EV-96-F"
product_name = "96-well flat-bottom plate"
interfaces = ["SBSFootprint"]

[body]
[body.shape]
kind = "rounded_box"
length = "127.76 mm"
width = "85.48 mm"
height = "14.35 mm"
corner_radius = "3 mm"
[body.source]
kind = "document"
document = "Example Vendor drawing"
revision = "A"

[layout]
[[layout.slots]]
builder = "grid"
origin_x = "14.38 mm"
origin_y = "11.24 mm"
pitch_x = "9 mm"
pitch_y = "9 mm"
rows = 8
cols = 12
fused = true
[layout.source]
kind = "document"
document = "Example Vendor drawing"
revision = "A"

[well]
capacity = "360 µL"
working_volume = "200 µL"
[well.shape]
kind = "cylinder"
diameter = "6.8 mm"
height = "10.7 mm"
[well.source]
kind = "document"
document = "Example Vendor specification sheet"
revision = "2024"

[materials.body]
material = "polystyrene"
[materials.body.source]
kind = "document"
document = "Example Vendor specification sheet"
revision = "2024"

[supply]
sterile = true
[supply.source]
kind = "document"
document = "Example Vendor specification sheet"
revision = "2024"

[optics]
wall_colour = "clear"
bottom = "clear"
uv_transparent = false
[optics.source]
kind = "document"
document = "Example Vendor specification sheet"
revision = "2024"
```

A `family = "sbs_plate"` with `[family_args]` supplies most of this; see [`register_family!`](@ref).
"""
struct LabwareProduct <: RegistryEntry
    name::String
    vendor::String
    catalog_number::String
    product_name::String
    manufacturer_number::Union{Missing,String}
    notes::Union{Missing,String}
    body::Union{Missing,Shape}
    slots::Vector{Slot}
    well::Union{Missing,WellSpec}
    interfaces::Vector{String}
    materials::Dict{String,PartMaterial}
    sterile::Union{Missing,Bool}
    facets::NamedTuple
    sources::NamedTuple
end

registry_name(::Type{LabwareProduct}) = :labware
identity_fields(::Type{LabwareProduct}) = Tuple(f for f in fieldnames(LabwareProduct) if f ∉ (:name,:notes))

function parse_entry(::Type{LabwareProduct},name::String,r::Fields)
    id = _read_identity(r)
    body, body_source = _read_shape_group(r,"body")
    slots, layout_source = _read_layout(r)
    well, well_source = _read_well(r)
    interfaces = _read_interfaces(r)
    materials = _read_materials(r)
    sterile = missing
    supply = read_group(r,"supply")
    if supply !== missing
        sterile = _read_optional_bool(supply.fields,"sterile")
    end
    facets, facet_sources = _read_facets(:labware,r)
    sources = (;)
    sources = _set_source(sources,:body,body_source)
    sources = _set_source(sources,:layout,layout_source)
    sources = _set_source(sources,:well,well_source)
    sources = _set_source(sources,:supply,supply === missing ? missing : supply.source)
    if !isempty(materials)
        parts = sort!(collect(keys(materials)))
        sources = merge(sources,(materials = NamedTuple{Tuple(Symbol.(parts))}(Tuple(materials[p].source for p in parts)),))
    end
    sources = merge(sources,facet_sources)
    LabwareProduct(name,id.vendor,id.catalog_number,id.product_name,id.manufacturer_number,id.notes,
        body,_with_well_envelopes(slots,well),well,interfaces,materials,sterile,facets,sources)
end

function validate(p::LabwareProduct)
    validate_slots(p.slots)
    any(s -> s.fused,p.slots) || ismissing(p.well) ||
        throw(ArgumentError("product \"$(p.name)\" has a well specification but no fused slot to hold wells"))
    _check_presented(p.name,p.interfaces,p.body)
end

"""
    physical(product)

The physical description of a product that placement and rendering read: a `NamedTuple` with the outer
`body` shape (`missing` when unknown) and the `slots`.
"""
physical(p::LabwareProduct) = (body = p.body, slots = p.slots)

"""
    product_material(product, part)

The [`Material`](@ref) of the named `part` (such as `"body"`), or `missing` when the product does not say.
"""
function product_material(p::LabwareProduct,part::AbstractString)
    haskey(p.materials,part) ? p.materials[part].material : missing
end

"""
    product_property(product, part, property)

The value of the material `property` (`:max_temperature`, `:min_temperature` or
`:short_wavelength_cutoff`) for the named `part`, with the product's own override applied; `missing` when
the part or the value is unknown. See [`material_property`](@ref).
"""
function product_property(p::LabwareProduct,part::AbstractString,property::Symbol)
    haskey(p.materials,part) || return missing
    pm = p.materials[part]
    material_property(pm.material,property,pm.overrides)
end

"""
    product_property_source(product, part, property)

The [`Source`](@ref) of the value [`product_property`](@ref) returns, or `missing` when it is unknown.
"""
function product_property_source(p::LabwareProduct,part::AbstractString,property::Symbol)
    haskey(p.materials,part) || return missing
    pm = p.materials[part]
    property_source(pm.material,property,pm.overrides)
end
