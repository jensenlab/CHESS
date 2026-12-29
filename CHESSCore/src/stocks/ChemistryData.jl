"""
    SpeciesEntry

The data-file form of a [`Species`](@ref): one file in a library's `species/` directory, named by the label the
species is bound to in its lab module (`Na⁺.toml`).

```toml
display_name = "Na+"     # the Species name
charge = 1
formula = "Na"           # or molar_mass = "110.09 g/mol", or opaque = true (optionally with molar_mass)
pubchemid = 923          # optional

[ion_parameters]         # optional: Truesdell-Jones ion size å (Ångströms) and b, for activity corrections
a = 4.0
b = 0.075
[ion_parameters.source]
kind = "document"
document = "PHREEQC database wateq4f.dat"
revision = "usgs-coupled/phreeqc3 master"
```

[`species_value`](@ref) builds the `Species`. A lab module binds every species of its library to a constant
with [`@define_chemistry`](@ref).
"""
struct SpeciesEntry <: RegistryEntry
    name::String
    display_name::String
    charge::Int
    formula::Union{Missing,String}
    molar_mass::Union{Missing,Unitful.MolarMass}
    opaque::Bool
    pubchemid::Union{Missing,Int}
    ion_parameters::Union{Missing,@NamedTuple{a::Float64,b::Float64}}
    sources::NamedTuple
end
SpeciesEntry(name,display_name,charge,formula,molar_mass,opaque,pubchemid) =
    SpeciesEntry(name,display_name,charge,formula,molar_mass,opaque,pubchemid,missing,(;))

registry_name(::Type{SpeciesEntry}) = :species

function _read_ion_parameters(r::Fields)
    g = read_group(r,"ion_parameters")
    g === missing && return (missing,(;))
    values = map(("a","b")) do key
        v = _take(g.fields,key)
        v isa Real && !(v isa Bool) || fail(g.fields,key,"must be a number, got $(repr(v))")
        Float64(v)
    end
    ((a = values[1],b = values[2]),(ion_parameters = g.source,))
end

on_register(e::SpeciesEntry) =
    ismissing(e.ion_parameters) ? nothing : set_ion_parameters!(species_value(e),e.ion_parameters.a,e.ion_parameters.b)

function parse_entry(::Type{SpeciesEntry},name::String,r::Fields)
    SpeciesEntry(name,read_string(r,"display_name"),read_integer(r,"charge";required=true),
        read_string(r,"formula";required=false),read_quantity(r,"molar_mass",u"g/mol"),
        read_bool(r,"opaque"),read_integer(r,"pubchemid"),_read_ion_parameters(r)...)
end

"""
    species_value(entry::SpeciesEntry)

The [`Species`](@ref) a [`SpeciesEntry`](@ref) describes.
"""
function species_value(e::SpeciesEntry)
    if e.opaque
        ismissing(e.formula) || throw(ArgumentError("species \"$(e.name)\" is opaque, so it takes no formula"))
        return Species(e.display_name,e.charge,ismissing(e.molar_mass) ? opaque : opaque(e.molar_mass);pubchemid=e.pubchemid)
    elseif !ismissing(e.formula)
        ismissing(e.molar_mass) || throw(ArgumentError("species \"$(e.name)\" has both a formula and a molar mass; give one or the other"))
        return Species(e.display_name,e.charge,e.formula;pubchemid=e.pubchemid)
    else
        return Species(e.display_name,e.charge,e.molar_mass;pubchemid=e.pubchemid)
    end
end

validate(e::SpeciesEntry) = (species_value(e); nothing)

