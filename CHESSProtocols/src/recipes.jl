# Protocols generated from stock recipes. The recipe holds the amounts of one batch and, when it needs special
# handling, a template of steps that name ingredients. The protocol is the recipe scaled to a batch.

# Roles a template step needs for the vessel and the equipment, which a recipe does not name.
const _RECIPE_VESSEL_ROLE = "vessel"
const _RECIPE_STEP_DEFAULTS = Dict("autoclave" => Dict{String,Any}("vessel" => _RECIPE_VESSEL_ROLE, "autoclave" => "autoclave"))

# An amount written as a step parameter, to six significant digits so scaling leaves no floating-point noise.
function _recipe_quantity(q::Unitful.AbstractQuantity)
    n = round(Unitful.ustrip(q); sigdigits = 6)
    return quantity_string(n * Unitful.unit(q))
end

_ismass_q(q) = Unitful.dimension(q) == Unitful.dimension(u"g")

"""
    recipe_protocol(recipe, batch = 1; name, revision = 1) -> Protocol

The protocol that makes `batch` of a stock `recipe` (a [`RecipeEntry`](@ref CHESSCore.RecipeEntry) or its name):
a number of batches, or the volume of stock wanted. Every amount is the recipe's, scaled to the batch.

The protocol declares a role for the vessel (`"vessel"`), one for each ingredient (named by the ingredient) and,
for a recipe with a final volume, one for the diluent (named by the diluent reagent). Bind each role to the well
it stands for when the protocol is compiled.

Without a template, the ingredients are added in the order the recipe lists them (an ingredient given as a mass is weighed in
with `weigh_in`, one given as a volume goes in with `transfer`), and a recipe with a final volume ends with
`bring_to_volume`. With a template, each step becomes protocol steps:

| Template step | Protocol steps |
|:--|:--|
| `weigh_in` | one `weigh_in` for each ingredient it names |
| `transfer` | one `transfer` for each ingredient it names |
| `make_solution` | one `make_solution` with the named ingredients as solutes, made up to the final volume |
| `bring_to_volume` | `bring_to_volume` to the final volume |
| any other step type | the step, with its `params` as written; `autoclave` also gets the `vessel` and `autoclave` roles |

A note becomes a `manual_mark` step before the step it belongs to. A template step of type `manual_mark` takes its
text from the note. Throws `ArgumentError` if the template has problems (see [`recipe_problems`](@ref CHESSCore.recipe_problems)),
names a step type that is not registered, or the batch is not possible.

```julia
julia> p = recipe_protocol("thy_350mL", 1u"L");

julia> [s.type for s in p.steps]
3-element Vector{String}:
 "weigh_in"
 "weigh_in"
 "bring_to_volume"
```
"""
function recipe_protocol(recipe::RecipeEntry, batch = 1; name::AbstractString = "make_" * recipe.name, revision::Integer = 1)
    problems = recipe_problems(recipe)
    isempty(problems) || throw(ArgumentError("recipe \"$(recipe.name)\" has template problems:\n  " * join(problems, "\n  ")))
    amounts = CHESSCore.recipe_amounts(recipe, batch)
    ingredient = Dict(a.name => a for a in amounts if a.kind !== :diluent)
    diluent = recipe.final_volume === missing ? nothing : only(a for a in amounts if a.kind === :diluent)
    haskey(ingredient, _RECIPE_VESSEL_ROLE) && throw(ArgumentError(
        "recipe \"$(recipe.name)\" has an ingredient called \"$_RECIPE_VESSEL_ROLE\", which is the role of the vessel"))
    isnothing(diluent) || haskey(ingredient, diluent.name) && throw(ArgumentError("the diluent $(diluent.name) is also an ingredient"))

    steps = Step[]
    roles = Role[Role(_RECIPE_VESSEL_ROLE; description = "the vessel the stock is made in")]
    for i in recipe.ingredients
        push!(roles, Role(i.name; description = i.kind === :recipe ? "the stock made by recipe $(i.name)" : "the reagent $(i.name)"))
    end
    isnothing(diluent) || push!(roles, Role(diluent.name; description = "the diluent"))
    add!(type, params) = push!(steps, Step("s$(length(steps) + 1)", type, 1, params))
    note!(text) = ismissing(text) || add!("manual_mark", Dict{String,Any}("text" => text))

    weigh!(n) = add!("weigh_in", Dict{String,Any}("source" => n, "destination" => _RECIPE_VESSEL_ROLE,
                                                  "mass" => _recipe_quantity(ingredient[n].amount)))
    transfer!(n) = add!("transfer", Dict{String,Any}("source" => n, "destination" => _RECIPE_VESSEL_ROLE,
                                                     "quantity" => _recipe_quantity(ingredient[n].amount)))
    function to_volume!()
        add!("bring_to_volume", Dict{String,Any}("destination" => _RECIPE_VESSEL_ROLE, "diluent" => diluent.name,
                                                 "volume" => _recipe_quantity(diluent.amount)))
    end

    if isempty(recipe.template)
        for i in recipe.ingredients
            _ismass_q(i.amount) ? weigh!(i.name) : transfer!(i.name)
        end
        isnothing(diluent) || to_volume!()
    else
        for t in recipe.template
            isempty(step_type_versions(t.step)) && throw(ArgumentError(
                "recipe \"$(recipe.name)\": template step \"$(t.step)\" is not a registered step type"))
            if t.step == "manual_mark"
                isempty(t.ingredients) || throw(ArgumentError("recipe \"$(recipe.name)\": a manual_mark step adds no ingredients"))
                ismissing(t.note) && throw(ArgumentError("recipe \"$(recipe.name)\": a manual_mark step needs a note"))
                note!(t.note)
                continue
            end
            note!(t.note)
            if t.step == "weigh_in"
                foreach(weigh!, t.ingredients)
            elseif t.step == "transfer"
                foreach(transfer!, t.ingredients)
            elseif t.step == "make_solution"
                add!("make_solution", Dict{String,Any}("vessel" => _RECIPE_VESSEL_ROLE, "diluent" => diluent.name,
                                                       "volume" => _recipe_quantity(diluent.amount),
                                                       "solutes" => Any[Dict{String,Any}("source" => n, "mass" => _recipe_quantity(ingredient[n].amount))
                                                                        for n in t.ingredients]))
            elseif t.step == "bring_to_volume"
                to_volume!()
            else
                isempty(t.ingredients) || throw(ArgumentError(
                    "recipe \"$(recipe.name)\": step type \"$(t.step)\" does not add ingredients, but the template step names $(join(t.ingredients, ", "))"))
                params = merge(get(_RECIPE_STEP_DEFAULTS, t.step, Dict{String,Any}()), t.params)
                t.step == "autoclave" && !any(r -> r.name == "autoclave", roles) && push!(roles, Role("autoclave"; description = "the autoclave"))
                add!(t.step, params)
            end
        end
    end
    amount = batch isa Unitful.AbstractQuantity ? string(batch) : string(batch, batch == 1 ? " batch" : " batches")
    Protocol(name, steps; revision, roles, description = "Make $amount of $(recipe.name).")
end

recipe_protocol(recipe::AbstractString, batch = 1; kwargs...) = recipe_protocol(CHESSCore.lookup_entry(RecipeEntry, recipe), batch; kwargs...)
