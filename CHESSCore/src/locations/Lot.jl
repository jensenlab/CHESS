"""
    struct Lot

The provenance of a received [`Labware`](@ref) such as a reagent bottle: which product it is, which
manufacturing lot, how much was purchased, and when it arrived. A lot is recorded once, with
[`observe!`](@ref), and does not change as the bottle is used. What remains in the bottle is its stock,
which the ledger tracks.

The product is named by its `supplier` and `catalog_number`, matching a [`ReagentProduct`](@ref). The
`lot` is the manufacturer's lot number. The optional `gtin` is the product's global trade item number
from the barcode, `quantity` is the nominal amount purchased (a mass, volume, or amount), `cost` is what
the whole quantity cost, `received` is the date it arrived, `expires` is the date after which the lot
should not be used, and `notes` is free text. The cost is a plain number in whatever currency the lab
uses. The expiry is a property of the lot rather than of its identity: `==` and `hash` ignore it, so a lot
observed again with an expiry, or with another one, is still the same lot. The cost of material made from the lot is the cost of the
quantity of it that went in, found by tracing the material back to the lot.

```julia
julia> Lot("Sigma-Aldrich","258148","MKCS9055";quantity=2.5u"L",gtin="04061837736162")
Sigma-Aldrich 258148 lot MKCS9055

julia> Lot(ReagentProduct("Sigma-Aldrich";catalog_number="258148"),"MKCS9055")
Sigma-Aldrich 258148 lot MKCS9055
```

One lot is reserved: [`untraced_lot`](@ref) stands for material that no purchased lot accounts for. It
cannot be constructed with `Lot(...)` or observed on a labware.
"""
struct Lot
    supplier::String
    catalog_number::String
    lot::String
    gtin::Union{String,Missing}
    quantity::Union{Unitful.Quantity,Missing}
    cost::Union{Float64,Missing}
    received::Union{Date,Missing}
    expires::Union{Date,Missing}
    notes::Union{String,Missing}
    function Lot(supplier::AbstractString,catalog_number::AbstractString,lot::AbstractString,gtin,quantity,cost,received,expires,notes;
            reserved::Bool=false)
        reserved || supplier == _untraced_supplier && throw(ArgumentError("the supplier $(repr(supplier)) is reserved for the untraced lot"))
        for (field,value) in (("supplier",supplier),("catalog number",catalog_number),("lot",lot))
            isempty(strip(value)) && throw(ArgumentError("a Lot needs a $field"))
        end
        ismissing(quantity) || Unitful.dimension(quantity) in (Unitful.𝐌,Unitful.𝐋^3,Unitful.𝐍) ||
            throw(ArgumentError("a Lot's quantity is a mass, volume, or amount, not $quantity"))
        ismissing(quantity) || ustrip(quantity) > 0 || throw(DomainError(quantity,"a Lot's quantity must be positive"))
        ismissing(cost) || cost >= 0 || throw(DomainError(cost,"a Lot's cost must not be negative"))
        optional(x) = ismissing(x) ? missing : String(x)
        new(String(supplier),String(catalog_number),String(lot),optional(gtin),quantity,ismissing(cost) ? missing : Float64(cost),received,expires,optional(notes))
    end
end

function Lot(supplier::AbstractString,catalog_number::AbstractString,lot::AbstractString;
        gtin=missing,quantity=missing,cost=missing,received=missing,expires=missing,notes=missing)
    return Lot(supplier,catalog_number,lot,gtin,quantity,cost,received,expires,notes)
end

# The supplier of the reserved untraced lot. A real supplier cannot be given this name, so the untraced lot is
# never confused with a purchased one.
const _untraced_supplier = "<untraced>"

"""
    untraced_lot

The reserved [`Lot`](@ref) that stands for material no purchased lot accounts for. A package that traces the contents of a well
credits to it the part of an observed amount that exceeds what the traced history of the well holds. It has
no cost or quantity, cannot be built with `Lot(...)` (a supplier named `"<untraced>"` is refused), and cannot
be observed on a labware. Test for it with [`is_untraced`](@ref).
"""
const untraced_lot = Lot(_untraced_supplier,"untraced","untraced",missing,missing,missing,missing,missing,missing;reserved=true)

"""
    is_untraced(lot) -> Bool

Whether `lot` is the reserved [`untraced_lot`](@ref). A missing lot or `nothing` is not.
"""
is_untraced(lot) = lot isa Lot && lot.supplier == _untraced_supplier

# the expiry is not part of a lot's identity
const _lot_identity_fields = filter(!=(:expires),collect(fieldnames(Lot)))
Base.:(==)(a::Lot,b::Lot) = all(f->isequal(getfield(a,f),getfield(b,f)),_lot_identity_fields)
Base.hash(a::Lot,h::UInt) = foldl((acc,f)->hash(getfield(a,f),acc),_lot_identity_fields;init=hash(:Lot,h))

function Base.show(io::IO,l::Lot)
    print(io,l.supplier," ",l.catalog_number," lot ",l.lot)
end
