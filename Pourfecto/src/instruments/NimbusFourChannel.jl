"""
    NimbusFourChannel <: InstrumentModel

The Hamilton Nimbus running in its 4-channel mode: 4 independent pistons arranged along a fixed
vertical (row) axis, in a fixed, unchangeable physical order (channel 1 always "above" channel 2,
above channel 3, above channel 4). Each channel's row position is independently adjustable subject
to that ordering and a minimum mechanical spacing; all 4 channels share one gantry column position
per physical move; an inactive channel still holds a placeholder row position that respects
ordering/spacing.

This is deliberately a separate `InstrumentModel`/`Configuration` from [`Nimbus`](@ref) (the
existing single-channel mode), not a variant of it -- the two modes have very different labware
access properties. For scheduling purposes (the MILP in `pourfecto_algorithms/algorithms.jl`), this
instrument's `Head`/`Mask` is intentionally indistinguishable from single-channel Nimbus's: channel
assignment and parallelism are a compile-time secondary optimization (see
`compiler/nimbus_four_channel.jl`), not something the solver decides.
"""
abstract type NimbusFourChannel <: InstrumentModel end

# Headroom batch_design_four_channel keeps free of every channel load at its default settings; see effective_capacity.
compiler_reserve(::Type{NimbusFourChannel}) = NIMBUS_ASPIRATE_BUFFER + NIMBUS_DEAD_VOLUME_BUFFER + nimbus_rounding_margin()

# The deck is the same physical Nimbus deck as single-channel mode, built from the lab data like every deck.
const nimbus_4ch_deep_well_kinds = Set([:DeepWP96,:WP96,:DeepReservoir,:DeepWellColumn,:DeepWellRow])
const nimbus_4ch_admissible_kinds = union(Set([:Conical15,:Conical50]), nimbus_4ch_deep_well_kinds)

## Masks -- deliberately identical in shape/coverage to single-channel Nimbus's, per the instrument's
## own docstring above: channel parallelism is a compile-time concern, invisible to the MILP.
const nimbus_4ch_mask_rules = [
    MaskRule(nimbus_4ch_admissible_kinds, :aspirate, :sliding_window, (;)),
    MaskRule(nimbus_4ch_admissible_kinds, :dispense, :sliding_window, (;)),
]
Mask(h::Head{NimbusFourChannel},l::Labware) = build_mask_from_rules(h,l,nimbus_4ch_mask_rules)
mask_rules(::Type{NimbusFourChannel}) = nimbus_4ch_mask_rules

"""
    four_channel_row_spacing(kind_name::Symbol) -> Int

Minimum well-row spacing (in well-grid units) required between two active channels on the
4-channel Nimbus head, for a labware of kind `kind_name`. The 4-channel head's physical pitch is
double that of an 8-channel head, so wherever the existing 8-channel-pitch instruments
(`EightChannel`/`Cobra`/`PlateMaster`) use a given `v_spacing` for a labware kind (`v_spacing=1`
for `:WP96`-family kinds, `v_spacing=2` for `:WP384`, see `EightChannel.jl`'s
`eight_channel_mask_rules`), this instrument's minimum row spacing for that same kind is **2x**
that value -- confirmed directly against a real compiled protocol (see
`Pourfecto/src/instruments/templates/esthetically_sticking_multichannel_rounding.csv`): it
dispenses into rows A,C,E,G (stride 2) on a 96-well-format plate, then a second full pass into
B,D,F,H.

This is an explicit per-kind lookup (mirroring how `MaskRule` kwargs already hand-set `v_spacing`
per kind, e.g. `eight_channel_mask_rules`), not a formula derived from labware grid dimensions --
that derivation breaks down for non-well-plate labware (e.g. a 2-row tube rack, where physical tube
spacing is already coarser than any well-plate row pitch). The values below are the real hardware
constraint as described during design and should be validated against the physical instrument
before relying on them for a real protocol; kinds not listed default to `2` (the 96-well-pitch
baseline).
"""
function four_channel_row_spacing(kind_name::Symbol)
    kind_name === :WP384 && return 4
    return 2
end
four_channel_row_spacing(l::Labware) = four_channel_row_spacing(kindname(l))
