
# internal constants and methods 
const roundtolerance=4
prefquantunits(::AbstractSolid)=u"g"
prefquantunits(::Liquid)=u"mL"

SolidDict=Dict{AbstractSolid,Unitful.Mass}
LiquidDict=Dict{Liquid,Unitful.Volume}

"""
    const Biomass

Quantity type for tracking how much of a [`Strain`](@ref) is present in a [`Culture`](@ref).
Dimensionally `OD * Volume` (reusing `JensenLabUnits.AbsorbanceVolume`), so `biomass/volume`
recovers an OD reading by construction. `Biomass` is an absolute, conserved quantity -- like
`Unitful.Mass` for a [`Solid`](@ref) -- not a value derived from a Culture's current liquid volume.
"""
const Biomass = JensenLabUnits.AbsorbanceVolume

OrganismDict=Dict{Strain,Biomass}


"""
    abstract type Stock end 

`Stock` objects represent combinations of organisms and chemicals quantities. 

"""
abstract type Stock end 

"""
    struct Empty <:Stock end 

Singleton type that represents an empty Stock object.
"""    
struct Empty <:Stock end 
  



"""
    struct Mixture <:Stock 

`Mixture` objects are stocks that only contain [`Solid`](@ref) components. Mixtures must contain at least one solid. (Otherwise, they would be [`Empty`](@ref) stocks.)

"""
struct Mixture <:Stock  
    solids::SolidDict
    function Mixture(solids)
        for solid in reagents(solids)
            x=ustrip(solids[solid])
            x >= 0 || throw(DomainError(x,"$solid must have a non-negative mass")) 
        end 
        length(solids) >= 1 || throw(DomainError(length(solids),"mixtures must contain at least one solid"))
        new(solids)
    end 
end 


"""
    struct Solution <:Stock 

`Solution` objects are stocks that only contain at least one [`Liquid`](@ref) component but no organisms. Solutions may contain any number of [`Solid`](@ref) components

"""
struct Solution <: Stock 
    solids::SolidDict
    liquids::LiquidDict
    function Solution(solids,liquids)  
        # test for issues 
        for solid in reagents(solids)
            x=ustrip(solids[solid])
            x >= 0 || throw(DomainError(x,"$solid must have a non-negative mass")) 
        end
        for liquid in reagents(liquids)
            x=ustrip(liquids[liquid])
            x >= 0 || throw(DomainError(x,"$liquid must have a non-negative volume")) 
        end
        length(liquids) >= 1 || throw(DomainError(length(liquids),"solutions must contain at least one liquid"))
        return new(solids,liquids)
    end
end 

"""
    struct Culture <: Stock

`Culture` objects are stocks that contain at least one [`Strain`](@ref), each carrying a
[`Biomass`](@ref) quantity. Cultures may contain any number of [`Solid`](@ref) or [`Liquid`](@ref)
components, and may have zero liquid volume (biomass is an absolute quantity, not derived from the
Culture's current volume).
"""
struct Culture <: Stock
    organisms::OrganismDict
    solids::SolidDict
    liquids::LiquidDict
    function Culture(organisms,solids,liquids)
        # test for issues
        for solid in reagents(solids)
            x=ustrip(solids[solid])
            x >= 0 || throw(DomainError(x,"$solid must have a non-negative mass"))
        end
        for liquid in reagents(liquids)
            x=ustrip(liquids[liquid])
            x >= 0 || throw(DomainError(x,"$liquid must have a non-negative volume"))
        end
        for org in reagents(organisms)
            x=ustrip(organisms[org])
            x >= 0 || throw(DomainError(x,"$org must have a non-negative biomass"))
        end
        length(organisms) >= 1 || throw(DomainError(length(organisms),"solutions must contain at least one liquid"))
        return new(organisms, solids,liquids)
    end
end

"""
    solids(::Stock)

access the solids Dict for a Stock. If no solids are present, return SolidDict()
"""
solids(c::Stock)=c.solids
solids(::Empty)=SolidDict() # Empty doesn't have a solids property


"""
    liquids(::Stock)

access the liquids Dict for a Stock. If no liquids are present, return LiquidDict()
"""
liquids(c::Stock)=c.liquids
liquids(::Empty)=LiquidDict() # Empty doesn't have a liquids property
liquids(c::Mixture)=LiquidDict() # Mixture doesn't have a liquids property


