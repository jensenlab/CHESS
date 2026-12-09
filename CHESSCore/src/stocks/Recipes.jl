"""
    RecipeIngredient(kind, name, amount)

One ingredient of a [`RecipeEntry`](@ref): the reagent or recipe called `name` (`kind` is `:reagent` or
`:recipe`) and its `amount` in one batch. The amount of a solid reagent is a mass, that of a liquid reagent a
mass or a volume, and that of another recipe a volume of the stock that recipe makes.
"""
struct RecipeIngredient
    kind::Symbol
    name::String
    amount::Unitful.AbstractQuantity
end

"""
    FinalVolume(diluent, volume)

The final volume of a recipe that is made up to a volume: the stock is brought to `volume` with the liquid
reagent named `diluent`.
"""
struct FinalVolume
    diluent::String
    volume::Unitful.AbstractQuantity
end

"""
    TemplateStep(step, ingredients, note, params)

One step of a recipe's template: the name of a `CHESSProtocols` step type, the names of the ingredients the
step adds, an optional `note` for the technician and the step type's other parameters (`params`), which are
copied into the protocol as written. A template step never carries an amount of an ingredient.
"""
struct TemplateStep
    step::String
    ingredients::Vector{String}
    note::Union{Missing,String}
    params::Dict{String,Any}
end

"""
    RecipeEntry

The data-file form of a stock recipe: one file in a library's `recipes/` directory, named by the name of the
recipe (`thy_350mL.toml`).

```toml
description = "Todd-Hewitt broth with yeast extract"   # optional

[final_volume]                  # optional: bring the stock to this volume with the diluent
diluent = "water"
volume = "350 mL"

[[ingredient]]                  # the amounts of one batch
reagent = "thb"
amount = "12.95 g"

[[ingredient]]
recipe = "iron_1000x_50mL"      # another recipe: the amount is a volume of its stock
amount = "0.5 mL"

[[template]]                    # optional: the steps that make the stock, in order
step = "weigh_in"               # the name of a CHESSProtocols step type
ingredients = ["thb"]           # the ingredients the step adds
note = "Add slowly while stirring."
[template.params]               # the step type's other parameters, copied as written
```

An ingredient is a reagent or another recipe. Without `[final_volume]` the batch is the amounts added. With it,
the diluent is added to reach the volume, and the amount of diluent is not written. A batch is scaled to any
other volume with [`recipe_stock`](@ref) and, in `CHESSProtocols`, by `recipe_protocol`. Amounts are written only
in the recipe.

A recipe that needs special handling lists its `[[template]]` steps. A step names ingredients and no amounts, and
every ingredient is added by some step. Without a template the protocol adds the ingredients in the order listed
and then brings the stock to volume. [`recipe_problems`](@ref) lists what is wrong with a template.
"""
struct RecipeEntry <: RegistryEntry
    name::String
    description::Union{Missing,String}
    ingredients::Vector{RecipeIngredient}
    final_volume::Union{Missing,FinalVolume}
    template::Vector{TemplateStep}
end

registry_name(::Type{RecipeEntry}) = :recipes

const _recipe_mass = u"g"
const _recipe_volume = u"mL"

# The amount at `key`, a quantity string whose dimension is one of `units`.
function _read_amount(r::Fields,key::AbstractString,units::Tuple,what::AbstractString)
    v = _take(r,key)
    v === missing && fail(r,key,"required field is missing")
    v isa AbstractString || fail(r,key,"must be a quantity string with a unit, as in \"12.95 g\", got $(repr(v))")
    q = try
        parse_quantity(v)
    catch e
        e isa ArgumentError || rethrow()
        fail(r,key,e.msg)
    end
    any(u -> Unitful.dimension(q) == Unitful.dimension(u),units) ||
        fail(r,key,"\"$v\" is not $what")
    q > zero(q) || fail(r,key,"\"$v\" must be more than zero")
    q
end

function _read_ingredient(t::Fields)
    reagent = haskey(t.table,"reagent")
    reagent == haskey(t.table,"recipe") && fail(t,nothing,"an ingredient names either a reagent or a recipe")
    if reagent
        e = read_reference(t,"reagent",ReagentEntry)
        e.phase === :gas && fail(t,"reagent","reagent \"$(e.name)\" is a gas, which a recipe cannot add")
        what,units = e.phase === :solid ? ("a mass",(_recipe_mass,)) : ("a volume or a mass",(_recipe_volume,_recipe_mass))
        RecipeIngredient(:reagent,e.name,_read_amount(t,"amount",units,what))
    else
        e = read_reference(t,"recipe",RecipeEntry)
        RecipeIngredient(:recipe,e.name,_read_amount(t,"amount",(_recipe_volume,),"a volume"))
    end
