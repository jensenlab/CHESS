# Instances for the shot-count scale benchmark (see README.md).
#
#   plate scale:   Tempest, 384-well plates, `n_wells` wells (build_tempest_instance)
#   large vessels: Nimbus, 50 mL conical targets with volumes above the compiler limit (build_large_vessel_instance)
#
# Each builder returns a NamedTuple (name, family, size, n_targets, sources, targets, configs, config_labels, note).
# `size` is the x axis of the scaling report: wells for Tempest, target vessels for Nimbus.

using Pourfecto, CHESSCore, Unitful, Random

# the plan 6 generator (conical50, reagent_sources, TARGET_MULTIPLIERS, REAGENT_A/B), reused unchanged
include(joinpath(@__DIR__, "..", "shot_count_cost", "generate_instances.jl"))

## Plate scale (Tempest)

# same reagents, doses and bottles as combinatorial_media_scaling/generate_problem.jl (N_REAGENTS, WELL_VOLUME, REAGENT_DOSE_RANGE)
include(joinpath(@__DIR__, "..", "combinatorial_media_scaling", "generate_problem.jl"))

"""
    build_tempest_instance(n_wells; seed) -> NamedTuple

The combinatorial-media problem with exactly `n_wells` filled wells: `ceil(n_wells / 384)` WP384 plates, the first
`n_wells` wells (in plate order) carry 80 uL of water plus a unique dose of each of 20 reagents; the remaining wells of the
last plate stay empty. Sources are 20 reagent bottles and one water bottle (as in combinatorial_media_scaling).
"""
function build_tempest_instance(n_wells::Int; seed::Int=48207531)
    rng = Random.MersenneTwister(seed)
    reagents = [string_to_component("R$i", Solid) for i in 1:N_REAGENTS]
    water = string_to_component("water", Liquid)
    reagent_stocks = [100u"g" * r + 100u"mL" * water for r in reagents]
    sources = Labware[]
    for r in eachindex(reagents)
        bottle = build_location(location_kinds[:Bottle1L], "tm$(n_wells)_R$r")
        children(bottle)[1].stock = 900u"mL" * reagent_stocks[r]
        push!(sources, bottle)
    end
    wb = build_location(location_kinds[:Bottle1L], "tm$(n_wells)_water")
    children(wb)[1].stock = 900u"mL" * water
    push!(sources, wb)

    n_plates = cld(n_wells, 384)
    targets = Labware[]
    remaining = n_wells
    for p in 1:n_plates
        plt = build_location(location_kinds[:WP384], "tm$(n_wells)_plate$p")
        for well in Iterators.take(vec(children(plt)), min(384, remaining))
            doses = [(REAGENT_DOSE_RANGE[1] + rand(rng) * (REAGENT_DOSE_RANGE[2] - REAGENT_DOSE_RANGE[1])) for _ in 1:N_REAGENTS]
            well.stock = (WELL_VOLUME - sum(doses)) * water
            for r in eachindex(reagents)
                well.stock += doses[r] * reagent_stocks[r]
            end
        end
        remaining -= min(384, remaining)
        push!(targets, plt)
    end
    return (name="tm$n_wells", family=:tempest, size=n_wells, n_targets=n_wells, sources=sources, targets=targets,
            configs=[configurations["tempest"]], config_labels=["tempest"],
            note="$n_wells wells in $n_plates WP384 plate(s), 20 reagents + water from 1 L bottles")
end

## Large vessels (Nimbus)

"""
    build_large_vessel_instance(n_targets; volume=2000.0) -> NamedTuple

Plan 6's `nimbus_conical_instance` with `n_targets` Conical50 targets instead of four. Target `i` receives
`m_i * volume` uL of A and `m_i * volume / 2` uL of B, `m_i` cycling through TARGET_MULTIPLIERS (0.5, 1, 1.5, 2). At
`volume = 2000` every A volume is at least 1000 uL, above the compiler limit of 979.94 uL, and B volumes run from 500 to 1000 uL.
The reagent sources are as many 50 mL conicals as the total volume needs (at 90 percent fill), so the scheduler also chooses among
interchangeable sources.
"""
function build_large_vessel_instance(n_targets::Int; volume::Real=2000.0)
    tag = "lv$n_targets"
    mult = [TARGET_MULTIPLIERS[mod1(i, length(TARGET_MULTIPLIERS))] for i in 1:n_targets]
    total_a = sum(mult) * volume                      # uL
    total_b = total_a / 2
    cap = 45_000.0                                    # uL used per source conical (90 percent of 50 mL)
    n_a = max(2, ceil(Int, total_a / cap))
    n_b = max(1, ceil(Int, total_b / cap))
    sources = Labware[]
    for i in 1:n_a
        push!(sources, conical50("$(tag)_srcA$i", 50u"mL" * REAGENT_A))
    end
    for i in 1:n_b
        push!(sources, conical50("$(tag)_srcB$i", 50u"mL" * REAGENT_B))
    end
    targets = Labware[conical50("$(tag)_tgt$i", (m * volume) * u"µL" * REAGENT_A + (m * volume / 2) * u"µL" * REAGENT_B)
                      for (i, m) in enumerate(mult)]
    return (name=tag, family=:large_vessel, size=n_targets, n_targets=n_targets, sources=sources, targets=targets,
            configs=[configurations["nimbus"]], config_labels=["nimbus"],
            note="$n_targets Conical50 targets, A volumes [0.5,1,1.5,2]*$(round(Int, volume)) uL cycling, B half; $(n_a) A and $(n_b) B source conicals")
end

tempest_sizes() = [96, 384, 1000, 4000]
large_vessel_sizes() = [8, 50, 200]
