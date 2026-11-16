# Instances for the shot-count cost benchmark (see README.md). Every instance asks for liquid
# volumes larger than one pipette/channel can dispense in a single shot, so the compiler (or a
# person) has to repeat shots that the scheduler counts as one operation.
#
# Each builder returns a NamedTuple:
#   (name, family, sources, targets, configs, config_labels, volume, note)
# `volume` is the sweep parameter (uL) that sets the per-target volumes.

using Pourfecto, CHESSCore, Unitful

const REAGENT_A = string_to_component("dyeA", Liquid)
const REAGENT_B = string_to_component("dyeB", Liquid)

# Spread of per-target volumes around the sweep value, so one instance mixes several shot counts.
const TARGET_MULTIPLIERS = [0.5, 1.0, 1.5, 2.0]

conical50(name::AbstractString, stock) = (lw = build_location(location_kinds[:Conical50], name); deposit!(children(lw)[1], stock); lw)

"""
    reagent_sources(tag) -> Vector{Labware}

Two 50 mL conicals, one holding reagent A and one reagent B (50 mL each, enough that overdraft never
binds). `tag` keeps labware names unique.
"""
reagent_sources(tag::AbstractString) = Labware[
    conical50("$(tag)_srcA", 50u"mL" * REAGENT_A),
    conical50("$(tag)_srcB", 50u"mL" * REAGENT_B),
]

"""
    conical_targets(tag, volume) -> Vector{Labware}

Four 50 mL conicals; target `i` receives `m_i * volume` uL of A and `m_i * volume / 2` uL of B with
`m_i` from `TARGET_MULTIPLIERS`.
"""
function conical_targets(tag::AbstractString, volume::Real)
    return Labware[conical50("$(tag)_tgt$i", (m * volume) * u"µL" * REAGENT_A + (m * volume / 2) * u"µL" * REAGENT_B)
                   for (i, m) in enumerate(TARGET_MULTIPLIERS)]
end

"""
    nimbus_conical_instance(volume) -> NamedTuple

Nimbus (1000 uL channel, multi-repeater). Two reagent conicals, four conical targets, A volumes
`[0.5, 1, 1.5, 2] * volume` and B volumes half of that. At `volume = 2000` the largest target needs
4000 uL of A in one go.
"""
function nimbus_conical_instance(volume::Real)
    tag = "nc$(round(Int, volume))"
    return (name=tag, family=:nimbus_conical, sources=reagent_sources(tag), targets=conical_targets(tag, volume),
            configs=[configurations["nimbus"]], config_labels=["nimbus"], volume=volume,
            note="4 conical targets, per-target volumes [0.5,1,1.5,2]*volume (A) and half of that (B)")
end

"""
    nimbus_plate_instance(volume; n_wells=24) -> NamedTuple

Nimbus onto one 96-well deep-well plate: `n_wells` wells (first wells in column-major order) each
receive `volume` uL of reagent A. The source is two conicals of A, so the scheduler chooses which
source feeds which well; this stresses the many-dispenses-per-aspirate side. Well capacity is 2000 uL,
so `volume <= 2000`.
"""
function nimbus_plate_instance(volume::Real; n_wells::Int=24)
    volume <= 2000 || throw(ArgumentError("a DeepWP96 well holds 2000 uL"))
    tag = "np$(round(Int, volume))"
    sources = Labware[conical50("$(tag)_srcA1", 50u"mL" * REAGENT_A), conical50("$(tag)_srcA2", 50u"mL" * REAGENT_A)]
    plate = build_location(location_kinds[:DeepWP96], "$(tag)_plate")
    for w in vec(children(plate))[1:n_wells]
        w.stock = volume * u"µL" * REAGENT_A
    end
    return (name=tag, family=:nimbus_plate, sources=sources, targets=Labware[plate],
            configs=[configurations["nimbus"]], config_labels=["nimbus"], volume=volume,
            note="$n_wells wells of a DeepWP96, one reagent from two interchangeable conicals")
end

# The registered "p200"/"p20"/"p2" configurations all carry the p1000 head (see SingleChannel.jl), so the
# small pipette is built here from the real 200 uL head.
const BENCH_P200 = Pourfecto.Configuration{Pourfecto.SingleChannel}(Pourfecto.head_p200, Pourfecto.single_channel_deck, Pourfecto.single_channel_settings)

"""
    manual_instance(volume; enforce_minimum_shot) -> NamedTuple

Manual pipettes: a p1000 (200-1000 uL, max shot 1000) and a p200 (20-200 uL, max shot 200) as two
configurations, same conical layout as `nimbus_conical_instance`. The scheduler may use either.
"""
function manual_instance(volume::Real)
    tag = "mn$(round(Int, volume))"
    return (name=tag, family=:manual, sources=reagent_sources(tag), targets=conical_targets(tag, volume),
            configs=[configurations["p1000"], BENCH_P200], config_labels=["p1000", "p200"], volume=volume,
            note="p1000 + p200 pipettes, same layout as nimbus_conical")
end

nimbus_conical_volumes() = [600.0, 1000.0, 1500.0, 2000.0, 3000.0]
nimbus_plate_volumes() = [900.0, 1500.0, 2000.0]
manual_volumes() = [150.0, 400.0, 800.0, 1500.0]

function all_instances()
    insts = NamedTuple[]
    append!(insts, nimbus_conical_instance.(nimbus_conical_volumes()))
    append!(insts, nimbus_plate_instance.(nimbus_plate_volumes()))
    append!(insts, manual_instance.(manual_volumes()))
    return insts
end