"""
    ReagentComposition

What a reagent is made of, as written in the `[composition]` group of a reagent file. `kind` is one of

- `:formula`: one neutral species with an elemental `formula`;
- `:molar_mass`: one neutral species with a stored `molar_mass`;
- `:opaque`: one species whose atomic content is not described, optionally with an average `molar_mass`;
- `:species`: the `species` of a [`Dissolution`](@ref), as pairs of species label and coefficient;
- `:unknown`: nothing is known.

`pubchemid` is the PubChem ID of the single species of the first four kinds. With `by_mass`, the coefficients
of a `:species` composition are mass fractions, converted by [`by_mass`](@ref). The `Reagent` of a `:species`
composition stores the molar mass its species add up to; `store_molar_mass = false` stores none, and
[`molecular_weight`](@ref) derives it from the species in either case.
"""
struct ReagentComposition
    kind::Symbol
    formula::Union{Missing,String}
    molar_mass::Union{Missing,Unitful.MolarMass}
    pubchemid::Union{Missing,Int}
    species::Vector{Tuple{String,Float64}}
    by_mass::Bool
    store_molar_mass::Bool
end

"""
    AcidBaseSpec

The `[acid_base]` group of a reagent file: the `species` of an [`AcidBaseSystem`](@ref) from fully protonated to
fully deprotonated, named by species label, and the `pka` of each step. The label `"@identity"` stands for the
reagent's own species, the single species of its composition; `"@identity:name"` stands for that of the reagent
`name`, for a system shared between related reagents.
"""
struct AcidBaseSpec
    species::Vector{String}
    pka::Vector{Float64}
end

"""
    ReagentEntry

The data-file form of a [`Reagent`](@ref): one file in a library's `reagents/` directory, named by the label the
reagent is bound to in its lab module (`water.toml`). The entry's identity is its phase and composition; a
density, a display name or a product does not change which reagent it is.

```toml
display_name = "Sodium Chloride"
phase = "solid"                  # solid, liquid or gas
density = "2.16 g/mL"            # optional

[composition]
species = [
  { name = "Na⁺", coefficient = 1 },
  { name = "Cl⁻", coefficient = 1 },
]

[[product]]                      # optional, one table per source of the reagent
supplier = "Sigma-Aldrich"
catalog_number = "S9888"

[acid_base]                      # optional
species = ["@identity", "Lactate⁻"]
pka = [3.86]
```

See [`ReagentComposition`](@ref) for the forms of `[composition]` and [`reagent_value`](@ref) for the `Reagent` built
from an entry.
"""
struct ReagentEntry <: RegistryEntry
    name::String
    display_name::String
    phase::Symbol
    density::Union{Missing,Unitful.Density}
    composition::ReagentComposition
    products::Vector{ReagentProduct}
    acid_base::Union{Missing,AcidBaseSpec}
end

registry_name(::Type{ReagentEntry}) = :reagents
identity_fields(::Type{ReagentEntry}) = (:phase,:composition)

const _reagent_phases = (solid = Solid,liquid = Liquid,gas = Gas)

function _read_composition(r::Fields)
    c = read_table(r,"composition")
    c === missing && return ReagentComposition(:unknown,missing,missing,missing,Tuple{String,Float64}[],false,true)
    formula = read_string(c,"formula";required=false)
    molar_mass = read_quantity(c,"molar_mass",u"g/mol")
    opaque = read_bool(c,"opaque")
    pubchemid = read_integer(c,"pubchemid")
    terms = read_tables(c,"species")
    by_mass = read_bool(c,"by_mass")
    store = read_bool(c,"store_molar_mass";default=true)
    given = (!ismissing(formula),opaque,terms !== missing)
    count(given) > 1 && fail(c,nothing,"give at most one of formula, opaque and species")
    !ismissing(formula) && !ismissing(molar_mass) && fail(c,"molar_mass","a composition with a formula takes no molar mass")
    terms !== missing && !ismissing(pubchemid) &&
        fail(c,"pubchemid","a composition of species takes no PubChem ID; give it to the species")
    !store && !ismissing(molar_mass) && fail(c,"store_molar_mass","a composition with a molar_mass stores it")
    by_mass && terms === missing && fail(c,"by_mass","by_mass applies to a list of species")
    !store && terms === missing && fail(c,"store_molar_mass","store_molar_mass applies to a list of species")
    kind = !ismissing(formula) ? :formula : opaque ? :opaque : terms !== missing ? :species :
        !ismissing(molar_mass) ? :molar_mass : :unknown
    species = Tuple{String,Float64}[]
    if terms !== missing
        isempty(terms) && fail(c,"species","a list of species needs at least one")
        for t in terms
            coefficient = _take(t,"coefficient")
            coefficient isa Real && !(coefficient isa Bool) || fail(t,"coefficient","must be a number, got $(repr(coefficient))")
            push!(species,(read_string(t,"name"),Float64(coefficient)))
        end
    end
    ReagentComposition(kind,formula,molar_mass,pubchemid,species,by_mass,store)
