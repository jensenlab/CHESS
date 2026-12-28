```@meta
EditURL = "../../../examples/combinatorial_media/combinatorial_media.jl"
```

# Combinatorial Media Preparation

This example reproduces a high-throughput microbial growth experiment:
preparing 480 unique 200 µL media wells (five 96-well target plates), each
containing a random subset of up to 48 candidate reagents dissolved in water.

The source stocks are in three labware types:

1. A deep 96-well plate holding the 48 reagent stocks (plus a few spare
   wells of water).
2. An SLAS-format reservoir of water.
3. A 1000 mL bottle of water.

Pourfecto may use any combination of seven liquid-handler configurations, but
not every source labware is compatible with every instrument: multiwell-plate
instruments cannot hold a 1000 mL bottle on their deck, and plate-filling
instruments like the Tempest cannot accept multiwell plates as sources.
Pourfecto satisfies these constraints while it searches for a schedule. The
example shows how the available source labware and the scheduling objective
affect the plan.

```julia
using Pourfecto, CHESSCore, Unitful, Random, DataFrames, CSV
```

The media compositions are random, so this example sets a seed.

```julia
Random.seed!(48207531)
```

## Reagents and source labware

```julia
reagents = [string_to_component("R$i", Solid) for i in 1:48]
water = string_to_component("water", Liquid)
```

The deep 96-well source plate holds each reagent stock twice, in different
wells, so the scheduler can choose which well to draw from.

```julia
source_deep_well = build_location(loc"DeepWP96")

for r in eachindex(reagents)
    st = 2u"ml" * water + 1u"g" * reagents[r]
    wells(source_deep_well)[r].stock = st
    wells(source_deep_well)[r+length(reagents)].stock = st
end

water_deep_reservoir = build_location(loc"DeepReservoir")
wells(water_deep_reservoir)[1].stock = 100u"mL" * water

water_bottle = build_location(loc"Bottle1L")
wells(water_bottle)[1].stock = 1u"L" * water
```

## Randomized target plates

Each of the five target plates gets 200 µL of water per well, plus a random
0.1 mg dose of each reagent (independently, with 50% probability per
reagent per well).

```julia
n_plates = 5
target_plates = Labware[]

for p in 1:n_plates
    plt = build_location(loc"WP96")
    for well in wells(plt)
        well.stock = 200u"µL" * water
        for r in reagents
            if rand() <= 0.5
                well.stock += 0.1u"mg" * r
            end
        end
    end
    push!(target_plates, plt)
end
```

## Priority and configurations

Water is deprioritized relative to the 48 named reagents, so Pourfecto
favors the exact reagent composition over the water volume. Small deviations
in total water volume are acceptable for getting the reagent doses right.

```julia
priority = PriorityDict("water" => typemax(UInt64))

source_labware_all = [source_deep_well, water_deep_reservoir, water_bottle]
source_labware_no_reservoir = [source_deep_well, water_bottle]
configs = ["single_channel_default", "eight_channel_vertical_default", "eight_channel_horizontal_default",
    "plate_master_default", "cobra_default", "nimbus_default", "tempest_default"]
```

## Comparing scheduling scenarios

The four scenarios vary the available source labware or the scheduling
objective:

1. **All Sources** — every source labware available, default
   `"min_cost_flow"` objective.
2. **No Reservoir** — the SLAS reservoir removed, so the scheduler routes more
   water through the 1000 mL bottle.
3. **Minimize Active Flows** — all sources available, but scheduling
   minimizes the number of discrete dispense operations instead of cost.
4. **Minimize Configurations** — all sources available, scheduling
   minimizes the number of distinct instrument configurations used.

```julia
pc1, time1 = @timed pourfecto(source_labware_all, target_plates, configs; priority=priority, solver_timelimit=45)

pc2, time2 = @timed pourfecto(source_labware_no_reservoir, target_plates, configs; priority=priority, solver_timelimit=45)

pc3, time3 = @timed pourfecto(source_labware_all, target_plates, configs; priority=priority, objective="min_active_flow", solver_timelimit=300)

pc4, time4 = @timed pourfecto(source_labware_all, target_plates, configs; priority=priority, objective="min_config", solver_timelimit=100)
```

## Reporting results

For each scenario, the table tallies the transfers performed by each
instrument configuration, the total scheduled flow volume, the number of
active (nonzero) flows, and the solve time.

```julia
pcs = [pc1, pc2, pc3, pc4]
tms = [time1, time2, time3, time4]
names = ["All Sources", "No Reservoir", "Minimize Active Flows", "Minimize Configurations"]

ts = transfers.(pcs)
fs = flows.(pcs)
as = map(x -> flows(x) .> 1e-4, pcs)
config_trfs = map(x -> sum.(transfers_by_config(x)), pcs)

df = DataFrame()
for i in eachindex(pcs)
    d = (
        name=names[i],
        single_channel=config_trfs[i][1],
        eight_channel=sum(config_trfs[i][2:3]),
        plate_master=config_trfs[i][4],
        cobra=config_trfs[i][5],
        nimbus=config_trfs[i][6],
        tempest=config_trfs[i][7],
        transfers=sum(ts[i]),
        flows=sum(fs[i]),
        active_flows=sum(as[i]),
        time=tms[i],
    )
    push!(df, d)
end

df
```

In the table:

- **No Reservoir** relies more on the 1000 mL bottle and the instruments that
  can reach it, since the SLAS reservoir is unavailable.
- **Minimize Active Flows** tends to reduce the `active_flows` column relative
  to the default objective, consolidating water dispenses into fewer, larger
  operations.
- **Minimize Configurations** tends to concentrate transfers onto fewer
  instrument types, at the cost of solve time or total flow.

The comparison table is saved alongside the example.

```julia
CSV.write(joinpath(@__DIR__, "combinatorial_media_results.csv"), df)
```

## Saving the pourcasts

Each pourcast is written to JSON with [`pourcast_to_json`](@ref), so the
schedules can be inspected later without re-solving. The companion script
`analyze_pourcasts.jl` loads these files and compares each pourcast's
planned stocks against its target stocks.

```julia
slugs = ["all_sources", "no_reservoir", "min_active_flows", "min_configurations"]
pourcast_dir = joinpath(@__DIR__, "pourcasts")
mkpath(pourcast_dir)

for i in eachindex(pcs)
    open(joinpath(pourcast_dir, "$(slugs[i]).json"), "w") do io
        write(io, pourcast_to_json(pcs[i]))
    end
end
```

---

*This page was generated using [Literate.jl](https://github.com/fredrikekre/Literate.jl).*

