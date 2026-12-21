

"""
    abstract type Reagent end

Represents a physical material: a substance you can weigh out or pipette and store. `Reagent`s
identify the materials in the lab's mixtures and solutions, tracked in [`Stock`](@ref)'s
`SolidDict`/`LiquidDict`.

[`Solid`](@ref), [`Liquid`](@ref) and [`Gas`](@ref) have three fields utilized by CHESSCore ([`DNA`](@ref) has its
own fields, and its density is `missing`):
1) `name`: the name by which the reagent will be referred to
2) `molecular_weight`: the reagent's stored molecular weight. For a reagent defined by a formula or a [`Dissolution`](@ref), this is the weight derived from it when the reagent was defined, and [`molecular_weight`](@ref) re-derives it from the registered [`dissolution`](@ref) whenever one exists. If the weight is unknown, `missing`.
3) `density`: the reagent's density at STP, if known, is used by CHESSCore to facilitate conversions between mass and volume quantities of the reagent. If `density` is unknown or undefined, it is assigned a value of `missing`

A reagent has no PubChem ID of its own: PubChem identifies compounds, so the ID belongs to the [`Species`](@ref)
a reagent is made of (see [`pubchemid`](@ref)).

See also: [`Species`](@ref) for what a reagent breaks into once dissolved, [`@reagent`](@ref) for defining
one, and [`StockComponent`](@ref) for the common dispatch/gathering ancestor `Reagent` shares
with [`Strain`](@ref).
"""
abstract type Reagent <: StockComponent end

"""
    abstract type AbstractSolid <: Reagent

A reagent that a [`Stock`](@ref) tracks by mass: [`Solid`](@ref) and [`DNA`](@ref).
"""
abstract type AbstractSolid <: Reagent end




function Base.show(io::IO,reagent::Reagent)
    try
        print(io,symbol(reagent))
    catch e
        e isa ArgumentError || rethrow()
        print(io,name(reagent))
    end
end

"""
    name(x::Reagent)

access the name property of a reagent
"""
name(x::Reagent)=x.name
"""
    molecular_weight(x::Reagent)

The molecular weight of a reagent: derived from its registered [`dissolution`](@ref)
(`dissolutions`) when one exists (the sum of each product [`Species`](@ref)'s molecular weight
times its coefficient), falling back to the reagent's stored value otherwise. Deriving from
the dissolution is safe because every registered [`Dissolution`](@ref) is required to be
non-negative, real stoichiometry (see its constructor).
"""
function molecular_weight(x::Reagent)
    haskey(dissolutions,x) || return x.molecular_weight
    rule = dissolutions[x]
    return sum(v*molecular_weight(k) for (k,v) in rule.products)
end
"""
    density(x::Reagent)

access the density property of a reagent
"""
density(x::Reagent)=x.density

"""
    pubchemid(x::Reagent)

The [PubChem ID](https://pubchem.ncbi.nlm.nih.gov) of a reagent that is made of a single
[`Species`](@ref): the ID of that species. `missing` for a reagent that breaks into several species,
or whose species has no ID. The ID is kept on the species, not the reagent.
"""
function pubchemid(x::Reagent)
    species = collect(keys(dissolution(x).products))
    length(species) == 1 || return missing
    return pubchemid(only(species))
end




"""
    struct Solid <: AbstractSolid

Solids are [`Reagent`](@ref) subtypes that exist in solid phase at STP. We typically express solid quantities in terms of a mass or moles.
"""
struct Solid <: AbstractSolid
    name::String
    molecular_weight::Union{Unitful.MolarMass,Missing}
    density::Union{Unitful.Density,Missing}
end
"""
    struct Liquid <: Reagent

Liquids are [`Reagent`](@ref) subtypes that exist in liquid phase at STP. We typically express liquid quantities in terms of a volume.
"""
struct Liquid <: Reagent
    name::String
    molecular_weight::Union{Unitful.MolarMass,Missing}
    density::Union{Unitful.Density,Missing}
end

"""
    struct Gas <: Reagent

Gases are [`Reagent`](@ref) subtypes that exist in gas phase at STP. They have the same fields as
[`Solid`](@ref) and [`Liquid`](@ref).
"""
struct Gas <: Reagent
    name::String
    molecular_weight::Union{Unitful.MolarMass,Missing}
    density::Union{Unitful.Density,Missing}
end

# Reagent has a name::String field, so it isn't isbits and Julia's default ==/hash fall back to
# object identity rather than value equality. SolidDict/LiquidDict/dissolutions use Reagent as
# a Dict key and currently only work because callers happen to reuse the same canonical `const`
# binding everywhere -- this makes that safe by construction (mirrors the equivalent fix already
# applied to Species). Constrained to same-concrete-type pairs so a Solid and a Liquid with
# identical fields are still correctly distinct.
#
# molecular_weight/density are hashed via a canonical unit (g/mol, g/mL), not the raw stored
# Quantity -- Unitful's own hash isn't unit-normalized, so e.g. 1.98u"g/L" and 0.00198u"g/mL" are
# `==`/`isequal` (same physical value) but would otherwise hash differently, breaking Julia's
# hash/equality contract (and any Dict/Set lookup, including dissolutions) for a Reagent whose
# fields weren't given in exactly the same unit every time it was constructed. Confirmed live: this
# is exactly what happened round-tripping a Gas reagent through the database, which canonicalizes
# density to g/mL on upload.
#
# The hash is also stable across builds of CHESSCore and Julia sessions: it covers the stripped number in the
# canonical unit (Unitful hashes a quantity through its unit and dimension types, whose hash is not stable), the
# string name of the reagent type (not the type) and the reagent name.
_hash_canon(x::Missing) = x
_hash_canon(x::Unitful.MolarMass) = Float64(ustrip(u"g/mol",x))
_hash_canon(x::Unitful.Density) = Float64(ustrip(u"g/mL",x))