"""
    quantity(::Empty)

returns `missing` for the quantity of an Empty Stock
"""
quantity(c::Empty)=missing 

"""
    quantity(::Mixture)

returns the sum of each solid's mass in a Mixture
"""
function quantity(c::Mixture)
    s= values(solids(c))
    if length(s) == 0 
        return 0u"g"
    else
        return sum(s)
    end 
end 

"""
    quantity(::Stock)

returns the sum of each liquid's volume in a Stock
"""
function quantity(c::Stock)
    s=values(liquids(c))
    if length(s)==0
        return 0u"mL"
    else
        return sum(s)
    end 
end 


"""
    organisms(::Stock)
return the `organisms` property of a Stock (an `OrganismDict`, a `Dict` mapping each present
[`Strain`](@ref) to its [`Biomass`](@ref)). If no organisms are present, return `OrganismDict()`.
"""
organisms(c::Stock)=OrganismDict()
organisms(c::Culture)=c.organisms



"""
    function Stock(organisms,solids,liquids)

a generic stock constructor that returns the appropriate stock subtype. 
"""
function Stock(organisms,solids,liquids)
    # Drop any component present at exactly zero quantity before deciding the subtype, mirroring
    # mix()'s existing convention (CHESSCore/src/operations/mixing.jl) -- otherwise a stock
    # constructed directly from a zero quantity (e.g. 0u"mL"*rgt"water", or scaling an existing
    # stock by 0) would be typed Solution/Mixture with an all-zero component instead of Empty().
    solids = filter(kv -> ustrip(kv[2]) != 0, solids)
    liquids = filter(kv -> ustrip(kv[2]) != 0, liquids)
    organisms = filter(kv -> ustrip(kv[2]) != 0, organisms)
    o=length(organisms)
    s=length(solids)
    l=length(liquids)
    if o > 0
        return Culture(organisms,solids,liquids)
    elseif o==0 && l > 0
        return Solution(solids,liquids)
    elseif o==0 && l ==0 && s>0
        return Mixture(solids)
    else
        return Empty()
    end
end




"""
    reagents(x::Union{SolidDict,LiquidDict,OrganismDict})

a wrapper for `collect(keys(x))` that returns an array of the chemical/organism keys.
"""
function reagents(x::Union{SolidDict,LiquidDict,OrganismDict})

    return collect(keys(x))
end


# trivial constructors for mixtures and solutions 




"""
    *(quantity::Unitful.Amount,chemical::AbstractSolid)

Overload the `*` operator to construct a Mixture from a molar quantity of a solid. 
"""
function *(quantity::Unitful.Amount,chemical::AbstractSolid)
    return Stock(OrganismDict(),SolidDict(chemical => convert(prefquantunits(chemical),quantity,chemical)),LiquidDict())
end

"""
    *(quantity::Unitful.Mass,chemical::AbstractSolid)

Overload the `*` operator to construct a Mixture from a mass of a solid.
"""
function *(quantity::Unitful.Mass,chemical::AbstractSolid)
    return Stock(OrganismDict(),SolidDict(chemical => uconvert(prefquantunits(chemical),quantity)),LiquidDict())
end
"""
    *(quantity::Unitful.Volume,chemical::Liquid)

Overload the `*` operator to construct a Solution from a volume of a liquid.
"""
function *(quantity::Unitful.Volume,chemical::Liquid)
    return Stock(OrganismDict(),SolidDict(),LiquidDict(chemical=>uconvert(prefquantunits(chemical),quantity)))
end

"""
    *(quantity::Unitful.Mass,chemical::Liquid)

Overload the `*` operator to construct a Solution from a mass of a liquid. A stock holds a liquid as a volume,
so the mass is converted with the liquid's density, and an `ArgumentError` is thrown if the density is unknown.
"""
function *(quantity::Unitful.Mass,chemical::Liquid)
    return Stock(OrganismDict(),SolidDict(),LiquidDict(chemical=>convert(prefquantunits(chemical),quantity,chemical)))
end

