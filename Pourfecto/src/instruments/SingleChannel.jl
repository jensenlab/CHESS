abstract type SingleChannel <: InstrumentModel end


# Masks

# Deliberately no kind-based admissibility gate: SingleChannel is a manual pipette, and a human can
# physically pipette from/into any open labware. This matches the deck of the lab data, an
# unconstrained benchtop position (no kind set at all) -- both are consistently unconstrained.
# The :all sentinel (see MaskRule) expresses this the same declarative way every other instrument
# expresses its (narrower) admissibility, so it's covered by the same generic Mask-coverage test too.
const single_channel_mask_rules = [
    MaskRule(:all, :aspirate, :sliding_window, (;)),
    MaskRule(:all, :dispense, :sliding_window, (;)),
]
Mask(h::Head{SingleChannel},l::Labware) = build_mask_from_rules(h,l,single_channel_mask_rules)
mask_rules(::Type{SingleChannel}) = single_channel_mask_rules