Base.:(==)(a::T,b::T) where T<:Reagent = a.name==b.name && isequal(a.molecular_weight,b.molecular_weight) && isequal(a.density,b.density)
Base.hash(a::Reagent,h::UInt) = hash(String(nameof(typeof(a))),hash(a.name,hash(_hash_canon(a.molecular_weight),hash(_hash_canon(a.density),h))))

"""
    struct Species

Represents a *species* — what a [`Reagent`](@ref) behaves as once it's part of a reactive system
(e.g. Na⁺, Cl⁻ from dissolved NaCl; or, trivially, glucose's own identity for a non-dissociating
reagent). `Species` values are never added directly to a [`Stock`](@ref) — they exist purely as the
output vocabulary of [`dissolution`](@ref) (per-`Reagent`) and [`Composition`](@ref) (per-`Stock`),
without changing how `Stock` stores its (undissociated) `Reagent` components.

A species carries a `name`, an integer `charge` (`0` for neutral species), and one of three
descriptions of its atomic content:

- an elemental formula string such as `"C6H12O6"` (see `CHESSCore.parse_formula`), from which
  [`molecular_weight`](@ref) is derived using atomic masses;
- a stored molecular weight (or `missing`), for a species whose formula is not registered yet; or
- `CHESSCore.opaque`, for a species whose atomic content is intentionally not described.

```julia
julia> Species("glucose",0,"C6H12O6")

julia> Species("mystery ion",1,missing)
```

A species may also carry the integer [PubChem ID](https://pubchem.ncbi.nlm.nih.gov) of its compound, as the
`pubchemid` keyword (`Species("glucose",0,"C6H12O6";pubchemid=5793)`). The ID is descriptive metadata. It
does not take part in equality or hash, which identify a species by its name, charge, and formula. A
species with no entry of its own in PubChem takes the ID of the compound it is a protonation state of, so
`Ampicillin(anion)` carries the ID of ampicillin and keeps its own charge, formula, and molar mass.

Unlike `Reagent`, `Species` has real value-based equality/hash (not Julia's identity-based default)
because dissolutions and the identity-default fallback (see [`dissolution`](@ref)) routinely
construct `Species` values on the fly, and those must compare equal to independently-constructed-but-
identical values for `Dict` lookups (e.g. `Composition`/`total_concentration`) to work correctly. Two
species are equal when their name, charge, and formula are equal (and, for species without a
formula, their stored molecular weights).
"""
struct Species
    name::String
    charge::Integer
    formula::Union{Dict{Symbol,Int},Missing,OpaqueFormula}
    stored_molecular_weight::Union{Unitful.MolarMass,Missing}
    pubchemid::Union{Integer,Missing}
    function Species(name::AbstractString,charge::Integer,formula::Union{Dict{Symbol,Int},Missing,OpaqueFormula},stored_molecular_weight::Union{Unitful.MolarMass,Missing},pubchemid::Union{Integer,Missing}=missing)
        !ismissing(pubchemid) && pubchemid <= 0 && throw(ArgumentError(
            "Species \"$name\" was given PubChem ID $pubchemid; a PubChem ID is a positive integer"))
        !ismissing(formula) && !ismissing(stored_molecular_weight) && throw(ArgumentError(
            "Species \"$name\" was given both a formula and a stored molecular weight; give one or the other"))
        formula isa Dict && isempty(formula) && throw(ArgumentError("Species \"$name\" has an empty formula"))
        new(String(name),charge,formula,stored_molecular_weight,pubchemid)
    end
end
Species(name::AbstractString,charge::Integer,formula::AbstractString;pubchemid=missing) = Species(name,charge,parse_formula(formula),missing,pubchemid)
Species(name::AbstractString,charge::Integer,formula::OpaqueFormula;pubchemid=missing) = Species(name,charge,formula,missing,pubchemid)
Species(name::AbstractString,charge::Integer,molecular_weight::Union{Unitful.MolarMass,Missing};pubchemid=missing) = Species(name,charge,missing,molecular_weight,pubchemid)
Species(name::AbstractString,formula::AbstractString;pubchemid=missing) = Species(name,0,formula;pubchemid)
Species(name::AbstractString,molecular_weight::Union{Unitful.MolarMass,Missing};pubchemid=missing) = Species(name,0,molecular_weight;pubchemid)

Base.:(==)(a::Species,b::Species) = a.name==b.name && a.charge==b.charge && isequal(a.formula,b.formula) && isequal(a.stored_molecular_weight,b.stored_molecular_weight)
Base.hash(a::Species,h::UInt) = hash(a.name,hash(a.charge,hash(a.formula,hash(_hash_canon(a.stored_molecular_weight),h))))

function Base.show(io::IO,c::Species)
    try
        print(io,symbol(c))
    catch e
        e isa ArgumentError || rethrow()
        print(io,name(c))
    end
end

"""
    name(x::Species)
Access the `name` property of a [`Species`](@ref).
"""
name(x::Species)=x.name
"""
    molecular_weight(x::Species)
Return the molecular weight of a [`Species`](@ref): derived from its elemental formula using atomic
masses when it has one, otherwise its stored molecular weight (`missing` if none). An opaque species
has the average molecular weight given to `opaque`, or `missing` if none was given.
"""
molecular_weight(x::Species) = x.formula isa Dict ? formula_mass(x.formula) :
    x.formula isa OpaqueFormula ? x.formula.molecular_weight : x.stored_molecular_weight