end

function _read_products(r::Fields)
    tables = read_tables(r,"product")
    tables === missing && return ReagentProduct[]
    map(tables) do t
        ReagentProduct(read_string(t,"supplier");catalog_number = read_string(t,"catalog_number";required=false),
            product_name = read_string(t,"product_name";required=false),
            manufacturer_number = read_string(t,"manufacturer_number";required=false),
            grade = read_string(t,"grade";required=false),notes = read_string(t,"notes";required=false))
    end
end

function _read_acid_base(r::Fields)
    t = read_table(r,"acid_base")
    t === missing && return missing
    species = read_strings(t,"species";required=true)
    pka = _take(t,"pka")
    (pka isa AbstractVector && all(x -> x isa Real && !(x isa Bool),pka)) || fail(t,"pka","must be an array of numbers")
    AcidBaseSpec(species,Float64.(pka))
end

function parse_entry(::Type{ReagentEntry},name::String,r::Fields)
    display_name = read_string(r,"display_name")
    phase = read_string(r,"phase")
    haskey(_reagent_phases,Symbol(phase)) || fail(r,"phase","must be one of $(join(keys(_reagent_phases),", ")), got \"$phase\"")
    density = read_quantity(r,"density",u"g/mL")
    ReagentEntry(name,display_name,Symbol(phase),density,_read_composition(r),_read_products(r),_read_acid_base(r))
end

function _species_entry(reagent::ReagentEntry,label::AbstractString)
    try
        lookup_entry(SpeciesEntry,label)
    catch e
        e isa UnknownEntryError || rethrow()
        throw(ArgumentError("reagent \"$(reagent.name)\" names species \"$label\", which is not registered"))
    end
end

function validate(e::ReagentEntry)
    c = e.composition
    isempty(e.display_name) && throw(ArgumentError("reagent \"$(e.name)\" has no display name"))
    ismissing(e.density) || e.density > zero(e.density) || throw(ArgumentError("reagent \"$(e.name)\": density must be positive"))
    for (label,coefficient) in c.species
        _species_entry(e,label)
        isfinite(coefficient) && coefficient >= 0 || throw(ArgumentError("reagent \"$(e.name)\": the coefficient of $label must be a non-negative number"))
    end
    c.by_mass && c.species[1][2] <= 0 && throw(ArgumentError(
        "reagent \"$(e.name)\": the first species of a by_mass composition needs a positive mass fraction"))
    if !ismissing(e.acid_base)
        a = e.acid_base
        length(a.species) >= 2 || throw(ArgumentError("reagent \"$(e.name)\": acid_base needs at least two species"))
        length(a.pka) == length(a.species)-1 || throw(ArgumentError(
            "reagent \"$(e.name)\": acid_base needs one pka per step, $(length(a.species)-1) for $(length(a.species)) species, got $(length(a.pka))"))
        for label in a.species
            if startswith(label,"@identity:")
                lookup_entry(ReagentEntry,label[length("@identity:")+1:end])
            elseif label != "@identity"
                _species_entry(e,label)
            end
        end
        "@identity" in a.species && length(c.species) > 1 && throw(ArgumentError(
            "reagent \"$(e.name)\": \"@identity\" needs a composition of one species, but it has $(length(c.species))"))
    end
    reagent_chemistry(CHESSCore,e) # the composition must build, which checks its formula and masses
    nothing
