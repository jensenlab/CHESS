"""
    _register_water_correction!()

Register dissolved atmospheric CO2 as the default `pH(...;water_correction=true)` correction (see
`CHESSCore.OpenSystemSpecies`/`set_default_water_correction!` -- an open-system boundary condition, fixed
[CO2(aq)] rather than a fixed total dose, so it correctly absorbs more into HCO3-/CO3(2-) as pH rises, unlike a
naive fixed-mole-dose approach). Free [CO2(aq)] concentration calibrated against an empirical measurement (2026):
a 20 g/L NaCl solution (NaCl itself has no acid/base chemistry of its own, so this measurement isolates the
water's own background acidity, with enough ionic strength for a stable probe reading) read pH 5.93. Solved
(via bisection on the free concentration, matching pH under this exact open-system model,
ionic_strength_correction on) for the value reproducing that exactly: 1.7005985e-6 mol/L. Recalibrated (was
1.639648e-6) after the Truesdell-Jones ion-parameter upgrade (the `[ion_parameters]` of the species files) gave Na+/Cl- their
own real activity coefficients instead of sharing Davies' one-per-charge value -- re-verify numerically after any
change to the activity model, rather than assume a stale constant still reproduces the same measurement.
Called from `__init__` after the acid/base systems are registered; it uses the carbonic acid system of
`sodium_bicarbonate`.
"""
function _register_water_correction!()
    carbonic_acid_system = CHESSCore.acid_base_system(sodium_bicarbonate)
    CHESSCore.set_default_water_correction!(CHESSCore.OpenSystemSpecies(carbonic_acid_system,1.7005985e-6u"mol/L"))
    return nothing
end