end

function _read_final_volume(r::Fields)
    t = read_table(r,"final_volume")
    t === missing && return missing
    diluent = read_reference(t,"diluent",ReagentEntry)
    diluent.phase === :liquid || fail(t,"diluent","\"$(diluent.name)\" is not a liquid")
    FinalVolume(diluent.name,_read_amount(t,"volume",(_recipe_volume,),"a volume"))
end

function _read_template_step(t::Fields)
    step = read_string(t,"step")
    ingredients = read_strings(t,"ingredients")
    note = read_string(t,"note";required=false)
    params = _take(t,"params")
    params === missing && (params = Dict{String,Any}())
    params isa AbstractDict || fail(t,"params","must be a table, got $(repr(params))")
    TemplateStep(step,ingredients,note,Dict{String,Any}(params))
end

function parse_entry(::Type{RecipeEntry},name::String,r::Fields)
    description = read_string(r,"description";required=false)
    ingredients = RecipeIngredient[_read_ingredient(t) for t in read_tables(r,"ingredient";required=true)]
    final_volume = _read_final_volume(r)
    steps = read_tables(r,"template")
    template = steps === missing ? TemplateStep[] : TemplateStep[_read_template_step(t) for t in steps]
    RecipeEntry(name,description,ingredients,final_volume,template)
end

function validate(e::RecipeEntry)
    isempty(e.ingredients) && throw(ArgumentError("recipe \"$(e.name)\" lists no [[ingredient]]"))
    names = [i.name for i in e.ingredients]
    dup = [n for n in unique(names) if count(==(n),names) > 1]
    isempty(dup) || throw(ArgumentError("recipe \"$(e.name)\" lists $(join(dup,", ")) more than once"))
    if !ismissing(e.final_volume)
        e.final_volume.diluent in names && throw(ArgumentError(
            "recipe \"$(e.name)\" brings the stock to volume with $(e.final_volume.diluent), so it is not also an ingredient"))
    end
    nothing
end

# --- scaling --------------------------------------------------------------------------------------------------------

function _recipe_entry(name::AbstractString)
    lookup_entry(RecipeEntry,name)
end

"""
    recipe_volume(recipe::RecipeEntry)

The volume of one batch: the final volume if the recipe states one, otherwise the volume estimate of the amounts
added (a lower bound when a density is unknown).
"""
recipe_volume(e::RecipeEntry) = ismissing(e.final_volume) ? volume_estimate(recipe_stock(e)) : e.final_volume.volume

# The stock of `scale` batches of the ingredients alone.
function _ingredient_stock(e::RecipeEntry,scale::Real)
    parts = Stock[]
    for i in e.ingredients
        if i.kind === :reagent
            push!(parts,scale*i.amount*reagent_value(CHESSCore,lookup_entry(ReagentEntry,i.name)))
        else
            sub = _recipe_entry(i.name)
            push!(parts,scale*Unitful.uconvert(Unitful.NoUnits,i.amount/recipe_volume(sub))*recipe_stock(sub))
        end
    end
    foldl(+,parts)
end

"""
    recipe_stock(recipe::RecipeEntry, scale=1)
    recipe_stock(recipe::RecipeEntry, volume)

The [`Stock`](@ref) a recipe makes: `scale` batches (one by default), or the number of batches that make
`volume`. A recipe with a final volume holds the amount of diluent that brings the stock to the volume,
using [`volume_estimate`](@ref), and throws `ArgumentError` when the other ingredients already exceed it.

```julia
julia> recipe_stock(lookup_entry(RecipeEntry,"thy_350mL"),1u"L")
```
"""
function recipe_stock(e::RecipeEntry,scale::Real=1)
    scale > 0 || throw(ArgumentError("a recipe is scaled by a positive number, got $scale"))
    st = _ingredient_stock(e,scale)
    ismissing(e.final_volume) && return st
    target = scale*e.final_volume.volume
    add = target - volume_estimate(st)
    add > zero(add) || throw(ArgumentError(
        "recipe \"$(e.name)\": the ingredients already take up $(volume_estimate(st)), more than the final volume $target"))
    diluent = reagent_value(CHESSCore,lookup_entry(ReagentEntry,e.final_volume.diluent))
    st + add*diluent
end

