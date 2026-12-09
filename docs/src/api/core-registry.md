# Registry & Library Loading

```@meta
CurrentModule = CHESSCore
```

The registry holds the products, materials, interfaces and other entries that library data files define. The
loader reads a library directory, resolves the references between entries and registers them. See
[Registering Lab Constants](../manual/registering-lab-constants.md) for how a library is structured.

```@docs
CHESSCore.WellSpec
CHESSCore.register_facet!
CHESSCore.Thermal
CHESSCore.is_capable
CHESSCore.property_source
CHESSCore.load_entry
CHESSCore.PartMaterial
CHESSCore.register_predicate!
CHESSCore.HoldingInterface
CHESSCore.ReagentEntry
CHESSCore.PropertyOverride
CHESSCore.Optics
CHESSCore.lookup_entry
CHESSCore.material_property
CHESSCore.DuplicateEntryError
CHESSCore.register!
CHESSCore.Gripping
CHESSCore.performable_operations
CHESSCore.MeasuredSource
CHESSCore.product_property_source
CHESSCore.HeadProduct
CHESSCore.ReagentProductsEntry
CHESSCore.Registry
CHESSCore.loaded_libraries
CHESSCore.volume
CHESSCore.entries
CHESSCore.require_interfaces
CHESSCore.product_material
CHESSCore.LabwareProduct
CHESSCore.product_property
CHESSCore.readable_types
CHESSCore.Source
CHESSCore.content_hash
CHESSCore.EstimateSource
CHESSCore.actuatable_attributes
CHESSCore.entry_identity
CHESSCore.max_temperature
CHESSCore.LoadedLibrary
CHESSCore.register_acid_base_systems!
CHESSCore.RegistryLoadError
CHESSCore.Installation
CHESSCore.@define_chemistry
CHESSCore.DocumentSource
CHESSCore.UnknownEntryError
CHESSCore.Sealing
CHESSCore.register_family!
CHESSCore.compatibility_matrix
CHESSCore.family_names
CHESSCore.check_interface
CHESSCore.occupancy
CHESSCore.load_registered_libraries
CHESSCore.physical
CHESSCore.Material
CHESSCore.registry
CHESSCore.load_library
CHESSCore.@library_data
CHESSCore.load_directory
CHESSCore.Predicate
CHESSCore.define_registry!
CHESSCore.entry_origins
CHESSCore.SpeciesEntry
CHESSCore.RegistryEntry
CHESSCore.print_compatibility
CHESSCore.InstrumentProduct
CHESSCore.InstrumentConfiguration
```

## Placement, heads and facets

```@docs
CHESSCore.fit
CHESSCore.Placement
CHESSCore.CellGrid
CHESSCore.Stack
CHESSCore.Box
CHESSCore.heads
CHESSCore.facet
CHESSCore.RawFacet
CHESSCore.ReagentComposition
CHESSCore.reagent_value
CHESSCore.species_value
CHESSCore.Shape
CHESSCore.Composite
CHESSCore.Facet
CHESSCore.identity_fields
CHESSCore.registry_directory
CHESSCore.holds
CHESSCore.clears
CHESSCore.pitch_matches
CHESSCore.Fit
CHESSCore.define_reagent!
CHESSCore.RoundedBox
CHESSCore.Cylinder
CHESSCore.Frustum
CHESSCore.bounding_box
CHESSCore.BoundingBox
CHESSCore.dimensions
```
