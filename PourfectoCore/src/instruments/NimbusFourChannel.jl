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

# The labware is the same as for single-channel mode, the entries of the `NimbusFourChannel` model in `labware_entries`: channel
# parallelism is a compile-time concern, invisible to the MILP.

"""
    NIMBUS_FOUR_CHANNEL_PITCH

The smallest distance between two active channels of the 4-channel Nimbus head, 18 mm: double the 9 mm pitch of an
8-channel head, confirmed against a real compiled protocol (see
`PourfectoCore/src/instruments/templates/esthetically_sticking_multichannel_rounding.csv`), which dispenses into rows A,C,E,G
(stride 2) of a 96-well plate and then makes a second full pass into B,D,F,H.
"""
const NIMBUS_FOUR_CHANNEL_PITCH = 18.0

"""
    four_channel_row_spacing(kind_name::Symbol) -> Int
    four_channel_row_spacing(l::Labware) -> Int

Minimum well-row spacing (in well-grid units) required between two active channels on the 4-channel Nimbus head,
for a labware of kind `kind_name`: [`NIMBUS_FOUR_CHANNEL_PITCH`](@ref) divided by the row pitch of the wells of the
labware, rounded up (2 for the 9 mm rows of a 96-well plate, 4 for the 4.5 mm rows of a 384-well plate). A labware
with no recorded row pitch, such as a tube rack or a name that is not a product, gets `2`, the 96-well-pitch baseline.
The physical values should be validated against the instrument before relying on them for a real protocol.
"""
function four_channel_row_spacing(kind_name::Symbol)
    product = try
        CHESSCore.lookup_product(String(kind_name))
    catch e
        e isa CHESSCore.UnknownEntryError || rethrow()
        return 2
    end
    product isa CHESSCore.LabwareProduct || return 2
    row_pitch = well_pitch(product)[1]
    ismissing(row_pitch) ? 2 : max(1,ceil(Int,NIMBUS_FOUR_CHANNEL_PITCH/row_pitch - 1e-6))
end
four_channel_row_spacing(l::Labware) = four_channel_row_spacing(kindname(l))