end

# --- values -------------------------------------------------------------------------------------------------------

"""
    define_species(m::Module, label)

The [`Species`](@ref) of the registered [`SpeciesEntry`](@ref) `label`. [`@define_chemistry`](@ref) binds it to
`label` in the lab module `m`.
"""
define_species(m::Module,label::AbstractString) = in_library(() -> species_value(lookup_entry(SpeciesEntry,label)),string(nameof(m)))

# The species named `label`, from whichever loaded library defines it.
_registered_species(label::AbstractString) = species_value(lookup_entry(SpeciesEntry,label))

function _entry_dissolution(c::ReagentComposition)
    if c.by_mass
        return by_mass((_registered_species(label) => w for (label,w) in c.species)...)
    end
    # Terms combine with `+` in the order given, as `a + 2*b + c` does.
    terms = [coefficient == 1 ? _registered_species(label) : coefficient*_registered_species(label) for (label,coefficient) in c.species]
    d = foldl(+,terms)
    d isa Species ? Dissolution(Dict(d => 1.0)) : d
end

"""
    reagent_chemistry(m::Module, entry::ReagentEntry)

The stored molecular weight and the [`Dissolution`](@ref) of the reagent `entry`. Its species may come from any
loaded library.
"""
function reagent_chemistry(m::Module,e::ReagentEntry)
    c = e.composition
    if c.kind === :formula
        _reagent_chemistry(e.display_name,c.formula,c.pubchemid)
    elseif c.kind === :molar_mass
        _reagent_chemistry(e.display_name,c.molar_mass,c.pubchemid)
    elseif c.kind === :opaque
        _reagent_chemistry(e.display_name,ismissing(c.molar_mass) ? opaque : opaque(c.molar_mass),c.pubchemid)
    elseif c.kind === :unknown
        _reagent_chemistry(e.display_name,missing,c.pubchemid)
    else
        d = _entry_dissolution(c)
        (!ismissing(c.molar_mass) ? c.molar_mass : c.store_molar_mass ? _dissolution_mass(d) : missing,d)
    end
end

"""
    define_reagent!(m::Module, label)

Build the [`Reagent`](@ref) of the registered [`ReagentEntry`](@ref) `label` of the library of the lab module `m`.
It records nothing: [`register_lab`](@ref) records the chemical properties, [`dissolution`](@ref) and
[`ReagentProduct`](@ref)s of every reagent of the library from its registry entry. [`@define_chemistry`](@ref)
binds the value to `label` in `m`.
"""
define_reagent!(m::Module,label::AbstractString) =
    in_library(() -> reagent_value(m,lookup_entry(ReagentEntry,label)),string(nameof(m)))

# Record the chemical properties, dissolution and products of the reagent entry `e` of the library of `m` in
# the global tables, and return the reagent. Entries come back from the registry whenever a library loads, so
# these tables need no copy kept in the lab module.
function _record_reagent!(m::Module,e::ReagentEntry,label::AbstractString)
    mw,d = reagent_chemistry(m,e)
    r = _reagent_phases[e.phase](e.display_name,mw,e.density)
    chemprops[Symbol(label)] = (mw,e.density)
    set_dissolution!(r,d)
    foreach(p -> add_reagent_product!(r,p),e.products)
    r
end

# Record every reagent of the library of the lab module `m`, as `register_lab` does after loading its data.
function _record_library_reagents!(m::Module)
    library = string(nameof(m))
    for (label,libraries) in registry(ReagentEntry).definitions
        e = get(libraries,library,nothing)
        e === nothing && continue
        in_library(() -> _record_reagent!(m,e,label),library)
    end
    nothing
end

"""
    reagent_value(m::Module, entry::ReagentEntry)

The [`Reagent`](@ref) that `entry` describes. It records nothing.
"""
function reagent_value(m::Module,e::ReagentEntry)
    mw,_ = reagent_chemistry(m,e)
    _reagent_phases[e.phase](e.display_name,mw,e.density)