"""
    pubchemid(x::Species)
Return the integer [PubChem ID](https://pubchem.ncbi.nlm.nih.gov) of a [`Species`](@ref)'s compound, or
`missing` if none was given. The ID is metadata and is not part of the species' identity. It is the compound
that the species is, or a protonation state of, and several species of one acid/base chain can share it.
"""
pubchemid(x::Species)=x.pubchemid
"""
    formula(x::Species)
Return the elemental formula of a [`Species`](@ref) as a dictionary from element symbol to atom
count, `missing` if no formula is registered, or `CHESSCore.opaque` if the atomic content is
intentionally not described.
"""
formula(x::Species)=x.formula
"""
    is_opaque(x::Species)
Return `true` if `x` was declared with `CHESSCore.opaque` atomic content.
"""
is_opaque(x::Species)=x.formula isa OpaqueFormula
"""
    charge(x::Species)
Access the `charge` property of a [`Species`](@ref).
"""
charge(x::Species)=x.charge

"""
    const H⁺

The canonical hydrogen ion (proton), used by [`pH`](@ref)/[`total_concentration`](@ref). Any custom
[`dissolution`](@ref) rule representing proton transfer (e.g. a strong base contributing a
*negative* count, so it nets against acids in the same sum) should reuse this
exact value rather than defining its own separate "H+" `Species`, so contributions net correctly.
"""
const H⁺ = Species("H+",1,"H";pubchemid=1038)

"""
    const OH⁻

The canonical hydroxide ion, used by [`net_hydrogen_ion_concentration`](@ref)/[`pH`](@ref). Bases
should register their real dissolution using this value (e.g. `Na⁺ + OH⁻` for NaOH) rather
than a negative [`H⁺`](@ref) count -- see [`Dissolution`](@ref).
"""
const OH⁻ = Species("OH-",-1,"OH";pubchemid=961)

"""
    struct Dissolution

Describes the stoichiometric products of a [`Reagent`](@ref) breaking down into [`Species`](@ref)s
— e.g. `Dissolution(Dict(Na⁺=>1, Cl⁻=>1))` for NaCl, or `Dissolution(Dict(glucose_chem=>1))`
for a non-dissociating reagent (its own identity). Coefficients are amounts per mole of reagent and need
not be whole numbers: a hemihydrate is `Dissolution(Dict(compound=>1, H2O=>0.5))`, and a product sold as a
solution carries its solvent (see [`by_mass`](@ref)). Coefficients must be non-negative -- represent an
acid/base's hydroxide contribution via [`OH⁻`](@ref), not a negative [`H⁺`](@ref) count (see
[`net_hydrogen_ion_concentration`](@ref)) -- since [`molecular_weight`](@ref) sums a reagent's
registered products directly.

`+` and `*` build a `Dissolution` from [`Species`](@ref) values: `spc"Na+" + spc"Cl-"`, or
`spc"Mg2+" + 2*spc"Cl-"`, or `spc"H2O"*0.5` for half a water. A reagent is defined from one by [`@reagent`](@ref) or registered
with [`set_dissolution!`](@ref).
"""
struct Dissolution
    products::Dict{Species,Float64}
    function Dissolution(products::Dict{Species,Float64})
        all(c->isfinite(c) && c>=0, values(products)) || throw(ArgumentError(
            "Dissolution coefficients must be non-negative -- represent bases via OH⁻ (see `OH⁻`), not a negative H⁺ count"))
        new(products)
    end
end

Dissolution(products::AbstractDict{Species,<:Real}) = Dissolution(Dict{Species,Float64}(products))

Base.:(==)(a::Dissolution,b::Dissolution) = a.products == b.products
Base.hash(a::Dissolution,h::UInt) = hash(a.products,hash(:Dissolution,h))

"""
    const dissolutions

Registry mapping a specific [`Reagent`](@ref) *value* (e.g. the `NaCl` returned by `@reagent`) to its
[`Dissolution`](@ref). A per-value registry, not per-type dispatch, because individual reagents
are themselves named *values* of a small set of types (`Solid`/`Liquid`/`Gas`) — dispatch on
`typeof(reagent)` cannot distinguish e.g. `HCl` from `NaOH` (both `Solid`). Prefer
[`set_dissolution!`](@ref) over mutating this directly.
"""
const dissolutions = Dict{Reagent,Dissolution}()

"""
    set_dissolution!(r::Reagent,rule::Dissolution)

Register that `r` breaks down into ions/chemicals according to `rule` when dissolved — see
[`dissolution`](@ref). A reagent is neutral, so the charges of the products, weighted by their
coefficients, must sum to zero; otherwise an `ArgumentError` is thrown.
"""
function set_dissolution!(r::Reagent,rule::Dissolution)
    net = sum(coeff*charge(spc) for (spc,coeff) in rule.products)
    abs(net) < 1e-9 || throw(ArgumentError(
        "The dissolution of \"$(name(r))\" has a net charge of $(isinteger(net) ? Int(net) : round(net;digits=6)); a reagent is neutral, so the charges of its products must sum to zero"))
    dissolutions[r]=rule
    return nothing
end

# Each lab module keeps its own dictionary of the dissolutions it defines, merged into `dissolutions`
# by `register_lab` -- the same arrangement as `_chemprops`. State written into CHESSCore's registry
# while a dependent package precompiles is not saved with that package, but the module's own
# dictionary is.
function _dissolutions(m::Module)
    name = Symbol("#JLIMS_dissolutions")
    if isdefined(m,name)
        getproperty(m,name)
    else
        Core.eval(m,:(const $name = Dict{$Reagent,$Dissolution}()))
    end
end

function dissolutions_expr(m::Module,reagent_symbol,dissolution_expr)
    if m === CHESSCore
        :($CHESSCore.set_dissolution!($reagent_symbol,$dissolution_expr))
    else
        quote
            $CHESSCore.set_dissolution!($reagent_symbol,$dissolution_expr)
            $(_dissolutions(m))[$reagent_symbol] = $CHESSCore.dissolutions[$reagent_symbol]
        end
    end
end

