# Stocks

```@meta
DocTestSetup = :(using CHESSCore, Unitful; import Main.ExampleLab)
DocTestFilters = [r"└ @ CHESSCore .*"]
```

A [`Stock`](@ref) is a combination of chemicals. It is what a `Well` holds. `Stock`
is an abstract type, and the concrete subtype depends on the contents:

- [`Empty`](@ref): nothing.
- [`Mixture`](@ref): solids only.
- [`Solution`](@ref): at least one liquid, and any solids.

A stock that also holds organisms is a [`Culture`](@ref), which [Organisms & Cultures](organisms-cultures.md)
describes. This page covers the chemical contents of a stock.

```jldoctest stocks
julia> Empty()
Empty Stock
```

## Building a stock from a quantity

Multiplying a quantity by a [`Reagent`](@ref) builds a stock:

```jldoctest stocks
julia> water_solution = 1u"mL" * rgt"water"
1.00 mL Solution (1 reagent(s))
 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  1.00 mL          100 %

julia> salt = 5u"g" * rgt"sodium_chloride"
5.00 g Mixture (1 reagent(s))
 Solids           Name             Amount  Concentration
─────────────────────────────────────────────────────────
 sodium_chloride  Sodium Chloride  5.00 g          100 %
```

## Mixing stocks

Adding two stocks produces the subtype that the combined contents call for. Water plus
salt is a `Solution`:

```jldoctest stocks
julia> saline = water_solution + salt
1.00 mL Solution (2 reagent(s))
 Solids           Name             Amount  Concentration
─────────────────────────────────────────────────────────
 sodium_chloride  Sodium Chloride  5.00 g    5.00 g mL⁻¹

 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  1.00 mL          100 %
```

[`quantity(::Stock)`](@ref) reports the total liquid volume only (1.00 mL here, excluding the
dissolved solid). Solids contribute to [`volume_estimate`](@ref), which estimates from density and
warns when a solid's density is unknown. The example lab's `sodium_chloride` is registered without a
density:

```jldoctest stocks
julia> volume_estimate(salt)
┌ Warning: volume_estimate: density unknown for Sodium Chloride; excluded from the estimate (result is a lower bound; warned once per reagent)
└ @ CHESSCore ...
0 mL
```

## Scaling

Multiplying or dividing a stock by a plain number scales every reagent proportionally. Multiplying by a
quantity scales the whole stock so that the quantity is its new total:

```jldoctest stocks
julia> double = 2*saline
2.00 mL Solution (2 reagent(s))
 Solids           Name             Amount  Concentration
─────────────────────────────────────────────────────────
 sodium_chloride  Sodium Chloride  10.0 g    5.00 g mL⁻¹

 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  2.00 mL          100 %

julia> tenmL = 10u"mL" * saline
10.0 mL Solution (2 reagent(s))
 Solids           Name             Amount  Concentration
─────────────────────────────────────────────────────────
 sodium_chloride  Sodium Chloride  50.0 g    5.00 g mL⁻¹

 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  10.0 mL          100 %
```

## The non-negativity constraint

Subtracting one stock from another throws [`MixingError`](@ref) if any reagent would go negative:

```jldoctest stocks
julia> saline - double
ERROR: Mixing Error with sodium_chloride
: attempted to add a negative quantity to a Stock
```

## Components

A stock tracks its reagents as components. DNA is a reagent that is tracked by mass, such as `250u"ng"`, and tables
write its name with the prefix `dna:` (see [DNA](reagents-species.md#DNA)). [`all_reagents`](@ref) lists the solid
and liquid reagents of a stock or of a vector of stocks without duplicates. [`all_components`](@ref) lists the
same reagents and also the organisms of a culture, so for a stock without organisms the two lists are the same
(see [Organisms & Cultures](organisms-cultures.md#Components-of-a-culture)). [`set_component`](@ref) returns a copy
of a stock with one component at an exact quantity, which is a mass for a solid and a volume for a liquid. A zero
quantity removes the component:

```jldoctest stocks
julia> all_reagents(saline)
2-element Vector{Reagent}:
 sodium_chloride
 water

julia> set_component(saline, rgt"sodium_chloride", 2u"g")
1.00 mL Solution (2 reagent(s))
 Solids           Name             Amount  Concentration
─────────────────────────────────────────────────────────
 sodium_chloride  Sodium Chloride  2.00 g    2.00 g mL⁻¹

 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  1.00 mL          100 %

julia> set_component(saline, rgt"sodium_chloride", 0u"g")
1.00 mL Solution (1 reagent(s))
 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  1.00 mL          100 %
```

[`reagent_df`](@ref) tabulates a vector of stocks with one row for each stock and one column for each
reagent. The cells hold the concentration of the reagent, or its quantity with `measure=quantity`.
[`component_df`](@ref) tabulates every component in the same way. The column names come from
[`component_to_string`](@ref). It uses the registered name of a component when it finds the component
in the `reagent_context` that is passed as a keyword, and the display name otherwise:

```jldoctest stocks
julia> reagent_df([saline, tenmL])
2×2 DataFrame
 Row │ Sodium Chloride  water
     │ Any              Any
─────┼──────────────────────────
   1 │ 5.0 g mL⁻¹       100.0 %
   2 │ 5.0 g mL⁻¹       100.0 %

julia> reagent_df([saline, tenmL]; measure=quantity)
2×2 DataFrame
 Row │ Sodium Chloride  water
     │ Any              Any
─────┼─────────────────────────────
   1 │ 5 g              1000 μL
   2 │ 50.0 g           10000.0 μL
```

[`reagent_display`](@ref) returns dictionaries from name to amount and concentration for the solids and
liquids of a stock, which are the values that the printed table of a stock shows. A third dictionary, ignored
here, holds the organisms of a culture:

```jldoctest stocks
julia> solids, liquids, _ = reagent_display(saline);

julia> collect(keys(solids))
1-element Vector{String}:
 "Sodium Chloride"

julia> solids["Sodium Chloride"]["Amount"]
(5.0, "g")
```

## Named stocks

[`add_stock!`](@ref) registers a named stock. [`@stock_str`](@ref) recalls it. A lab module needs no call: every
`Stock` constant that a registered lab module binds is registered under the name of the constant, so
a lab module should bind a stock to a name only if it is meant to be recalled:

```jldoctest stocks
julia> const saline_recipe = add_stock!(:saline_recipe, 1u"mL" * rgt"water" + 5u"g" * rgt"sodium_chloride")
1.00 mL Solution (2 reagent(s))
 Solids           Name             Amount  Concentration
─────────────────────────────────────────────────────────
 sodium_chloride  Sodium Chloride  5.00 g    5.00 g mL⁻¹

 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  1.00 mL          100 %
```

`saline_recipe` is also bound as a constant where it was registered. `stock"..."` recalls stocks
registered by a lab module, such as the example lab's LB broth:

```jldoctest stocks
julia> stock"lb_1000mL"
1.00 L Solution (2 reagent(s))
 Solids  Name      Amount  Concentration
─────────────────────────────────────────
 lb      LB Broth  25.0 g   25.0 mg mL⁻¹

 Liquids  Name   Amount  Concentration
───────────────────────────────────────
 water    water  1.00 L          100 %
```