end

function _acid_base_species(m::Module,label::AbstractString,r::Reagent)
    label == "@identity" && return only(keys(dissolution(r).products))
    if startswith(label,"@identity:")
        owner = lookup_entry(ReagentEntry,label[length("@identity:")+1:end])
        return only(keys(last(reagent_chemistry(m,owner)).products))
    end
    _registered_species(label)
end

"""
    register_acid_base_systems!(m::Module)

Register the [`AcidBaseSystem`](@ref) of every reagent of the library whose entry has an `[acid_base]` group and
which is bound in the lab module `m`. A lab module calls it from its `__init__`, after [`register_lab`](@ref).
"""
function register_acid_base_systems!(m::Module)
    for e in entries(ReagentEntry)
        ismissing(e.acid_base) && continue
        sym = Symbol(e.name)
        isdefined(m,sym) || continue
        r = getfield(m,sym)
        r isa Reagent || continue
        species = Species[_acid_base_species(m,label,r) for label in e.acid_base.species]
        set_acid_base_system!(r,AcidBaseSystem(species,e.acid_base.pka))
    end
    nothing
end

# --- products added by another library ------------------------------------------------------------------------

"""
    ReagentProductsEntry

Products a library adds to a reagent that it does not define: one file in the library's `reagent_products/`
directory, named by the label of the reagent (`reagent_products/urea.toml`).

```toml
[[product]]                      # the fields of a product in a reagent file
supplier = "Sigma-Aldrich"
catalog_number = "U5128"
```

The products add to those of the reagent and of other libraries. The reagent itself is not redefined, and the
library must depend on the one that defines it.
"""
struct ReagentProductsEntry <: RegistryEntry
    name::String
    products::Vector{ReagentProduct}
end

registry_name(::Type{ReagentProductsEntry}) = :reagent_products

parse_entry(::Type{ReagentProductsEntry},name::String,r::Fields) = ReagentProductsEntry(name,_read_products(r))

function validate(e::ReagentProductsEntry)
    isempty(e.products) && throw(ArgumentError("reagent_products \"$(e.name)\" lists no [[product]]"))
    lookup_entry(ReagentEntry,e.name)
    nothing
end

function on_register(e::ReagentProductsEntry)
    r = reagent_value(CHESSCore,lookup_entry(ReagentEntry,e.name))
    foreach(p -> add_reagent_product!(r,p),e.products)
end

# Libraries add to one another's lists, so two libraries with different files for one reagent do not collide.
# The registered entry holds the products of every library.
function register!(entry::ReagentProductsEntry)
    reg = registry(ReagentProductsEntry)
    validate(entry)
    context = load_context[]
    library = context === nothing ? "session" : context.library
    file = context === nothing ? "" : get(context.pending,(reg.name,entry.name),"")
    definitions = get!(() -> Dict{String,ReagentProductsEntry}(),reg.definitions,entry.name)
    own = get(definitions,library,nothing)
    if own !== nothing
        if library == "session"
            # code adds products one call at a time; the session's definition grows
            merged = ReagentProductsEntry(entry.name,union(own.products,entry.products))
            definitions[library] = merged
            reg.entries[entry.name] = ReagentProductsEntry(entry.name,union(get(reg.entries,entry.name,merged).products,entry.products))
            on_register(entry)
            return reg.entries[entry.name]
        end
        content_hash(own) == content_hash(entry) || _duplicate(reg,library,file,own,library,file,entry)
        return reg.entries[entry.name]
    end
    definitions[library] = entry
    reg.files[(library,entry.name)] = file
    existing = get(reg.entries,entry.name,nothing)
    products = existing === nothing ? entry.products : union(existing.products,entry.products)
    reg.entries[entry.name] = ReagentProductsEntry(entry.name,products)
    on_register(entry)
    reg.entries[entry.name]
end

# --- registering from code ----------------------------------------------------------------------------------------

