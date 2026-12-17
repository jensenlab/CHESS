# CHESSLibrary API Reference

`CHESSLibrary` is overwhelmingly *data* -- registered reagents, species, strains, location kinds,
instruments, and standard stock recipes, defined via `CHESSCore`'s registration macros (see
[Registering Lab Constants](@extref CHESSCore :doc:`manual/registering-lab-constants`)). The [Library Catalog](catalog.md) lists
every registered entry.

## Hand-written functions

```@docs
register_reagent!
register_species!
get_mw_density
get_molecular_formula
audit_pubchem
fetch_pubchem_records
CHESSLibrary.chemical_cache_path
```
