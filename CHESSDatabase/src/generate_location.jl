"""
    generate_location(product::Union{LabwareProduct,InstrumentProduct},name::String=string(UUIDs.uuid4()))
    generate_location(configuration::InstrumentConfiguration,name::String=string(UUIDs.uuid4()))
    generate_location(name::String)

Generate a real, database-tracked [`Labware`](@ref) of `product` (or of the instrument of `configuration`,
with the configuration recorded), with an empty well in each fused slot, or a database-tracked
[`GenericLocation`](@ref) with only a name.

See also: [`build_location`](@ref).
"""
function generate_location(product::Union{LabwareProduct,InstrumentProduct},name::String=string(UUIDs.uuid4());configuration=nothing)
    function next_id(nm,k)
        upload_location_type(k)
        return upload_new_location(nm,k;configuration=k === product ? configuration : nothing)
    end
    lw=CHESSCore._build_location(product,name,next_id;configuration)
    cache(lw)
    upload_containment(lw)
    cache.(children(lw))
    return lw
end

generate_location(configuration::InstrumentConfiguration,name::String=string(UUIDs.uuid4())) =
    generate_location(configuration.instrument,name;configuration)

function generate_location(name::String)
    id=upload_new_location(name,GenericLocation(nothing,name))
    loc=GenericLocation(id,name)
    cache(loc)
    return loc
end