"""
    add_species!(name; display_name=name, charge=0, formula, molar_mass, opaque=false, pubchemid, ion_parameters)

Register a species from code and return its [`Species`](@ref). The entry is a [`SpeciesEntry`](@ref) registered to the
`session` library by [`register!`](@ref), so it is validated as a data file is, and a second call with another
definition of `name` throws [`DuplicateEntryError`](@ref). Give at most one of `formula` (an elemental formula
string), `molar_mass` (a quantity in g/mol) and `opaque = true` (optionally with a `molar_mass`); with none, the
species has no known mass. `ion_parameters = (a = 4.0, b = 0.075)` sets the Truesdell-Jones parameters.

`name` is the label that `spc"name"` and [`species`](@ref) find the species by. The species is not bound to a
constant of any module; a lab library does that with [`@define_chemistry`](@ref).

```julia
julia> add_species!("Na⁺"; display_name = "Na+", charge = 1, formula = "Na", pubchemid = 923)
Na+
```
"""
function add_species!(name::AbstractString;display_name::AbstractString=name,charge::Integer=0,formula=missing,
        molar_mass=missing,opaque::Bool=false,pubchemid=missing,ion_parameters=missing)
    ip = ismissing(ion_parameters) ? missing : (a = Float64(ion_parameters.a),b = Float64(ion_parameters.b))
    e = SpeciesEntry(String(name),String(display_name),Int(charge),
        ismissing(formula) ? missing : String(formula),molar_mass,opaque,pubchemid,ip,(;))
    register!(e)
    species_value(e)
end

"""
    add_reagent!(name; phase, display_name=name, density, formula, molar_mass, opaque=false, pubchemid,
        species, by_mass=false, store_molar_mass=true, products=[], acid_base)

Register a reagent from code and return its [`Reagent`](@ref). The entry is a [`ReagentEntry`](@ref) registered to the
`session` library by [`register!`](@ref), with the validation of a data file, and the reagent's
[`dissolution`](@ref), chemical properties, [`ReagentProduct`](@ref)s and acid/base system are recorded as
[`@define_chemistry`](@ref) records them.

`phase` is `:solid`, `:liquid` or `:gas`. What the reagent is made of is one of `formula`, `molar_mass`,
`opaque = true` (optionally with a `molar_mass`), or `species`, a vector of `label => coefficient` pairs naming
registered species (a registered [`Species`](@ref) value may stand for its label, and a [`Dissolution`](@ref) of
registered species may be given whole, as in `species = Na⁺ + Cl⁻`) (with `by_mass = true` the coefficients are mass fractions); with none, nothing is known about it.
`pubchemid` goes with the first three and is an error with `species`. `products` is a vector of
[`ReagentProduct`](@ref)s. `acid_base = (species = [...], pka = [...])` names the species of an
[`AcidBaseSystem`](@ref) by label, with `"@identity"` for the reagent's own species.

`name` is the label that `rgt"name"` and [`reagent`](@ref) find the reagent by. The reagent is not bound to a constant
of any module.

```julia
julia> add_reagent!("glucose"; phase = :solid, display_name = "D-glucose", formula = "C6H12O6",
           density = 1.2u"g/mL", pubchemid = 5793)
D-glucose

julia> add_reagent!("saline"; phase = :liquid, species = ["Na⁺" => 1, "Cl⁻" => 1])
saline
```
"""
function add_reagent!(name::AbstractString;phase::Symbol,display_name::AbstractString=name,density=missing,
        formula=missing,molar_mass=missing,opaque::Bool=false,pubchemid=missing,species=nothing,by_mass::Bool=false,
        store_molar_mass::Bool=true,products=ReagentProduct[],acid_base=missing)
    haskey(_reagent_phases,phase) || throw(ArgumentError("phase must be one of $(join(keys(_reagent_phases),", ")), got :$phase"))
    given = (!ismissing(formula),opaque,species !== nothing)
    count(given) > 1 && throw(ArgumentError("give at most one of formula, opaque and species"))
    !ismissing(formula) && !ismissing(molar_mass) && throw(ArgumentError("a composition with a formula takes no molar_mass"))
    species !== nothing && !ismissing(pubchemid) && throw(ArgumentError(
        "a composition of species takes no PubChem ID; give it to the species"))
    !store_molar_mass && !ismissing(molar_mass) && throw(ArgumentError("a composition with a molar_mass stores it"))
    by_mass && species === nothing && throw(ArgumentError("by_mass applies to a list of species"))
    !store_molar_mass && species === nothing && throw(ArgumentError("store_molar_mass applies to a list of species"))
    kind = !ismissing(formula) ? :formula : opaque ? :opaque : species !== nothing ? :species :
        !ismissing(molar_mass) ? :molar_mass : :unknown
    terms = Tuple{String,Float64}[]
    if species !== nothing
        pairs_ = species isa Dissolution ? collect(species.products) : collect(species)
        isempty(pairs_) && throw(ArgumentError("a list of species needs at least one"))
        for (label,coefficient) in pairs_
            coefficient isa Real && !(coefficient isa Bool) || throw(ArgumentError("the coefficient of $label must be a number"))
            push!(terms,(label isa Species ? _species_label(label) : String(label),Float64(coefficient)))
        end
    end
    composition = ReagentComposition(kind,ismissing(formula) ? missing : String(formula),molar_mass,pubchemid,terms,by_mass,store_molar_mass)
    ab = ismissing(acid_base) ? missing : AcidBaseSpec(String.(collect(acid_base.species)),Float64.(collect(acid_base.pka)))
    e = ReagentEntry(String(name),String(display_name),phase,density,composition,ReagentProduct[products...],ab)
    registered = register!(e)
    in_library(String("session")) do
        _record_session_reagent!(registered,name)
    end