"""
    dissolution(x::Reagent)

Return the [`Dissolution`](@ref) describing how `x` breaks down into [`Species`](@ref)s when
dissolved. Every `Reagent` has a dissolution — a non-electrolyte's default (for anything not
registered via [`set_dissolution!`](@ref)) is simply its own identity `Species`
(`Dissolution(Dict(Species(name(x),0,molecular_weight(x))=>1))`), not "no dissolution."
"""
function dissolution(x::Reagent)
    haskey(dissolutions,x) && return dissolutions[x]
    return Dissolution(Dict(Species(name(x),0,molecular_weight(x))=>1))
end

Base.:*(n::Real,c::Species) = Dissolution(Dict(c=>n))
Base.:*(c::Species,n::Real) = n*c
Base.:*(n::Real,d::Dissolution) = Dissolution(Dict(k=>v*n for (k,v) in d.products))
Base.:*(d::Dissolution,n::Real) = n*d
Base.:+(a::Species,b::Species) = Dissolution(mergewith(+,Dict(a=>1.0),Dict(b=>1.0)))
Base.:+(a::Dissolution,b::Species) = Dissolution(mergewith(+,a.products,Dict(b=>1.0)))
Base.:+(a::Species,b::Dissolution) = b+a
Base.:+(a::Dissolution,b::Dissolution) = Dissolution(mergewith(+,a.products,b.products))

"""
    by_mass(parts::Pair{<:Species,<:Real}...)

Build a [`Dissolution`](@ref) from the mass fractions of a product's species, as a label gives them:
`by_mass(lactic_acid_species => 0.88, H2O => 0.12)` for an 88% w/w lactic acid solution. The fractions
need only be proportional; they are converted to moles per mole of the **first** species, so the first
species is the one a reagent's molar amount counts. The reagent's [`molecular_weight`](@ref) is then
the mass of product per mole of that species. Every species needs a known molecular weight.
"""
function by_mass(parts::Pair{Species,<:Real}...)
    isempty(parts) && throw(ArgumentError("by_mass needs at least one species"))
    moles = map(parts) do (spc,fraction)
        fraction >= 0 || throw(ArgumentError("mass fractions must be non-negative"))
        mw = molecular_weight(spc)
        ismissing(mw) && throw(ArgumentError("the molecular weight of $(name(spc)) is unknown, so its mass fraction cannot be converted to moles"))
        fraction/ustrip(u"g/mol",mw)
    end
    moles[1] > 0 || throw(ArgumentError("the first species of by_mass needs a positive mass fraction"))
    return Dissolution(Dict{Species,Float64}(spc=>m/moles[1] for ((spc,_),m) in zip(parts,moles)))
end


"""
    @species labname name charge formula [pubchemid]

Define a new [`Species`](@ref) value (e.g. an ion like Na⁺, or a standalone neutral species) and
import it into the workspace under `labname`. `charge` is `0` for neutral species. `formula` is an
elemental formula string such as `"C6H12O6"`; the molecular weight is derived from it. A molar
mass (or `missing`) may be given instead of a formula for a species whose formula is not registered
yet, and `opaque` (or `opaque(mass)` with an average molar mass) for a species whose atomic content
is intentionally not described. The optional `pubchemid` is the integer PubChem ID of the species'
compound, recorded as metadata. A protonation state that PubChem has no entry for takes the ID of its
parent compound.

Example:
```julia
julia> @species Na⁺ "Na+" 1 "Na" 923
Na+

julia> @species glucose_species "D-glucose" 0 "C6H12O6"
D-glucose
```

See also: [`@reagent`](@ref) for defining physical-form `Reagent`s instead, [`@spc_str`](@ref),
[`Dissolution`](@ref).
"""
macro species(labsymb,name,charge,formula,pubchemid=:(missing))
    ls = Symbol(labsymb)
    formula = _opaque_marker(formula)
    docstr = """
            $labsymb

        The species $name (charge $charge)

        Formula: $formula\
        PubChem ID: $pubchemid
        """
    esc(quote
        const global $ls = CHESSCore.Species($name,$charge,$formula;pubchemid=$pubchemid)
        @doc $docstr $ls
    end)
end


"""
    @reagent labname name type chemistry density pubchemid

Define a new reagent (a physical `Solid`/`Liquid`/`Gas`) and import it into the workspace under
`labname`. The `name` argument is the display name for the reagent, which can include a larger set
of characters and formatting than the `labname`. For a given reagent, its `type` parameter should be
the phase in which it exists at STP: [`Solid`](@ref), [`Liquid`](@ref), or [`Gas`](@ref).

The `chemistry` argument says what the reagent is made of, and is one of:

- an elemental formula string such as `"C6H12O6"`: the reagent dissolves to a single neutral species
  of the same name with that formula, and its molecular weight is derived from the formula;
- a [`Dissolution`](@ref) built from species, such as `spc"Fe3+" + 3*spc"Cl-"`: the reagent breaks
  into those species, and its molecular weight is derived from them;
- a molar mass such as `180.16u"g/mol"`, for a reagent whose formula is not registered yet: its
  identity species has no formula and keeps this stored molecular weight;
- `missing`, when nothing is known about its chemistry; or
- `opaque`, for an undefined mixture such as yeast extract whose atomic content is intentionally not
  described, or `opaque(1415.6u"g/mol")` for one with a known average molar mass.

The `pubchemid` argument is the [PubChem ID](https://pubchem.ncbi.nlm.nih.gov) of the species the
reagent is made of, or `missing`. It applies when the chemistry is a formula, a molar mass, `missing`, or
`opaque`, which make one species. A reagent defined by a [`Dissolution`](@ref) takes `missing` here and
gets its IDs from the species it breaks into, so passing an ID with a dissolution is an error.

The reagent's [`dissolution`](@ref) is registered with [`set_dissolution!`](@ref) (discoverable in
[`dissolutions`](@ref)), and is kept with the defining module so it survives precompilation.

Examples:
```julia
julia> using Unitful

julia> @reagent glucose "D-glucose" Solid "C6H12O6" 1.2u"g/mL" 5793
D-glucose

julia> @reagent iron_chloride "iron chloride" Solid (spc"Fe3+" + 3*spc"Cl-") 2.8u"g/mL" 24380
iron chloride

julia> @reagent water "water" Liquid 18.015u"g/mol" 1.00u"g/mL" 962
water

julia> @reagent yeast_extract "yeast extract" Solid opaque 1.0u"g/mL" missing
yeast extract

julia> @reagent bleomycin "bleomycin" Solid opaque(1415.6u"g/mol") missing 5360373
bleomycin

julia> molecular_weight(water)
18.015 g mol⁻¹
```

Reagents can also be defined manually with type constructors.

Example:
```julia
julia> water=Liquid("water",18.015u"g/mol",1.00u"g/mL")
water
```

See also: [`Solid`](@ref), [`Liquid`](@ref), [`Gas`](@ref), [`Dissolution`](@ref), [`@species`](@ref)
"""
macro reagent(labsymb,name,type,chemistry,density,pubchemid)
    chemistry = _opaque_marker(chemistry)

    expr =Expr(:block)
    push!(expr.args,quote
        Base.@__doc__ $CHESSCore.@reagent_symbols $labsymb $name $type $chemistry $density $pubchemid
        end
    )

    push!(expr.args,quote
        $labsymb
    end )

    esc(expr)
