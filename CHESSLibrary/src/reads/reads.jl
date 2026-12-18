# Starter ReadKind registry, covering the measurements the BioTek plate-reader instruments already
# defined in locations/instruments.jl can produce. Wiring these onto individual instruments'
# readable_types is separate, later work.

@read Absorbance u"OD" # BioTek plate readers (Epoch2/Cytation5/Cytation10/SynergyH1)
@read Fluorescence u"RFU" # same plate readers
@read pH # pH meter (dimensionless)

# Viability and counts. A viability result is an ordinary read that names the strain it measures (see
# `read_strain`); each method is its own kind with its own unit. A colony count gives viable cells per volume, not
# a fraction. Total and viable counts, when a method gives them, are further reads at the same time.
@read TrypanBlueViability u"percent" # percent of cells that excluded trypan blue
@read LiveDeadViability u"percent" # percent of cells that stained live
@read ColonyCount u"mL^-1" # colony-forming units per mL of the plated sample
@read CellConcentration u"mL^-1" # cells per mL
@read ViableCellConcentration u"mL^-1" # viable cells per mL
