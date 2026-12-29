# Starter ReadKind registry, covering the measurements the BioTek plate-reader instruments already
# defined in locations/instruments.jl can produce. Wiring these onto individual instruments'
# readable_types is separate, later work.

const Absorbance = add_read_kind!(:Absorbance; unit=u"OD") # BioTek plate readers (Epoch2/Cytation5/Cytation10/SynergyH1)
const Fluorescence = add_read_kind!(:Fluorescence; unit=u"RFU") # same plate readers
const pH = add_read_kind!(:pH) # pH meter (dimensionless)

# Viability and counts. A viability result is an ordinary read that names the strain it measures (see
# `read_strain`); each method is its own kind with its own unit. A colony count gives viable cells per volume, not
# a fraction. Total and viable counts, when a method gives them, are further reads at the same time.
const TrypanBlueViability = add_read_kind!(:TrypanBlueViability; unit=u"percent") # percent of cells that excluded trypan blue
const LiveDeadViability = add_read_kind!(:LiveDeadViability; unit=u"percent") # percent of cells that stained live
const ColonyCount = add_read_kind!(:ColonyCount; unit=u"mL^-1") # colony-forming units per mL of the plated sample
const CellConcentration = add_read_kind!(:CellConcentration; unit=u"mL^-1") # cells per mL
const ViableCellConcentration = add_read_kind!(:ViableCellConcentration; unit=u"mL^-1") # viable cells per mL