end

# The label under which a registered species entry describes `spc`.
function _species_label(spc::Species)
    labels = sort!([e.name for e in entries(SpeciesEntry) if species_value(e) == spc])
    isempty(labels) && throw(ArgumentError("the species $(name(spc)) is not registered; register it with add_species! first"))
    first(labels)
end

function _record_session_reagent!(e::ReagentEntry,label::AbstractString)
    r = _record_reagent!(CHESSCore,e,label)
    if !ismissing(e.acid_base)
        species = Species[_acid_base_species(CHESSCore,l,r) for l in e.acid_base.species]
        set_acid_base_system!(r,AcidBaseSystem(species,e.acid_base.pka))
    end
    r
end

"""
    add_product!(reagent, supplier; catalog_number, product_name, manufacturer_number, grade, notes)

Register a [`ReagentProduct`](@ref), a source the registered reagent `reagent` (a name) can be bought as, and return it.
The reagent must be registered. The product adds to those the reagent already has, so a reagent takes any number
of calls. Registering a product the reagent already has changes nothing.

```julia
julia> add_product!("urea", "Sigma-Aldrich"; catalog_number = "U5128", product_name = "Urea ACS reagent")
```
"""
function add_product!(reagent::AbstractString,supplier::AbstractString;kwargs...)
    p = ReagentProduct(supplier;kwargs...)
    register!(ReagentProductsEntry(String(reagent),[p]))
    p
end

# --- documentation ------------------------------------------------------------------------------------------------

function _species_doc(label::AbstractString,e::SpeciesEntry)
    chemistry = e.opaque ? "opaque" : !ismissing(e.formula) ? e.formula : ismissing(e.molar_mass) ? "unknown" : string(e.molar_mass)
    """
    $label

    The species $(e.display_name) (charge $(e.charge))

    Formula: $chemistry\\
    PubChem ID: $(e.pubchemid)
    """
end

