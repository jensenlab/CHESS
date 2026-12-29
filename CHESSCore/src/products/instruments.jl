"""
    InstrumentProduct

An instrument as the manufacturer makes it: identity (`name`, `vendor`, `catalog_number`, `product_name`,
optional `manufacturer_number` and `notes`), `body`, and `slots`, the deck and the head mounts. A mount is a
slot that accepts the interfaces of head products; a fixed head (the head of a Cobra) is a fused slot named
in `fixed_heads`, which maps the slot name to the installed [`HeadProduct`](@ref). Its capabilities are
those of its [`heads`](@ref). `sources` holds the source of each value group (`body`, `layout`).

Data file (`instruments/example_deck.toml`):

```toml
vendor = "Example Vendor"
catalog_number = "ED-1"
product_name = "Example liquid handler"

[body]
[body.shape]
kind = "box"
length = "800 mm"
width = "600 mm"
height = "700 mm"
[body.source]
kind = "estimate"
origin = "measured with a tape"

[layout]
[[layout.slots]]
name = "plate_position"
x = "200 mm"
y = "300 mm"
accepts = ["SBSFootprint"]
rotations = [0, 180]
[[layout.slots]]
name = "head"
x = "400 mm"
y = "100 mm"
fused = true
[layout.fixed_heads]
head = "example_head"
[layout.source]
kind = "document"
document = "Example Vendor site requirements"
revision = "5"
```
"""
struct InstrumentProduct <: RegistryEntry
    name::String
    vendor::String
    catalog_number::String
    product_name::String
    manufacturer_number::Union{Missing,String}
    notes::Union{Missing,String}
    body::Union{Missing,Shape}
    slots::Vector{Slot}
    fixed_heads::Dict{String,HeadProduct}
    facets::NamedTuple
    sources::NamedTuple
end

registry_name(::Type{InstrumentProduct}) = :instruments
identity_fields(::Type{InstrumentProduct}) = Tuple(f for f in fieldnames(InstrumentProduct) if f ∉ (:name,:notes))

function parse_entry(::Type{InstrumentProduct},name::String,r::Fields)
    id = _read_identity(r)
    body, body_source = _read_shape_group(r,"body")
    g = read_group(r,"layout")
    slots = Slot[]
    fixed = Dict{String,HeadProduct}()
    layout_source = missing
    if g !== missing
        layout_source = g.source
        slots = coalesce(read_slots(g.fields,"slots"),Slot[])
        t = read_table(g.fields,"fixed_heads")
        if t !== missing
            for slot in sort!(collect(keys(t.table)))
                fixed[slot] = read_reference(t,slot,HeadProduct)
            end
        end
    end
    facets, facet_sources = _read_facets(:instruments,r)
    sources = _set_source(_set_source((;),:body,body_source),:layout,layout_source)
    InstrumentProduct(name,id.vendor,id.catalog_number,id.product_name,id.manufacturer_number,id.notes,
        body,slots,fixed,facets,merge(sources,facet_sources))
end

function validate(p::InstrumentProduct)
    validate_slots(p.slots)
    for (slot,head) in p.fixed_heads
        s = findfirst(x -> x.name == slot,p.slots)
        s === nothing && throw(ArgumentError("instrument \"$(p.name)\" installs head \"$(head.name)\" in slot \"$slot\", which does not exist; slots: $(join(first([x.name for x in p.slots],20),", "))"))
        p.slots[s].fused || throw(ArgumentError("instrument \"$(p.name)\" installs head \"$(head.name)\" in slot \"$slot\", which is not a fused mount; declare the slot with fused = true"))
    end
end

physical(p::InstrumentProduct) = (body = p.body, slots = p.slots)

"""
    Installation(slot, product, placement)

A product installed in a slot of an instrument in an [`InstrumentConfiguration`](@ref): a
[`LabwareProduct`](@ref) (a fixture such as a tip rack) or a [`HeadProduct`](@ref) in a head mount, with its
[`Placement`](@ref).
"""
struct Installation
    slot::String
    product::Union{LabwareProduct,HeadProduct}
    placement::Placement
end

"""
    InstrumentConfiguration

A lab's setup of an instrument model: the [`InstrumentProduct`](@ref) and the product installed in each slot
(fixtures and mounted heads, each with its [`Placement`](@ref)). It names no scheduler and holds no
scheduler settings, so any scheduler reads the same entry. Fields: `name`, `description`, `instrument`,
`installed`.

Data file (`configurations/example_setup.toml`):

```toml
description = "Example handler with a tip rack at position 1 and the 8-channel head"
instrument = "example_deck"

[[installed]]
slot = "plate_position"
labware = "example_tip_rack"
rotation = 180

[[installed]]
slot = "mount"
head = "example_8_channel_head"
```

Each entry of `installed` names a `slot` and either a `labware` product or a `head` product, with optional
`anchor = [row, col]` (cell-grid slots), `rotation` (degrees) and `stack_end` (`"top"` or `"bottom"`).
"""
struct InstrumentConfiguration <: RegistryEntry
    name::String
    description::String
    instrument::InstrumentProduct
    installed::Vector{Installation}
