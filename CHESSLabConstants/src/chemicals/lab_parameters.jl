"""
    _register_ion_parameters!()

Register Truesdell-Jones (extended Debye-Hückel) ion-size (`å`, Ångströms) and empirical `b`
parameters for this lab's well-characterized inorganic ions -- see `CHESSCore.set_ion_parameters!`.
Values fetched directly from the raw `wateq4f.dat` PHREEQC thermodynamic database
(https://raw.githubusercontent.com/usgs-coupled/phreeqc3/master/database/wateq4f.dat, `-gamma å b`
lines in the `SOLUTION_SPECIES` block for each ion's own reaction), not estimated or guessed. The
species a reaction defines is the first one on its right-hand side (e.g. `H+ + PO4-3 = HPO4-2`
defines `HPO4-2`). Where `wateq4f.dat` and `phreeqc.dat` disagree (`PO4³⁻`: 5.0 vs 4.0 Å; `Zn²⁺`: 6.0
vs 5.0 Å) the `wateq4f.dat` value is used, for consistency with the rest of this set. The one value
not taken from `wateq4f.dat` is `NH4⁺`, which has no `-gamma` line there; it comes from `phreeqc.dat`
(the `NO3- + 10 H+ + 8 e- = NH4+ + 3 H2O` reaction, also `2.5 0` in `minteq.v4.dat`). Any ion not
registered here (every organic species, plus e.g. `Co²⁺`, `Ni²⁺`, which have no free-ion entry in
these databases) falls back to Davies (see `CHESSCore.activity_coefficient`'s docstring for that
limitation) rather than an invented value.
Wrapped in a function called from `__init__`: state written into CHESSCore's globals while this package
precompiles is not saved.
"""
function _register_ion_parameters!()
    CHESSCore.set_ion_parameters!(Na⁺,4.0,0.075)
    CHESSCore.set_ion_parameters!(K⁺,3.5,0.015)
    CHESSCore.set_ion_parameters!(Ca²⁺,5.0,0.165)
    CHESSCore.set_ion_parameters!(Mg²⁺,5.5,0.2)
    CHESSCore.set_ion_parameters!(Fe²⁺,6.0,0.0)
    CHESSCore.set_ion_parameters!(Fe³⁺,9.0,0.0)
    CHESSCore.set_ion_parameters!(Cl⁻,3.5,0.015)
    CHESSCore.set_ion_parameters!(NO3⁻,3.0,0.0)
    CHESSCore.set_ion_parameters!(SO4²⁻,5.0,-0.04)
    CHESSCore.set_ion_parameters!(CO3²⁻,5.4,0.0)
    CHESSCore.set_ion_parameters!(HCO3⁻,5.4,0.0)
    CHESSCore.set_ion_parameters!(PO4³⁻,5.0,0.0)    # wateq4f.dat (phreeqc.dat: 4.0 0)
    CHESSCore.set_ion_parameters!(HPO4²⁻,5.0,0.0)
    CHESSCore.set_ion_parameters!(H2PO4⁻,5.4,0.0)
    CHESSCore.set_ion_parameters!(HSO4⁻,4.5,0.0)    # wateq4f.dat only
    CHESSCore.set_ion_parameters!(F⁻,3.5,0.0)
    CHESSCore.set_ion_parameters!(Al³⁺,9.0,0.0)
    CHESSCore.set_ion_parameters!(Mn²⁺,6.0,0.0)
    CHESSCore.set_ion_parameters!(Cu²⁺,6.0,0.0)
    CHESSCore.set_ion_parameters!(Zn²⁺,6.0,0.0)    # wateq4f.dat (phreeqc.dat: 5.0 0)
    CHESSCore.set_ion_parameters!(NH4⁺,2.5,0.0)    # phreeqc.dat / minteq.v4.dat; no wateq4f.dat line
    return nothing
end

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
1.639648e-6) after the Truesdell-Jones ion-parameter upgrade (see `_register_ion_parameters!`) gave Na+/Cl- their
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
