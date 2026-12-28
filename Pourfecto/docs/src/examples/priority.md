```@meta
EditURL = "../../../examples/priority/priority.jl"
```

# Priority: Dosing a Poorly Water-Soluble Drug

This example prepares wells at a high and a low concentration of a drug that is
only mildly soluble in water but dissolves well in DMSO. Two drug stocks are
available: one dissolved in water at a low, solubility-limited concentration,
and one dissolved in DMSO at a much higher concentration. DMSO is cytotoxic at
high concentrations, so the plan should draw from the water stock whenever the
dose allows it and use the DMSO stock only when the water stock's low
concentration makes that impossible. The rest of each well is backfilled with
water.

These goals compete: the water stock alone cannot deliver a high dose without
exceeding a well's volume, and the DMSO stock delivers DMSO along with the
drug. No plan hits an exact drug dose with zero DMSO. [`PriorityDict`](@ref)
expresses "get the drug dose right; prefer the water stock and minimize DMSO;
let backfill water make up the rest". Pourfecto then chooses which stock to
draw from, as the [Setting priority explicitly](@ref) section below shows.

```julia
using Pourfecto, CHESSCore, Unitful, DataFrames
```

## Reagents and source labware

The water-based stock is dilute (0.1 µg of drug per µL of water), modeling
limited water solubility: a high dose from this stock alone would need more
volume than a well can hold. The DMSO-based stock is concentrated (10 µg of
drug per µL of DMSO), so a few microliters covers even the high dose. A third
reservoir supplies pure water for backfilling.

```julia
drug = string_to_component("drug", Solid)
dmso = string_to_component("dmso", Liquid)
water = string_to_component("water", Liquid)

water_drug_reservoir = build_location(loc"DeepReservoir")
wells(water_drug_reservoir)[1].stock = 10u"mg" * drug + 100u"mL" * water

dmso_drug_reservoir = build_location(loc"DeepReservoir")
wells(dmso_drug_reservoir)[1].stock = 100u"mg" * drug + 10u"mL" * dmso

water_reservoir = build_location(loc"DeepReservoir")
wells(water_reservoir)[1].stock = 100u"mL" * water
```

## Target plate

The first row of the plate gets a high drug dose (50 µg), the second row a low
dose (5 µg), each backfilled to 200 µL with water. Delivering 50 µg from the
water stock alone would take 500 µL, more than a well holds, so any feasible
plan for the high-dose row needs some DMSO stock. DMSO is not mentioned in a
target's composition, so every well's declared DMSO target is zero.

```julia
target_plate = build_location(loc"WP96")

high_dose = 50u"µg"
low_dose = 5u"µg"
fill_volume = 200u"µL"

for col in 1:8
    wells(target_plate)[1, col].stock = high_dose * drug + fill_volume * water
    wells(target_plate)[2, col].stock = low_dose * drug + fill_volume * water
end

source_labware = [water_drug_reservoir, dmso_drug_reservoir, water_reservoir]
configs = ["single_channel_default", "eight_channel_horizontal_default", "plate_master_default"]
```

## A first attempt: priority without DMSO

One option is to set a priority for the drug only and leave DMSO alone:

```julia
naive_priority = PriorityDict("drug" => UInt64(1))
```

A reagent that appears only in source stocks and never in a target's declared
composition is automatically assigned priority `0`, which means "blocked": its
delivered amount must match its target exactly. DMSO is not declared in any
target, so its target amount is zero, and priority `0` forces *zero net DMSO
delivery to every well*.

With only one drug source this would make the model infeasible. Because a
second, DMSO-free source (the dilute water stock) exists, Pourfecto finds a
solution that gives up on the drug dose instead. `drug` is priority `1`, not
`0`, so its slack is minimized and not required to be zero, and with DMSO
blocked the solver can draw only from the water stock:

```julia
pc_naive = pourfecto(source_labware, [target_plate], configs; priority=naive_priority)
```