"""
    *(quantity::Unitful.Amount,chemical::Liquid)

Overload the `*` operator to construct a Solution from a molar quantity of a liquid, using the liquid's molecular
weight and then its density. An error is thrown if either is unknown.
"""
function *(quantity::Unitful.Amount,chemical::Liquid)
    mass = convert(u"g",quantity,chemical)
    return Stock(OrganismDict(),SolidDict(),LiquidDict(chemical=>convert(prefquantunits(chemical),mass,chemical)))
end

"""
    *(quantity::Biomass,organism::Strain)

Overload the `*` operator to construct a Culture from a [`Biomass`](@ref) quantity of an
[`Strain`](@ref). This is the standard way to write an inoculum, e.g. `5u"OD*mL" * ecoli`.
"""
function *(quantity::Biomass,organism::Strain)
    return Stock(OrganismDict(organism=>quantity),SolidDict(),LiquidDict())
end



"""
    *(num::Real,stock::Stock)

Overload the `*` operator to multiply the chemicals and organisms of a Stock by a scalar. Returns a new Stock with all chemical/biomass quantities scaled by a factor of `num`.
"""
function *(num::Real,stock::Stock)
    new_solids=Dict{AbstractSolid,Unitful.Mass}()
    new_liquids=Dict{Liquid,Unitful.Volume}()
    new_organisms=OrganismDict()
    for solid in reagents(solids(stock))
        new_solids[solid]=solids(stock)[solid] * num
    end
    for liquid in reagents(liquids(stock))
        new_liquids[liquid]=liquids(stock)[liquid]*num
    end
    for org in reagents(organisms(stock))
        new_organisms[org]=organisms(stock)[org]*num
    end
    return Stock(new_organisms,new_solids,new_liquids)
end

*(stock::Stock,num::Real) = *(num,stock)

"""
    /(stock::Stock,num::Real)

Overload the `/` operator to divide a Stock by a scalar. Returns a new Stock with all chemical quantities scaled by a factor of `1/num`.
"""
/(stock::Stock,num::Real) = *(1/num,stock)




"""
    *(q::Unitful.Quantity,stock::Stock) 

Overload the `*` operator to divide a stock by a quantity. Returns a new stock scaled to have a total quantity q 
"""
function *(q::Unitful.Quantity,stock::Stock)
    num = convert(Float64,q/quantity(stock)) # ensures that num is a scalar, and throws a dimensional compatibility error if not
    return num * stock # scalar multiplation defined above
end

"""
    *(q::Unitful.Quantity,stock::Empty)

Any quantity of an `Empty` stock is still `Empty` -- unlike the general `Stock` method above, this
never needs `quantity(stock)` (which is `missing` for `Empty`), so it can't hit the `missing`
division/conversion that method would otherwise perform.
"""
*(q::Unitful.Quantity,stock::Empty) = stock

*(stock::Stock,q::Unitful.Quantity) = *(q,stock) # enable commutative property



function quantity_split(x::Unitful.Quantity)
    return (ustrip(x),string(Unitful.unit(x)))
end




"""
    volume_estimate(s::Stock)

Return the estimated volume of a Stock `s`

- *Empty* returns a value of `0u"mL"`
- *Mixture* approximates the volume based on the density of each reagent. Reagents with a missing
  density are excluded from the sum (rather than propagating `missing` and zeroing out the whole
  estimate) -- the result is therefore a lower bound, and a warning is emitted the first time each such reagent is seen.
- *Solution* returns `quantity(s)`
"""
volume_estimate(s::Stock) = quantity(s)
volume_estimate(s::Empty)=0u"mL"

# reagents whose missing density has already been warned about; `volume_estimate` warns once per reagent
const _density_warned=Set{Any}()

function volume_estimate(m::Mixture)
    vol=0u"mL"
    sols=solids(m)
    unknown=AbstractSolid[]
    for sol in reagents(sols)
        d=density(sol)
        if ismissing(d)
            push!(unknown,sol)
        else
            vol+=sols[sol]/d
        end
    end
    fresh=filter(r->!(r in _density_warned),unknown)
    if !isempty(fresh)
        union!(_density_warned,fresh)
        @warn "volume_estimate: density unknown for $(join(name.(fresh),", ")); excluded from the estimate (result is a lower bound; warned once per reagent)"
    end
    return vol