end





# The name a `spc""`/`rgt""` string gives: a bare symbol, or `library/name` for the definition of one library.
function _macro_name(str::AbstractString)
    parts = split(str,'/')
    length(parts) == 2 && all(p -> !isempty(p) && !any(isspace,p),parts) && return Expr(:call,:/,Symbol(parts[1]),Symbol(parts[2]))
    Symbol(str)
end

"""
    @spc_str(chemical)

String macro to easily recall [`Species`](@ref) identity values defined in lab modules that have
been registered with [`CHESSCore.register_lab`](@ref)

If the symbol is defined for a [`CHESSCore.Species`](@ref) in multiple modules, the symbol from the most
recently registred module will be used.

Example:

```julia
julia> spc"Na+"
Na+
```
The [`@spc_str`](@ref) macro is most useful for building [`Dissolution`](@ref) values:

```julia
julia> spc"Na+" + spc"Cl-"
```

See also: [`@rgt_str`](@ref) for looking up [`Reagent`](@ref)s instead.
"""
macro spc_str(chemical)
    # A bare Symbol lookup, not Meta.parse(chemical) -- charged chemical names routinely end in
    # `+`/`-` (Na+, Cl-), which Julia's parser treats as an incomplete binary expression rather than
    # part of an identifier. Symbol(str) has no such ambiguity for any string content. Compound
    # expression parsing (e.g. for speciesparse) is unaffected -- only this bare-lookup macro changes.
    sym = _macro_name(chemical)
    labmods = [CHESSCore]
    for m in CHESSCore.labmodules
        # Find registered lab extension modules which are also loaded by
        # __module__ (required so that precompilation will work).
        if isdefined(__module__, nameof(m)) && getfield(__module__, nameof(m)) === m
            push!(labmods, m)
        end
    end
    esc(lookup_named_value(labmods, sym, spcstr_check_bool))
end

"""
    @rgt_str(reagent)

String macro to easily recall [`Reagent`](@ref)s defined in lab modules that have been registered
with [`CHESSCore.register_lab`](@ref) — mirrors [`@spc_str`](@ref), targeting `Reagent` instead of
`Species`.

Example:

```julia
julia> rgt"water"
water

julia> 1u"mL" * rgt"water"
```
"""
macro rgt_str(reagent)
    # Bare Symbol lookup -- see the comment in @spc_str for why this doesn't use Meta.parse.
    sym = _macro_name(reagent)
    labmods = [CHESSCore]
    for m in CHESSCore.labmodules
        if isdefined(__module__, nameof(m)) && getfield(__module__, nameof(m)) === m
            push!(labmods, m)
        end
    end
    esc(lookup_named_value(labmods, sym, rgtstr_check_bool))
end


macro reagent_symbols(labsymb,name,type,chemistry,density,pubchemid)
    ls= Symbol(labsymb)
    ln = Meta.quot(ls)
    docstr= """
            $labsymb

        The $type reagent $name

        Chemistry: $chemistry\\
        Density: $density\\
        PubChem ID: $pubchemid

        See also: [`$type`](@ref)
        """
    cprops = :(__rgt_mw,$density)
    esc(quote
        local __rgt_chemistry = $CHESSCore._reagent_chemistry($name,$chemistry,$pubchemid)
        local __rgt_mw = __rgt_chemistry[1]
        $(chemprops_expr(__module__,ln,cprops))
        const global $ls = $type($name,__rgt_mw,$density)
        $(dissolutions_expr(__module__,ls,:(__rgt_chemistry[2])))
        @doc $docstr $ls
    end)
end

# What a `@reagent` chemistry argument means: returns the reagent's molecular weight (stored on the
# `Reagent`) and its `Dissolution`. `pubchemid` is the PubChem ID of the species that a formula, molar
# mass, `missing`, or `opaque` chemistry makes; a `Dissolution` brings its own species and takes none.
_identity_dissolution(spc::Species) = Dissolution(Dict(spc=>1))
_dissolution_mass(d::Dissolution) = sum(coeff*molecular_weight(spc) for (spc,coeff) in d.products)
function _reagent_chemistry(name::AbstractString,formula::AbstractString,pubchemid)
    d = _identity_dissolution(Species(name,0,formula;pubchemid))
    return (_dissolution_mass(d),d)
end
function _reagent_chemistry(name::AbstractString,d::Dissolution,pubchemid)
    ismissing(pubchemid) || throw(ArgumentError(
        "Reagent \"$name\" is defined by a Dissolution, so it takes `missing` as its PubChem ID; give the PubChem IDs to the species it breaks into"))
    return (_dissolution_mass(d),d)