## Setting priority explicitly

To fix this, give DMSO its own nonzero priority, ranked below the drug. The
plan hits the drug dose first, then minimizes DMSO (its target is zero, so
minimizing its slack minimizes the amount delivered) subject to the drug tier,
and lets water, the lowest priority, absorb the remaining volume.

```julia
priority = PriorityDict(
    "drug" => UInt64(1),
    "dmso" => UInt64(2),
    "water" => typemax(UInt64),
)

pc = pourfecto(source_labware, [target_plate], configs; priority=priority)
```

## Comparing the naive and explicit runs

[`planned_stocks`](@ref) reconstructs what Pourfecto planned to deliver to each
well, and [`target_stocks`](@ref) is what was requested. [`transfers`](@ref) is
the source-by-target volume matrix, which shows how much of each well came from
the water-based drug stock and from the DMSO-based drug stock.
`CHESSCore.concentration` turns a planned well's composition into a
concentration for each species: mass per volume for the solid `drug`, volume
fraction for the liquids `dmso` and `water`. Every well within a dose row is
identical, so one representative well per (run, dose) pair is enough to compare
the two runs.

```julia
comparison = DataFrame()
for (run, pcast) in [("naive", pc_naive), ("explicit", pc)]
    planned = planned_stocks(pcast)
    requested = target_stocks(pcast)
    V = transfers(pcast)  # rows follow `source_labware` order: [water-drug, DMSO-drug, backfill water]
    for (dose, target) in [("high", high_dose), ("low", low_dose)]
        i = findfirst(t -> uconvert(u"µg", quantity(t, drug)) == target, requested)
        push!(comparison, (
            run=run,
            dose=dose,
            from_water_stock=V[1, i] * u"µL",
            from_dmso_stock=V[2, i] * u"µL",
            drug_conc=uconvert(u"µg/µL", concentration(planned[i], drug)),
            dmso_conc=uconvert(u"percent", concentration(planned[i], dmso)),
            water_conc=uconvert(u"percent", concentration(planned[i], water)),
        ))
    end
end

comparison
```

This page is generated without running a solver, so the block above shows the
code that builds the table and not a result. Running it locally with a solver
such as Gurobi produces:

| Run      | Dose | Water Stock (µL) | DMSO Stock (µL) | Drug Conc. (µg/µL) | DMSO Conc. (%) | Water Conc. (%) |
|:---------|:-----|------------------:|------------------:|--------------------:|----------------:|-----------------:|
| Naive    | High | 200.0             | 0.0               | 0.100               | 0.0             | 100.0            |
| Naive    | Low  | 50.0              | 0.0               | 0.025               | 0.0             | 100.0            |
| Explicit | High | 197.0             | 3.0               | 0.2485              | 1.5             | 98.5             |
| Explicit | Low  | 50.0              | 0.0               | 0.025               | 0.0             | 100.0            |

In the naive rows, `from_dmso_stock` is zero (DMSO is blocked), which caps
`drug_conc` on the high-dose row well below the intended 0.25 µg/µL. The water
stock alone cannot carry more than that within a well's volume, so the
shortfall appears as a low concentration with no error.

In the explicit rows, `drug_conc` is close to the target on both rows,
`dmso_conc` is nonzero only on the high-dose row (and far smaller than if DMSO
alone supplied the dose), and `from_water_stock` is as large as the volume
budget allows. Pourfecto uses the dilute water stock first and tops up with the
DMSO stock for what the volume budget cannot reach.

When a needed reagent is available from more than one source and one source
carries something undesirable, give the undesirable carrier an explicit low,
nonzero priority. An unset priority means "blocked", not "don't care". Depending
on whether a carrier-free route exists, a blocked reagent makes the plan
infeasible or, as here, silently caps the accuracy of a reagent that already
has a priority.

---

*This page was generated using [Literate.jl](https://github.com/fredrikekre/Literate.jl).*