end


function ==(a::Stock,b::Stock) 
    all([organisms(a)==organisms(b),solids(a)==solids(b),liquids(a)==liquids(b)])
end 


function Base.hash(s::Stock, h::UInt)
    hash(organisms(s),hash(solids(s),hash(liquids(s),h)))
end 


function Base.in(str::Strain,stock::Stock)
    return haskey(organisms(stock),str)
end

function Base.in(sol::AbstractSolid,stock::Stock)
    return sol in reagents(solids(stock))
end 

function Base.in(liq::Liquid,stock::Stock)
    return liq in reagents(liquids(stock))
end 



function isapprox(a::Stock,b::Stock;kwargs...)
    if keys(solids(a)) != keys(solids(b))
        return false 
    end 
    if keys(liquids(a)) != keys(liquids(b))
        return false
    end
    if keys(organisms(a)) != keys(organisms(b))
        return false
    end
    for solid in reagents(solids(a))
        if !isapprox(solids(a)[solid],solids(b)[solid];kwargs...)
            return false
        end
    end
    for liquid in reagents(liquids(a))
        if !isapprox(liquids(a)[liquid],liquids(b)[liquid];kwargs...)
            return false
        end
    end
    for org in reagents(organisms(a))
        if !isapprox(organisms(a)[org],organisms(b)[org];kwargs...)
            return false
        end
    end
    return true
end

function _stockrecipes(m::Module)
    sn = Symbol("#JLIMS_stockrecipes")
    if isdefined(m,sn)
        getproperty(m,sn)
    else
        Core.eval(m,:(const $sn = Dict{Symbol,Stock}()))
    end
end

"""
    const stock_recipes

Registry mapping a name to a [`Stock`](@ref) recipe registered via [`@stock`](@ref). Unlike a bare
`const` binding of a `Stock` value, only recipes registered this way are reachable via
[`@stock_str`](@ref) -- an intermediate `Stock` (e.g. a concentrated stock solution used only as an
ingredient in a larger recipe) never accidentally becomes discoverable.
"""
const stock_recipes = _stockrecipes(CHESSCore)

function stockrecipe_expr(m::Module,n,st)
    if m === CHESSCore
        :($(_stockrecipes(CHESSCore))[$n] = $st)
    else
        quote
            $(_stockrecipes(m))[$n] = $st
            $(_stockrecipes(CHESSCore))[$n] = $st
        end
    end
end

"""
    @stock name expr

Register `expr` (a [`Stock`](@ref)-producing expression) under `name`, both as a `const` binding
and in the [`stock_recipes`](@ref) registry. This is what makes
a recipe reachable via [`@stock_str`](@ref); a plain `const` binding of a `Stock` is not.

Example:
```julia-repl
julia> @stock saline_recipe 1u"mL" * water + 5u"g" * NaCl
saline_recipe

julia> stock"saline_recipe"
```
"""
macro stock(name,expr)
    n = Symbol(name)
    ln = Meta.quot(n)
    esc(quote
        const $n = $expr
        CHESSCore._check_redefinition(:stock_recipes,CHESSCore.stock_recipes,CHESSCore._stockrecipes,$ln,$n,$(__module__))
        $(stockrecipe_expr(__module__,ln,n))
        $n
    end)
end

"""
    @stock_str(kind)

String macro to recall a `Stock` recipe registered with [`@stock`](@ref), by name -- mirrors
[`@loc_str`](@ref)/[`@attr_str`](@ref)/[`@rgt_str`](@ref)/[`@spc_str`](@ref)/[`@org_str`](@ref), but
looks up [`stock_recipes`](@ref) directly rather than scanning for any correctly-typed `const`
binding: only recipes registered via [`@stock`](@ref) are reachable this way.

Example:
```julia-repl
julia> stock"thy_350mL"
```
"""
macro stock_str(kind)
    sym = Symbol(kind)
    ln = Meta.quot(sym)
    esc(quote
        haskey(CHESSCore.stock_recipes,$ln) || throw(ArgumentError(
            "Stock recipe `$($ln)` not found. Registered recipes: $(join(sort(string.(keys(CHESSCore.stock_recipes))), ", "))"))
        CHESSCore.stock_recipes[$ln]
    end)
end