end
_reagent_chemistry(name::AbstractString,mw::Union{Unitful.MolarMass,Missing},pubchemid) = (mw,_identity_dissolution(Species(name,0,mw;pubchemid)))
_reagent_chemistry(name::AbstractString,o::OpaqueFormula,pubchemid) = (o.molecular_weight,_identity_dissolution(Species(name,0,o;pubchemid)))





function chemprops_expr(m::Module,n,chemprops)
    if m === CHESSCore
        :($(_chemprops(CHESSCore))[$n]= $chemprops)
    else
        # We add the chemical properties to dictionaries in both CHESSCore and the module `m` so that the factor is available in both
        quote
            $(_chemprops(m))[$n]=$chemprops
            $(_chemprops(CHESSCore))[$n]=$chemprops
        end
    end
end





# see Unitful.jl

"""
    reagentparse(str; reagent_context=CHESSCore)

Non-macro equivalent of [`@rgt_str`](@ref) — parses `str` as a [`Reagent`](@ref) expression, looked
up against `reagent_context` (a `Module` or list of `Module`s).
"""
function reagentparse(str; reagent_context=CHESSCore)
    ex = Meta.parse(str)
    eval(lookup_named_value(reagent_context, ex, rgtstr_check_bool))
end

"""
    speciesparse(str; species_context=CHESSCore)

Non-macro equivalent of [`@spc_str`](@ref) — parses `str` as a [`Species`](@ref) expression, looked
up against `species_context` (a `Module` or list of `Module`s).
"""
function speciesparse(str; species_context=CHESSCore)
    ex = Meta.parse(str)
    eval(lookup_named_value(species_context, ex, spcstr_check_bool))
