"""
    Head

Abstract type of an instrument's controller: the part that actuates attributes, performs operations and
produces reads (a pipetting head, a gripper, the optics of a reader, the thermostat of a freezer). CHESS
holds the generic part of a head; a package that needs to say more defines a concrete subtype, or a
[`Facet`](@ref) of [`HeadProduct`](@ref), for its own kind of head. A head is a registry entry.

A concrete head implements [`actuatable_attributes`](@ref), [`performable_operations`](@ref) and
[`readable_types`](@ref).
"""
abstract type Head <: RegistryEntry end

# The operations a head can be declared to perform: the mutating operations that take an `instrument`.
const operation_functions = Dict{Symbol,Function}(
    :move_into! => move_into!, :remove_from_parent! => remove_from_parent!, :transfer! => transfer!,
    :discard! => discard!, :set_attribute! => set_attribute!, :record_read! => record_read!, :observe! => observe!)

"""
    HeadProduct

A mountable or built-in head as a product. Fields: identity (`name`, `vendor`, `catalog_number`,
`product_name`, optional `manufacturer_number` and `notes`), `body` (the outer [`Shape`](@ref), for reach and
clearance), `interfaces` (the mount interfaces it presents, which an instrument's mount slots accept),
capabilities (`actuatable_attributes`, `performable_operations`, `readable_types`, sorted symbols), `facets`
(typed groups owned by CHESS or by a package) and `sources`.

Data file (`heads/example_head.toml`):

```toml
vendor = "Example Vendor"
catalog_number = "H-8"
product_name = "8-channel pipetting head"
interfaces = ["ExampleHeadMount"]

[capabilities]
performable_operations = ["transfer!"]
actuatable_attributes = []
readable_types = []
[capabilities.source]
kind = "document"
document = "Example Vendor manual"
revision = "3"
```

The capabilities are a value group (they carry a source). Attribute and read names must be registered
kinds; operation names are one of $(join(sort!(string.(keys(operation_functions))),", ")).
"""
struct HeadProduct <: Head
    name::String
    vendor::String
    catalog_number::String
    product_name::String
    manufacturer_number::Union{Missing,String}
    notes::Union{Missing,String}
    body::Union{Missing,Shape}
    interfaces::Vector{String}
    actuatable_attributes::Vector{Symbol}
    performable_operations::Vector{Symbol}
    readable_types::Vector{Symbol}
    facets::NamedTuple
    sources::NamedTuple
end

registry_name(::Type{HeadProduct}) = :heads
identity_fields(::Type{HeadProduct}) = Tuple(f for f in fieldnames(HeadProduct) if f ∉ (:name,:notes))

# A list of names that must be keys of `known`, as sorted symbols.
function _read_known_names(r::Fields,key::AbstractString,known,what::AbstractString)
    names = Symbol.(read_strings(r,key))
    for n in names
        n in known || fail(r,key,"unknown $what \"$n\"; known: "*join(first(sort!(string.(collect(known))),20),", "))
    end
    sort!(unique(names))
end

function parse_entry(::Type{HeadProduct},name::String,r::Fields)
    id = _read_identity(r)
    body, body_source = _read_shape_group(r,"body")
    interfaces = _read_interfaces(r)
    caps = read_group(r,"capabilities")
    attrs = ops = reads = Symbol[]
    if caps !== missing
        attrs = _read_known_names(caps.fields,"actuatable_attributes",keys(attribute_kinds),"attribute kind")
        ops = _read_known_names(caps.fields,"performable_operations",keys(operation_functions),"operation")
        reads = _read_known_names(caps.fields,"readable_types",keys(read_kinds),"read kind")
    end
    facets, facet_sources = _read_facets(:heads,r)
    sources = _set_source(_set_source((;),:body,body_source),:capabilities,caps === missing ? missing : caps.source)
    HeadProduct(name,id.vendor,id.catalog_number,id.product_name,id.manufacturer_number,id.notes,
        body,interfaces,attrs,ops,reads,facets,merge(sources,facet_sources))
end

validate(h::HeadProduct) = _check_presented(h.name,h.interfaces,h.body)

physical(h::HeadProduct) = (body = h.body, slots = Slot[])

"""
    actuatable_attributes(head)
    actuatable_attributes(instrument)

The names of the [`AttributeKind`](@ref)s a head can set, as a `Set{Symbol}`. For an instrument product or
configuration, the union over its [`heads`](@ref).
"""
actuatable_attributes(h::HeadProduct) = Set{Symbol}(h.actuatable_attributes)

"""
    performable_operations(head)
    performable_operations(instrument)

The operation functions (`transfer!`, `set_attribute!`, ...) a head can perform, as a `Set{Function}`. For
an instrument product or configuration, the union over its [`heads`](@ref).
"""
performable_operations(h::HeadProduct) = Set{Function}(operation_functions[o] for o in h.performable_operations)

"""
    readable_types(head)
    readable_types(instrument)

The names of the [`ReadKind`](@ref)s a head can produce, as a `Set{Symbol}`. For an instrument product or
configuration, the union over its [`heads`](@ref).
"""
readable_types(h::HeadProduct) = Set{Symbol}(h.readable_types)

"""
    is_capable(head)
    is_capable(instrument)

Whether a head, or an instrument with at least one [`head`](@ref heads), is capability-bearing.
"""
is_capable(::HeadProduct) = true
