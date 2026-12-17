"""
    _build_location(product,name::String,next_id::Function)

Build a [`Labware`](@ref) object graph for `product`, with a [`Well`](@ref) in each fused slot named after the
slot, column by column, obtaining each node's `location_id` from `next_id(name,what)`, where `what` is the capacity of the well
for a well and the product for the labware (see [`location_type_name`](@ref)). This is the shared, pure (no database calls) graph-construction logic behind both
`generate_location` (real, DB-backed, in CHESSDatabase) and [`build_location`](@ref) (no `location_id`,
in-memory only).
"""
function _build_location(product::_Product,name::String,next_id::Function;configuration=nothing)
    lw = Labware(next_id(name,product),name,product;configuration)
    if product isa LabwareProduct
        fused = _fused_slots(product)
        if !isempty(fused)
            ismissing(product.well) && throw(ArgumentError("product \"$(product.name)\" has fused slots but no well specification, so its wells have no capacity"))
            for s in fused
                w = Well(next_id(s.name,product.well.capacity),s.name,product.well.capacity)
                w.parent = lw
                push!(lw.children,w)
            end
        end
    end
    return lw
end

_next_ephemeral_id(nm,k) = nothing

"""
    location_type_name(x)

The string a database stores as the type of a location: the product name of a [`Labware`](@ref) (or of a
product), `"Well:<capacity in µL>"` for a [`Well`](@ref) (or a well capacity), and `"GenericLocation"` for a
[`GenericLocation`](@ref). Inverse of [`location_from_type_name`](@ref).
"""
location_type_name(p::RegistryEntry) = String(p.name)
location_type_name(c::Unitful.Volume) = "Well:" * string(Float64(ustrip(u"µL",c)))
location_type_name(x::Labware) = location_type_name(product(x))
location_type_name(x::Well) = location_type_name(wellcapacity(x))
location_type_name(::GenericLocation) = "GenericLocation"

"""
    location_from_type_name(type_name,location_id,name) -> Location

A bare location (no parent, children or contents) of the type [`location_type_name`](@ref) gives
`type_name`. A name that is neither a well, a registered product nor `"GenericLocation"` -- a type the
registry no longer has -- gives a [`GenericLocation`](@ref).
"""
function location_from_type_name(type_name::AbstractString,location_id,name::AbstractString)
    if startswith(type_name,"Well:")
        return Well(location_id,String(name),parse(Float64,type_name[6:end])*u"µL")
    end
    type_name == "GenericLocation" && return GenericLocation(location_id,String(name))
    p = try
        lookup_product(type_name)
    catch e
        e isa UnknownEntryError || rethrow()
        return GenericLocation(location_id,String(name))
    end
    return Labware(location_id,String(name),p)
end

"""
    build_location(product::Union{LabwareProduct,InstrumentProduct},name::String=string(UUIDs.uuid4()))
    build_location(configuration::InstrumentConfiguration,name::String=string(UUIDs.uuid4()))
    build_location(name::String=string(UUIDs.uuid4()))

Build a location entirely in memory -- no database calls are made, and `location_id` is `nothing` (see
[`is_committed`](@ref)). This is the default, ordinary way to get a `Location`: a plain in-memory Julia
object, nothing exceptional about it.

With a product it builds a [`Labware`](@ref), with a [`Well`](@ref) in each fused slot named after the slot
and the capacity of the product's well specification (for example `build_location(loc"WP96","Plate 1")`);
open slots start empty. With an [`InstrumentConfiguration`](@ref) it builds the configuration's instrument
and records the configuration, so the instrument has the capabilities of the heads the configuration
installs; the fixtures the configuration installs are not built. With only a name it builds a
[`GenericLocation`](@ref).

A location built this way cannot be passed to `upload`/`cache` (CHESSDatabase) until it's committed -- see
[`UncommittedLocationError`](@ref). To commit a subtree to a database, see `commit_location!`
(CHESSDatabase); to strip a committed location back down to an uncommitted one (e.g. to merge subtrees from
separate databases), see `release_location` (CHESSDatabase).

**Previewing hypothetical arrangements**: since nothing here is ever committed unless you choose to,
this is already the preview mechanism for anything that doesn't exist yet -- build it, mutate it
freely (`move_into!`, `drain!`, `lock!`, ...), inspect it, and simply never call `upload`/`cache` if
you decide not to keep it. There's no "restore" step, because nothing was ever committed. For
previewing a change to an already-committed location instead, see `reconstruct_location`
(CHESSDatabase).

See also: `generate_location`, `reconstruct_location`, `commit_location!`, `release_location` (all
CHESSDatabase).
"""
function build_location(product::_Product,name::AbstractString=string(UUIDs.uuid4()))
    return _build_location(product,String(name),_next_ephemeral_id)
end

function build_location(configuration::InstrumentConfiguration,name::AbstractString=string(UUIDs.uuid4()))
    return _build_location(configuration.instrument,String(name),_next_ephemeral_id;configuration)
end

function build_location(name::AbstractString=string(UUIDs.uuid4()))
    return GenericLocation(nothing,String(name))
end


"""
    plate_namer(row,col)

Return the microplate standard name for a row and col coordinate

Ex. plate_namer(1,1)  = "A1" , plate_namer(8,12) = "H12"
"""
function plate_namer(row,col)
    return alphabet_code(row) * string(col)
end


function alphabet_code(n)

    alphabet=collect('A':'Z')
    k=length(alphabet)
    return repeat(alphabet[mod(n-1,k)+1],cld(n,k))
end