end

registry_name(::Type{InstrumentConfiguration}) = :configurations
registry_directory(::Type{InstrumentConfiguration}) = "configurations"

function _read_placement(r::Fields)
    anchor = (1,1)
    v = _take(r,"anchor")
    if v !== missing
        (v isa AbstractVector && length(v) == 2 && all(x -> x isa Integer,v)) || fail(r,"anchor","must be [row, column] as two integers, got $(repr(v))")
        anchor = (Int(v[1]),Int(v[2]))
    end
    rotation = read_integer(r,"rotation";default=0)
    stack_end = coalesce(read_choice(r,"stack_end",(:top,:bottom)),:top)
    try
        Placement(anchor,rotation,stack_end)
    catch e
        e isa ArgumentError || rethrow()
        fail(r,"rotation",e.msg)
    end
end

function parse_entry(::Type{InstrumentConfiguration},name::String,r::Fields)
    description = read_string(r,"description")
    instrument = read_reference(r,"instrument",InstrumentProduct)
    installed = Installation[]
    for t in coalesce(read_tables(r,"installed"),Fields[])
        slot = read_string(t,"slot")
        has_labware, has_head = haskey(t.table,"labware"), haskey(t.table,"head")
        has_labware == has_head && fail(t,nothing,"name exactly one of labware = \"...\" or head = \"...\" for the product installed in slot \"$slot\"")
        product = has_labware ? read_reference(t,"labware",LabwareProduct) : read_reference(t,"head",HeadProduct)
        push!(installed,Installation(slot,product,_read_placement(t)))
    end
    InstrumentConfiguration(name,description,instrument,installed)
end

function validate(c::InstrumentConfiguration)
    slots = Dict(s.name => s for s in c.instrument.slots)
    inst = c.instrument.name
    occupied = Dict{String,Set{Tuple{Int,Int}}}()
    counts = Dict{String,Int}()
    for i in c.installed
        slot = get(slots,i.slot,nothing)
        slot === nothing && throw(ArgumentError("configuration \"$(c.name)\" installs \"$(i.product.name)\" in slot \"$(i.slot)\", but instrument \"$inst\" has no such slot; slots: $(join(first(sort!(collect(keys(slots))),20),", "))"))
        haskey(c.instrument.fixed_heads,i.slot) &&
            throw(ArgumentError("configuration \"$(c.name)\" installs \"$(i.product.name)\" in slot \"$(i.slot)\", which holds the fixed head \"$(c.instrument.fixed_heads[i.slot].name)\" of instrument \"$inst\""))
        n = get(counts,i.slot,0)
        slot.form isa Single && n >= 1 &&
            throw(ArgumentError("configuration \"$(c.name)\" installs more than one product in single-position slot \"$(i.slot)\""))
        f = fit(slot,Occupant(i.product),i.placement;occupied = get(occupied,i.slot,Set{Tuple{Int,Int}}()),count = n)
        f.allowed || throw(ArgumentError("configuration \"$(c.name)\" cannot install \"$(i.product.name)\" in slot \"$(i.slot)\" of \"$inst\": "*join(f.reasons,"; ")))
        counts[i.slot] = n+1
        union!(get!(occupied,i.slot,Set{Tuple{Int,Int}}()),f.cells)
    end
end

physical(c::InstrumentConfiguration) = physical(c.instrument)

"""
    heads(instrument)

The [`HeadProduct`](@ref)s of an instrument: for an [`InstrumentProduct`](@ref) its fixed heads, for an
[`InstrumentConfiguration`](@ref) its fixed heads and the heads installed in its mounts. Sorted by slot name.
"""
heads(p::InstrumentProduct) = HeadProduct[p.fixed_heads[k] for k in sort!(collect(keys(p.fixed_heads)))]
heads(c::InstrumentConfiguration) =
    vcat(heads(c.instrument),HeadProduct[i.product for i in sort(c.installed;by = i -> i.slot) if i.product isa HeadProduct])

const _Instrumented = Union{InstrumentProduct,InstrumentConfiguration}

actuatable_attributes(x::_Instrumented) = union(Set{Symbol}(),(actuatable_attributes(h) for h in heads(x))...)
performable_operations(x::_Instrumented) = union(Set{Function}(),(performable_operations(h) for h in heads(x))...)
readable_types(x::_Instrumented) = union(Set{Symbol}(),(readable_types(h) for h in heads(x))...)
is_capable(x::_Instrumented) = !isempty(heads(x))
