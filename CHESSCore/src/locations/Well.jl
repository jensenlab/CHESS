
"""
    mutable struct Well <: Location

Wells are special [`Location`](@ref) subtypes that contain a single [`Stock`](@ref) object.

A well's [`LocationKind`](@ref) (`kind`) determines its volume capacity in `kind.capacity`. `kind` is
a required, explicit constructor argument (not derived from the parent), so a well's capacity is
known immediately at construction, whether or not it has a parent yet.

Wells are only allowed to be located in [`Labware`](@ref) objects and cannot be moved from the
labware — they are physically fused to it.
"""
mutable struct Well <: Location
    const location_id::Union{Integer,Nothing}
    name::String
    const kind::LocationKind
    parent::Union{Labware,Nothing}
    stock::Stock
    attributes::AttributeDict
    reads::Vector{Read}
    is_active::Bool
    sterile::Bool
    function Well(location_id::Union{Integer,Nothing},name::String,kind::LocationKind;
            parent::Union{Labware,Nothing}=nothing,stock::Stock=Empty(),
            attributes::AttributeDict=AttributeDict(),reads::Vector{Read}=Read[],is_active::Bool=true,sterile::Bool=false)
        cap=wellcapacity(kind)
        if !isnothing(cap)
            (CHESSCore.volume_estimate(stock) <= cap) || throw(WellCapacityError(CHESSCore.volume_estimate(stock),cap))
        end
        new(location_id,name,kind,parent,stock,attributes,reads,is_active,sterile)
    end
end


AbstractTrees.ParentLinks(::Type{<:Well})=StoredParents()
# No parent_cost/child_cost overrides here -- Well uses the generic, kind-data-driven definitions
# (Occupancy.jl) like any other Location. The two real structural rules ("a Well never accepts
# children" and "a Well can't be independently relocated") are enforced directly, not by hijacking
# the occupancy-cost fallback: see add_to!(parent::Well,...) (movement.jl) for the former and
# can_move_into(::Location,child::Well) (movement.jl) for the latter.


"""
    wellcapacity(k::LocationKind)

Return the capacity of a well [`LocationKind`](@ref) as a `Unitful.Volume` quantity, or `nothing` if
`k` is not a well-shaped kind.
"""
function wellcapacity(k::LocationKind)
    return k.capacity
end

"""
    wellcapacity(w::Well)

Return the capacity of a well as a Unitful.Volume quantity

"""
function wellcapacity(w::Well)
    return wellcapacity(kind(w))
end


AbstractTrees.children(::Well) = ()



"""
    stock(::Well)

Access the [`Stock`](@ref) property of a well
"""
stock(x::Well)=x.stock

# all wells are always locked
is_locked(::Well)=true


"""
    is_sterile(well::Well)

Whether `well` is sterile. A new well is not. A well holding any [`Organism`](@ref) is not sterile,
whatever its sterile flag says. The flag is set by `observe!(well, :sterile, true)` and carried by
[`transfer!`](@ref) and [`discard!`](@ref) (see their `aseptic` keyword). It is separate from
[`sterilize!`](@ref), which removes organisms from the stock.
"""
is_sterile(w::Well)=w.sterile && isempty(organisms(stock(w)))

occupancy(::Well) = 1//1


function check_capacity(s::Stock,w::Well)
    a=volume_estimate(s)
    b=wellcapacity(w)
    if !isnothing(b)
        a <= b || throw(WellCapacityError(a,b))
    end
    nothing
end

function Base.show(io::IO,w::Well)
    print(io,name(w))
end

function lock!(::Well;instrument::Union{Location,Nothing}=nothing)
end

function unlock!(::Well;instrument::Union{Location,Nothing}=nothing)
end

function toggle_lock!(::Well;instrument::Union{Location,Nothing}=nothing)
end




"""
    empty!(x::Well)

Remove the stock contained in a well by setting it to `Empty()`

See also: [`Empty`](@ref). To preview this without mutating `x`, see
[`build_location`](@ref) (or CHESSDatabase's `reconstruct_location`).
"""
function empty!(x::Well)
    s=Empty()
    check_capacity(s,x)
    x.stock=s
    nothing
end

"""
    sterilize!(x::Well)

Remove any organisms from the [`Stock`](@ref) object contained in well `x`. To preview this without
mutating `x`, see [`build_location`](@ref) (or CHESSDatabase's `reconstruct_location`).
"""
function sterilize!(x::Well)
    st=stock(x);
    st_new=Stock(OrganismDict(),solids(st),liquids(st));
    check_capacity(st_new,x)
    x.stock=st_new;
    nothing
end