end
const allowed_funcs = [:*, :/, :^, :sqrt, :√, :+, :-, ://]

"""
    lookup_named_value(labmods, ex, check::Function)

Shared lookup machinery behind [`@spc_str`](@ref), [`@rgt_str`](@ref), [`@org_str`](@ref), and
[`@loc_str`](@ref): resolve a bare symbol (or an arithmetic expression/tuple of symbols) against a
list of modules, using `check(value)` to decide whether a candidate binding is of the desired kind.
Falls back to searching all globally registered `labmodules` for a helpful "did you mean"
suggestion (Levenshtein distance) when nothing matches.
"""
function lookup_named_value(labmods, ex::Expr, check::Function)
    if ex.head == :call
        # `Module/name`: the name as the lab module `Module` defines it
        if ex.args[1] == :/ && length(ex.args) == 3 && ex.args[2] isa Symbol && ex.args[3] isa Symbol
            found = _registry_qualified(labmods,String(ex.args[2]),String(ex.args[3]),check)
            found === nothing || return found
            i = findfirst(m -> nameof(m) == ex.args[2],labmods)
            if i !== nothing && isdefined(labmods[i],ex.args[3]) && check(getfield(labmods[i],ex.args[3]))
                return getfield(labmods[i],ex.args[3])
            end
        end
        ex.args[1] in allowed_funcs ||
            throw(ArgumentError(
                  """$(ex.args[1]) is not a valid function call when parsing this expression.
                   Only the following functions are allowed: $allowed_funcs"""))
        for i=2:length(ex.args)
            if typeof(ex.args[i])==Symbol || typeof(ex.args[i])==Expr
                ex.args[i]=lookup_named_value(labmods, ex.args[i], check)
            end
        end
        return ex
    elseif ex.head == :tuple
        for i=1:length(ex.args)
            if typeof(ex.args[i])==Symbol
                ex.args[i]=lookup_named_value(labmods, ex.args[i], check)
            else
                throw(ArgumentError("Only use symbols inside the tuple."))
            end
        end
        return ex
    else
        throw(ArgumentError("Expr head $(ex.head) must equal :call or :tuple"))
    end
end

const _super_digits = Dict('0'=>'⁰','1'=>'¹','2'=>'²','3'=>'³','4'=>'⁴','5'=>'⁵','6'=>'⁶','7'=>'⁷','8'=>'⁸','9'=>'⁹')
const _super_sign = Dict('+'=>'⁺','-'=>'⁻')

"""
    _charge_symbol_candidates(sym::Symbol)

Generate plausible canonical-superscript-charge spellings of `sym`'s plain-ASCII form (e.g. `:Na+`
-> `[:Na⁺]`; `:Ca2+` -> `[:Ca⁺, :Ca²⁺]`; `Symbol("SO4 2-")` -> `[:SO4⁻, :SO4²⁻]`), superscripting a
trailing ASCII `+`/`-` and, progressively, 0/1/2 trailing digits before it. Internal whitespace is
stripped first (CHESSCore's registered names never contain spaces, even though some display `name`
strings do, e.g. `"SO4 2-"`). Returns `Symbol[]` if `sym` doesn't end in an ASCII `+`/`-` at all.
Candidates are tried in order (fewest digits superscripted first) by
[`lookup_named_value`](@ref), which only accepts one that resolves to an actual registered binding
-- this is what resolves the ambiguity between a charge-magnitude digit (`Ca2+` -> `Ca²⁺`) and a
formula digit that happens to precede the sign (`H2PO4-` -> `H2PO4⁻`, not `H2PO⁴⁻`).
"""
function _charge_symbol_candidates(sym::Symbol)
    s = replace(String(sym), " "=>"")
    isempty(s) && return Symbol[]
    haskey(_super_sign,s[end]) || return Symbol[]
    supersign = _super_sign[s[end]]
    body = s[1:end-1]
    candidates = [Symbol(body*supersign)]
    digits_taken = ""
    while !isempty(body) && isdigit(body[end]) && length(digits_taken) < 2
        digits_taken = body[end]*digits_taken
        body = body[1:end-1]
        push!(candidates, Symbol(body*join(_super_digits[c] for c in digits_taken)*supersign))
    end
    return candidates
end

function lookup_named_value(labmods, sym::Symbol, check::Function)
    found = _registry_value(labmods,String(sym),check)
    found === nothing || return found
    has_value = m->(isdefined(m,sym) && check(getfield(m, sym)))
    inds = findall(has_value, labmods)
    if isempty(inds)
        for cand in _charge_symbol_candidates(sym)
            cand_has_value = m->(isdefined(m,cand) && check(getfield(m, cand)))
            cand_inds = findall(cand_has_value, labmods)
            if !isempty(cand_inds)
                sym = cand
                has_value = cand_has_value
                inds = cand_inds
                break
            end
        end
    end
    if isempty(inds)
        # Check whether the value exists in the global list to give an improved
        # error message.
        hintidx = findfirst(has_value, labmodules)
        if hintidx !== nothing
            hintmod = labmodules[hintidx]
            throw(ArgumentError(
                """Symbol `$sym` was found in the globally registered lab module $hintmod
                   but was not in the provided list of lab modules $(join(labmods, ", ")).

                   (Consider `using $hintmod` in your module?)"""))
        else
            all_vals = vcat(map(x->filter(y-> !_is_generated_name(y) && check(getfield(x,y)),names(x;all=true)),labmods)...)
            idxs=findall(String(sym),String.(all_vals),StringDistances.Levenshtein();min_score=0.5)
            max_return = 4
            outlen=min(length(idxs),max_return)
            idxs=idxs[1:outlen]
            ch=String.(all_vals[idxs])
            stmt="~no suggestions available~"
            if outlen > 1
                stmt = string("Did you mean: ",join(ch[1:(end-1)],", ",),", or ",ch[end],"?")
            elseif outlen == 1
                stmt = string("Did you mean: $(ch[1])?")
            end
            throw(ArgumentError("""Symbol $sym could not be found in lab modules $labmods

            $stmt
            """))
        end
    end

    values = [getfield(labmods[i], sym) for i in inds]
    if any(v != values[1] for v in values[2:end])
        # one name with several meanings: a short name is not enough
        throw(AmbiguousEntryError(:chemistry,String(sym),
            sort!(["$(nameof(labmods[i]))/$sym" for i in inds])))
    end
    return values[end]
end

lookup_named_value(unitmod::Module, ex::Symbol, check::Function) = lookup_named_value([unitmod], ex, check)

lookup_named_value(unitmods, literal::Number, check::Function) = literal

spcstr_check_bool(::Species) =true
spcstr_check_bool(::Any) =false

rgtstr_check_bool(::Reagent) =true
rgtstr_check_bool(::Any) =false

# --- lookup through the registries ----------------------------------------------------------------------------------
#
# `spc"..."`, `rgt"..."` and `speciesparse`/`reagentparse` find a species or reagent first among the entries of the
# species and reagent registries, then among the constants of the lab modules (for values defined without a
# registry entry). A lookup sees the entries of the libraries named like the lab modules it is given, of CHESSCore
# and of the session, so a library the caller does not use stays out of reach, as its constants do.

# The registry entry type a `check` function looks for, or `nothing` for a kind that has no registry (attributes,
# reads).
_entry_type(::Function) = nothing
_entry_type(::typeof(spcstr_check_bool)) = SpeciesEntry
_entry_type(::typeof(rgtstr_check_bool)) = ReagentEntry

function _visible_libraries(labmods)
    mods = labmods isa Module ? [labmods] : labmods
    Set{String}(vcat(["CHESSCore","session"],[string(nameof(m)) for m in mods]))
end

# The value of the entry `e`, which `library` defines. Its species are resolved as that library resolves them.
function _entry_value(e::RegistryEntry,library::AbstractString)
    built = e isa SpeciesEntry ? species_value(e) : in_library(() -> reagent_value(CHESSCore,e),String(library))
    # an entry bound to a constant of its library's lab module gives that constant, so a lookup returns the same
    # object the module exports
    mod = library == "CHESSCore" ? CHESSCore : get(Dict(string(nameof(m)) => m for m in labmodules),String(library),nothing)
    sym = Symbol(e.name)
    if mod !== nothing && isdefined(mod,sym)
        bound = getfield(mod,sym)
        typeof(bound) == typeof(built) && bound == built && return bound
    end
    built
end

# The plain name, then its charge spellings: `Na+` is registered as `Na⁺`.
_name_candidates(name::AbstractString) = String[name; String.(_charge_symbol_candidates(Symbol(name)))]

# The value registered under the name `name` for the libraries `labmods` give access to, or `nothing` when none is.
# Libraries that define the name differently are ambiguous and throw [`AmbiguousEntryError`](@ref).
function _registry_value(labmods,name::AbstractString,check::Function)
    E = _entry_type(check)
    E === nothing && return nothing
    reg = registry(E)
    visible = _visible_libraries(labmods)
    for candidate in _name_candidates(name)
        definitions = get(reg.definitions,candidate,nothing)
        definitions === nothing && continue
        libraries = sort!([l for l in keys(definitions) if l in visible])
        isempty(libraries) && continue
        firsts = String[]
        seen = Set{String}()
        for l in libraries
            d = _definition(definitions[l])
            d in seen || (push!(seen,d); push!(firsts,l))
        end
        length(firsts) > 1 && throw(AmbiguousEntryError(reg.name,candidate,[_qualified(l,candidate) for l in firsts]))
        return _entry_value(definitions[firsts[1]],firsts[1])
    end
    nothing
end

# The value of the entry `name` defined by the library `library`, when the lookup can see that library.
function _registry_qualified(labmods,library::AbstractString,name::AbstractString,check::Function)
    E = _entry_type(check)
    E === nothing && return nothing
    library in _visible_libraries(labmods) || return nothing
    reg = registry(E)
    for candidate in _name_candidates(name)
        definitions = get(reg.definitions,candidate,nothing)
        (definitions === nothing || !haskey(definitions,library)) && continue
        return _entry_value(definitions[library],library)
    end
    nothing
end

# The value registered as `name` among every loaded library, or among the lab module constants when no entry has
# that name. `name` is a short name, or `library/name`.
function _runtime_value(E::Type{<:RegistryEntry},check::Function,name::AbstractString)
    name = String(name)
    q = _split_qualified(name)
    short = q === nothing ? name : q[2]
    for candidate in _name_candidates(short)
        full = q === nothing ? candidate : _qualified(q[1],candidate)
        has_entry(E,full) || continue
        entry = lookup_entry(E,full)
        library = q === nothing ? first(entry_origins(E,full)) : q[1]
        return _entry_value(entry,library)
    end
    q === nothing || throw(UnknownEntryError(registry_name(E),name,sort!(collect(keys(registry(E).entries)))))
    lookup_named_value(vcat([CHESSCore],labmodules),Symbol(name),check)
end

"""
    species(name)

The [`Species`](@ref) registered as `name`, looked up when the call runs. `name` is a short name such as `"Na⁺"` (the
ASCII spelling `"Na+"` also works), or `library/name` for the definition of one library. A name that libraries
define differently throws [`AmbiguousEntryError`](@ref). Species bound to a constant of a lab module without a
registry entry are found as well.

[`@spc_str`](@ref) finds the same species when the code is expanded, which is before code in the same block or
function has run; use `species` for a species that [`register!`](@ref) adds in the same block.
"""
species(name::AbstractString) = _runtime_value(SpeciesEntry,spcstr_check_bool,name)

"""
    reagent(name)

The [`Reagent`](@ref) registered as `name`, looked up when the call runs; see [`species`](@ref) for the forms of
`name`. [`@rgt_str`](@ref) finds the same reagent when the code is expanded.
"""
reagent(name::AbstractString) = _runtime_value(ReagentEntry,rgtstr_check_bool,name)

# `names(m; all=true)` also lists compiler-generated bindings (e.g. Julia 1.13 adds `#139#val`
# globals holding documented constants such as `H⁺`). Their names start with `#`, so they can never
# be written in code and must be skipped by every scan that maps values back to names.
_is_generated_name(n::Symbol) = startswith(string(n),'#')

"""
    symbol(x; context=vcat([CHESSCore],CHESSCore.labmodules))

Return the `Symbol` that `x` is bound to somewhere in `context` (a `Module` or list of `Module`s,
default: CHESSCore plus every module registered via [`CHESSCore.register_lab`](@ref)) — the reverse of
looking a value up via [`@spc_str`](@ref)/[`@rgt_str`](@ref)/[`@org_str`](@ref). This is the
reliable way to get back the identifier you'd use to reference `x` in code; [`name`](@ref) is a
separate, display-oriented string not guaranteed to correspond to any actual binding (e.g. `H⁺` is
bound under `:H⁺`, but `name(H⁺) == "H+"`). Throws `ArgumentError` if no matching binding is found
(common for ephemeral values, e.g. `Species` values built on the fly by [`dissolution`](@ref)'s default
branch, which were never bound to a constant at all).
"""
function symbol(x; context=vcat([CHESSCore],CHESSCore.labmodules))
    mods = context isa Module ? [context] : context
    for m in mods
        for n in names(m; all=true)
            _is_generated_name(n) && continue
            isdefined(m,n) || continue
            v = getfield(m,n)
            v isa typeof(x) && v == x && return n
        end
    end
    throw(ArgumentError("No symbol found for value of type $(typeof(x)) in the given context"))
end




"""
    convert(desired_unit, current_unit, ingredient::Union{Reagent,Species})

[Unitful.uconvert](https://painterqubits.github.io/Unitful.jl/stable/conversion/#Unitful.uconvert) wrapper to convert a quantity from a molar quantity to a mass quantity and vice-versa, for either a [`Reagent`](@ref) or a [`Species`](@ref).

`convert` accesses the stored `molecular_weight` to make the conversion using the [Unitful.uconvert](https://painterqubits.github.io/Unitful.jl/stable/conversion/#Unitful.uconvert) function.
"""
function convert(y::Unitful.MassUnits,x::Unitful.Amount,ingredient::Union{Reagent,Species})
    ismissing(molecular_weight(ingredient)) ? error("$(ingredient)'s molecular weight is unknown") : return uconvert(y,x *molecular_weight(ingredient))
end

function convert(y::Unitful.AmountUnits,x::Unitful.Mass,ingredient::Union{Reagent,Species})
    ismissing(molecular_weight(ingredient)) ? error("$(ingredient)'s molecular weight is unknown") : return uconvert(y,x / molecular_weight(ingredient))
end

"""
    convert(desired_unit, mass::Unitful.Mass, liquid::Liquid)

Convert a mass of a [`Liquid`](@ref) to a volume with the liquid's density, so a liquid sold or weighed by mass
can be dosed. Throws an `ArgumentError` if the density is unknown.
"""
function convert(y::Unitful.VolumeUnits,x::Unitful.Mass,ingredient::Liquid)
    ismissing(density(ingredient)) && throw(ArgumentError(
        "$(ingredient)'s density is unknown, so a mass of it cannot be converted to a volume"))
    return uconvert(y,x / density(ingredient))
end

function convert(y::Unitful.DensityUnits,x::Unitful.Molarity,ingredient::Union{Reagent,Species})
    ismissing(molecular_weight(ingredient)) ? error("$(ingredient)'s molecular weight is unknown") : return uconvert(y,x *molecular_weight(ingredient))
end

function convert(y::Unitful.MolarityUnits,x::Unitful.Density,ingredient::Union{Reagent,Species})
    ismissing(molecular_weight(ingredient)) ? error("$(ingredient)'s molecular weight is unknown") : return uconvert(y,x /molecular_weight(ingredient))
end
