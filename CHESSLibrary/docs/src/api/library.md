# CHESSLibrary API Reference

`CHESSLibrary` is mostly data: species, reagents, organism taxa, labware, instruments, heads, and stock
recipes, defined as data files (see
[Registering Lab Constants](@extref CHESSCore :doc:`manual/registering-lab-constants`)). The
[Library Catalog](catalog.md) lists every registered entry.

## Hand-written functions

These functions help write and check the data files. `register_reagent!` and `register_species!` return the
text of a data file, to be saved in the library. They register nothing and write no file.

```@docs
register_reagent!
register_species!
get_mw_density
get_molecular_formula
audit_pubchem
fetch_pubchem_records
CHESSLibrary.chemical_cache_path
```