"""
    drain!(x::Well)

Remove all [`Species`](@ref) components from the [`Stock`](@ref) object contained in the well.

* `drain!` leaves behind any [`Organism`](@ref)s *

See also: [`sterilize!`](@ref),[`empty!`](@ref). To preview this without mutating `x`, see
[`build_location`](@ref) (or CHESSDatabase's `reconstruct_location`).
"""
function drain!(x::Well)
    st=stock(x);
    st_new=Stock(organisms(st),SolidDict(),LiquidDict())
    check_capacity(st_new,x)
    x.stock=st_new;
    nothing
end


"""
    withdraw!(donor::Well, quant::Union{Unitful.Volume,Unitful.Mass,Biomass}; class=nothing) -> Stock

Remove `quant` from `donor`'s [`Stock`](@ref) and return it as a new Stock.

With `class=nothing` (the default) the withdrawn Stock is a proportional slice of the well's contents:
withdrawing a quarter of the total quantity takes a quarter of every reagent and organism. `quant` must
have the same dimension (volume or mass) as the well's total quantity, otherwise an error is thrown.
An error is also thrown if the well is empty.

With `class` set, only one component class is withdrawn and every other component stays exactly as it was:

- `Liquid`: `quant` is a volume taken proportionally from the liquids; dissolved solids and organisms stay.
- `Solid`: `quant` is a mass taken proportionally from the solids.
- `Organism`: `quant` is a [`Biomass`](@ref) taken proportionally from the organisms.
- `Solution`: `quant` is a volume taken from the liquid phase, that is the liquids together with the
  solids dissolved in them, in proportion to the liquid volume. Organisms stay. (Here `Solution` names a
  class of components, not the [`Stock`](@ref) subtype.)

An `ArgumentError` is thrown for any other class, and an error if `quant` has the wrong dimension for the
class or the well holds none of that class. A [`MixingError`](@ref) is thrown if `quant` exceeds what the
well holds of the class. The donor's stock type follows its remaining contents, so removing the last of a
class can turn a [`Culture`](@ref) into a [`Mixture`](@ref) or an [`Empty`](@ref) stock.

See also: [`deposit!`](@ref), [`transfer!`](@ref).
"""
function withdraw!(donor::Well,quant::Union{Unitful.Volume,Unitful.Mass,Biomass};class=nothing)
    st=stock(donor)
    st isa Empty && error("cannot withdraw $quant from an empty well")
    if isnothing(class)
        q_tot=quantity(st)
        Unitful.dimension(q_tot) == Unitful.dimension(quant) || error("the withdrawl quantity dimension must be the same as the well's stock dimension")
        factor=Unitful.uconvert(NoUnits,quant/q_tot)
        st_out= factor*st
        donor.stock=st-st_out
        return st_out
    end
    st_out=_class_slice(st,quant,class)
    donor.stock=st-st_out
    return st_out
end

_scaled(d,factor)=typeof(d)(k=>v*factor for (k,v) in d)

# the part of `st` that withdrawing `quant` of `class` takes; every other component is left out
function _class_slice(st::Stock,quant,class)
    class in (Liquid,Solid,Organism,Solution) || throw(ArgumentError("class must be Liquid, Solid, Organism or Solution, not $class"))
    present,have,dim=if class===Solid
        solids(st),sum(values(solids(st));init=0u"g"),Unitful.dimension(u"g")
    elseif class===Organism
        organisms(st),sum(values(organisms(st));init=0u"OD*mL"),Unitful.dimension(u"OD*mL")
    else # Liquid and Solution are both measured as a volume of liquid
        liquids(st),sum(values(liquids(st));init=0u"mL"),Unitful.dimension(u"mL")
    end
    Unitful.dimension(quant)==dim || error("a $class quantity must have dimension $dim, not $(Unitful.dimension(quant))")
    isempty(present) && error("cannot withdraw $quant of $class: the well holds no $(lowercase(string(class)))")
    factor=Unitful.uconvert(NoUnits,quant/have)
    factor<=1 || throw(MixingError(class,"cannot withdraw $quant of $class: the well holds only $have"))
    zero_s=SolidDict(); zero_l=LiquidDict(); zero_o=OrganismDict()
    sl=class===Solid||class===Solution ? _scaled(solids(st),factor) : zero_s
    ll=class===Liquid||class===Solution ? _scaled(liquids(st),factor) : zero_l
    ol=class===Organism ? _scaled(organisms(st),factor) : zero_o
    return Stock(ol,sl,ll)
end

"""
    deposit!(recipient::Well, stock::Stock)

Add `stock` into `recipient`'s current [`Stock`](@ref), guarded by [`wellcapacity`](@ref) (throws
[`WellCapacityError`](@ref) if the combined stock would exceed it).

See also: [`withdraw!`](@ref), [`transfer!`](@ref).
"""
function deposit!(recipient::Well,stock::Stock)
    st=CHESSCore.stock(recipient)
    new_stock=st+stock
    check_capacity(new_stock,recipient)
    recipient.stock=new_stock
    nothing
end