function _reagent_doc(label::AbstractString,e::ReagentEntry)
    c = e.composition
    chemistry = c.kind === :species ? join(["$(coefficient == 1 ? "" : string(coefficient)*" ")$s" for (s,coefficient) in c.species]," + ") :
        c.kind === :formula ? c.formula : c.kind === :molar_mass ? string(c.molar_mass) :
        c.kind === :opaque ? "opaque" : "unknown"
    """
    $label

    The $(e.phase) reagent $(e.display_name)

    Chemistry: $chemistry\\
    Density: $(e.density)\\
    PubChem ID: $(c.pubchemid)
    """
end

# --- binding a library's chemistry to a lab module ----------------------------------------------------------------

"""
    @define_chemistry relative_path

Bind the species, reagents and recipes of the library at `relative_path` (relative to the file containing the macro
call) to constants of the lab module: `species/Na⁺.toml` defines `Na⁺` and `reagents/water.toml` defines `water`, each
with a docstring, so that `spc"Na+"`, `rgt"water"` and `MyLab.water` work. `recipes/thy_350mL.toml` defines
`thy_350mL`, the [`Stock`](@ref) of one batch of the [`RecipeEntry`](@ref), which `stock"thy_350mL"` also finds. The data files are read when the macro expands
and their entries are registered, so a data error stops the module from loading with the file and field named. The
directory must also be declared with [`@library_data`](@ref), which makes editing a data file recompile the module and
loads the library into the registries at run time. A species or reagent defined here must not use a label that
the module defines otherwise.

```julia
module MyLab
using CHESSCore
CHESSCore.@library_data "../library"
CHESSCore.@define_chemistry "../library"
function __init__()
    CHESSCore.register_lab(MyLab)
    CHESSCore.register_acid_base_systems!(MyLab)
end
end
```
"""
macro define_chemistry(relative_path)
    relative_path isa AbstractString || throw(ArgumentError("@define_chemistry takes a literal path string"))
    dir = normpath(joinpath(dirname(String(__source__.file)),relative_path))
    isdir(dir) || throw(ArgumentError("@define_chemistry: $dir does not exist"))
    species_dir = joinpath(dir,registry_directory(SpeciesEntry))
    reagent_dir = joinpath(dir,registry_directory(ReagentEntry))
    recipe_dir = joinpath(dir,registry_directory(RecipeEntry))
    dirs = [(E,d) for (E,d) in ((SpeciesEntry,species_dir),(ReagentEntry,reagent_dir),(RecipeEntry,recipe_dir)) if isdir(d)]
    loaded = _load_directories(string(nameof(__module__)),dirs)
    species = SpeciesEntry[e for e in loaded if e isa SpeciesEntry]
    reagents = ReagentEntry[e for e in loaded if e isa ReagentEntry]
    recipes = RecipeEntry[e for e in loaded if e isa RecipeEntry]
    body = Expr(:block)
    for e in species
        sym = Symbol(e.name)
        push!(body.args,:(const global $sym = $CHESSCore.define_species($(__module__),$(e.name))))
        push!(body.args,:(@doc $(_species_doc(e.name,e)) $sym))
    end
    for e in reagents
        sym = Symbol(e.name)
        push!(body.args,:(const global $sym = $CHESSCore.define_reagent!($(__module__),$(e.name))))
        push!(body.args,:(@doc $(_reagent_doc(e.name,e)) $sym))
    end
    append!(body.args,_recipe_bindings(__module__,recipes))
    push!(body.args,:nothing)
    esc(body)
end

# `H⁺` and `OH⁻` are defined in CHESSCore; registering them as entries lets reagent files name them.
function _register_builtin_species!()
    for (label,display_name,charge,formula,cid) in (("H⁺","H+",1,"H",1038),("OH⁻","OH-",-1,"OH",961))
        e = SpeciesEntry(label,display_name,charge,formula,missing,false,cid)
        species_value(e) == getfield(CHESSCore,Symbol(label)) || error("the registered species $label differs from CHESSCore.$label")
        Base.ScopedValues.with(() -> register!(e),load_context => LoadContext("CHESSCore"))
    end
    nothing
end