function recipe_stock(e::RecipeEntry,volume::Unitful.AbstractQuantity)
    Unitful.dimension(volume) == Unitful.dimension(_recipe_volume) || throw(ArgumentError("a recipe is scaled to a volume, got $volume"))
    recipe_stock(e,Unitful.uconvert(Unitful.NoUnits,volume/recipe_volume(e)))
end

"""
    recipe_amounts(recipe::RecipeEntry, scale=1)
    recipe_amounts(recipe::RecipeEntry, volume)

The amounts to add for `scale` batches, or for `volume`: a vector of `(name, kind, amount)` in the order the
ingredients are listed, then the diluent as `(name, :diluent, volume)` with the final volume when the recipe has
one. The amount of a recipe with a final volume is not the diluent added but the final volume.
"""
function recipe_amounts(e::RecipeEntry,scale::Real=1)
    scale > 0 || throw(ArgumentError("a recipe is scaled by a positive number, got $scale"))
    out = NamedTuple{(:name,:kind,:amount),Tuple{String,Symbol,Unitful.AbstractQuantity}}[]
    for i in e.ingredients
        push!(out,(name = i.name,kind = i.kind,amount = scale*i.amount))
    end
    ismissing(e.final_volume) || push!(out,(name = e.final_volume.diluent,kind = :diluent,amount = scale*e.final_volume.volume))
    out
end

function recipe_amounts(e::RecipeEntry,volume::Unitful.AbstractQuantity)
    Unitful.dimension(volume) == Unitful.dimension(_recipe_volume) || throw(ArgumentError("a recipe is scaled to a volume, got $volume"))
    recipe_amounts(e,Unitful.uconvert(Unitful.NoUnits,volume/recipe_volume(e)))
end

# --- templates ------------------------------------------------------------------------------------------------------

# Step types whose ingredients are added by weighing, so their amounts must be masses.
const _weighed_steps = ("weigh_in","make_solution")
# Step types that bring the stock to its final volume.
const _volume_steps = ("make_solution","bring_to_volume")

"""
    recipe_problems(recipe::RecipeEntry)

What is wrong with the template of `recipe`, as a vector of messages (empty when there is none or it is
sound):

- a step names an ingredient the recipe lacks;
- an ingredient is not added by any step;
- a step that weighs names an ingredient whose amount is not a mass;
- a step that brings the stock to volume is used by a recipe with no `[final_volume]`.

The names of the step types are checked against `CHESSProtocols` when a protocol is generated. A recipe without a
template has no problems.
"""
function recipe_problems(e::RecipeEntry)
    problems = String[]
    isempty(e.template) && return problems
    amounts = Dict(i.name => i.amount for i in e.ingredients)
    added = Set{String}()
    for (k,s) in enumerate(e.template)
        for n in s.ingredients
            if haskey(amounts,n)
                push!(added,n)
                s.step in _weighed_steps && Unitful.dimension(amounts[n]) != Unitful.dimension(_recipe_mass) &&
                    push!(problems,"template step $k ($(s.step)) weighs $n, whose amount is not a mass")
            else
                push!(problems,"template step $k ($(s.step)) names $n, which is not an ingredient")
            end
        end
        s.step in _volume_steps && ismissing(e.final_volume) &&
            push!(problems,"template step $k ($(s.step)) brings the stock to volume, but the recipe has no final_volume")
    end
    for i in e.ingredients
        i.name in added || push!(problems,"ingredient $(i.name) is not added by any template step")
    end
    problems
end

# --- binding to a lab module ---------------------------------------------------------------------------------------

function _recipe_doc(e::RecipeEntry)
    batch = ismissing(e.final_volume) ? "the amounts added" : "made up to $(e.final_volume.volume) with $(e.final_volume.diluent)"
    """
    $(e.name)

    A recipe for a stock, $batch.$(ismissing(e.description) ? "" : "\n\n"*e.description)
    """
end

# The expressions that bind each recipe of `entries` to a constant of `m`, as `@stock` does, and register its
# stock under that name for `stock"..."`.
function _recipe_bindings(m::Module,entries)
    body = Expr[]
    for e in entries
        sym = Symbol(e.name)
        push!(body,:(const global $sym = $CHESSCore.recipe_stock($CHESSCore.lookup_entry($CHESSCore.RecipeEntry,$(e.name)))))
        push!(body,:($CHESSCore._stockrecipes($m)[$(QuoteNode(sym))] = $sym))
        push!(body,:(@doc $(_recipe_doc(e)) $sym))
    end
    body
end
