module CHESSCore

using
    Unitful, # unit tracking and conversion
    UnitfulParsableString, # parse string unit symbols as Unitful units
    AbstractTrees, # used for computing and storing movements
    UUIDs, # used for generating default labware names
    DataFrames, # DataFrame<->domain-object interop
    Dates, # Read's own recorded time
    Printf, # fixed-precision number formatting for stock displays
    StringDistances # used for computing chemical and organism hints
import SHA, TOML # content hashes; data-file registries
import PeriodicTable # atomic masses for elemental formulas; used qualified so its `elements` and `Element` names stay out of this module
import Base: +,-,*,/,convert, show ,sort , promote_rule,round , in, ==,empty!, hash, isapprox # all overloaded by this package
import AbstractTrees: children,parent,nodevalue
import DataFrames: rename! # extended for Location, so one `rename!` serves DataFrames and locations when both packages are loaded


include("./Units/JensenLabUnits.jl")

    using .JensenLabUnits
    Unitful.register(JensenLabUnits)

Unitful.promote_unit(::S,::T) where {S<:Unitful.VolumeUnits,T<:Unitful.VolumeUnits} = u"mL"
Unitful.promote_unit(::S,::T) where {S<:Unitful.MassUnits,T<:Unitful.MassUnits} = u"g"


const labmodules = Vector{Module}()

"""
    on_lab_registered(f)

Call `f(lab_module)` each time [`register_lab`](@ref) has loaded a lab module's library. A package that builds
objects from its own registries (as Pourfecto builds configurations) registers a function here from its
`__init__`, so that libraries loaded after the package are taken up too.
"""
const lab_registered_hooks = Function[]
on_lab_registered(f::Function) = (f in lab_registered_hooks || push!(lab_registered_hooks,f); nothing)

function _chemprops(m::Module)
    #A hidden symbol which will be automatically attached to any module defining chemicals, allowing CHESSCore.register() to merge in the units from that module
    chemprops_name = Symbol("#JLIMS_chemmprops")
    if isdefined(m,chemprops_name)
        getproperty(m,chemprops_name)
    else
        Core.eval(m,:(const $chemprops_name = Dict{Symbol,Tuple{Union{$(Unitful.MolarMass),Missing},Union{$(Unitful.Density),Missing}}}()))
    end
end

const chemprops = _chemprops(CHESSCore)


include("./exceptions.jl")
include("./user.jl")
include("./environments/Attributes.jl")
include("./environments/Reads.jl")


include("./registry/errors.jl")
include("./registry/source.jl")
include("./registry/registry.jl")
include("./registry/hash.jl")
include("./registry/reader.jl")
include("./registry/families.jl")
include("./registry/loader.jl")
include("./registry/check.jl")
include("./registry/materials.jl")
include("./registry/interfaces.jl")
include("./geometry/shapes.jl")
include("./geometry/slots.jl")
include("./geometry/fit.jl")
include("./locations/Location.jl")
include("./environments/Environment.jl")
include("./operations/capability.jl")
include("./locations/Lot.jl")
include("./locations/Labware.jl")
include("./stocks/StockComponent.jl")
include("./stocks/ElementalFormula.jl")
include("./stocks/Chemicals.jl")
include("./stocks/ReagentProducts.jl")
include("./stocks/Strains.jl")
include("./stocks/DNA.jl")
include("./stocks/Stocks.jl")
include("./stocks/StockDisplay.jl")
include("./stocks/AcidBase.jl")
include("./stocks/ChemistryData.jl")
include("./registry/collisions.jl")
include("./stocks/Recipes.jl")
include("./stocks/Composition.jl")
include("./locations/Well.jl")
include("./locations/LocationDisplay.jl")
include("./locations/plotting.jl")

include("./operations/movement.jl")
include("./operations/transfer.jl")
include("./operations/discard.jl")
include("./operations/attributes.jl")
include("./operations/reads.jl")
include("./operations/observe.jl")
include("./operations/mixing.jl")

include("./interop/stock_utils.jl")
include("./interop/dataframe_interface.jl")
include("./interop/location_interchange.jl")
include("./interop/registry_summary.jl")

include("./products/facets.jl")
include("./products/labware.jl")
include("./products/heads.jl")
include("./products/instruments.jl")
include("./products/compatibility.jl")
include("./products/families.jl")
include("./locations/placement.jl")
include("./locations/Occupancy.jl")
include("./locations/build_location.jl")
define_registry!(Material)
define_registry!(HoldingInterface)
define_registry!(SpeciesEntry)
define_registry!(ReagentEntry)
define_registry!(ReagentProductsEntry)
define_registry!(RecipeEntry)
define_registry!(Taxon)
define_registry!(Construct)
define_registry!(StrainEntry)
_register_builtin_species!()
define_registry!(HeadProduct)
define_registry!(LabwareProduct)
define_registry!(InstrumentProduct)
define_registry!(InstrumentConfiguration)
for (key,F) in (:optics => Optics,:thermal => Thermal,:gripping => Gripping,:sealing => Sealing)
    register_facet!(:labware,key,F)
end

export WellCapacityError, MixingError, LockedLocationError, AlreadyLocatedInError,PlacementError #exceptions
export FixedMembershipError, ChildNotFoundError, AmbiguousChildNameError, UncommittedLocationError
export JensenLabUnits # custom units
export Attribute, AttributeDict,set_attribute! ,attribute_unit, attribute_kind
export AttributeKind, attribute_kinds, Unknown, UnknownValue, isunknown
export Read, ReadKind, read_kinds, @read, @read_str, read_kind, read_unit, read_time, read_strain, reads, record_read!
export observe!, set_component
export is_quantitative, is_qualitative
export @loc_str, product, lookup_product
export StockComponent # common dispatch/gathering ancestor for Reagent and Strain
export Reagent,Solid,Liquid,Gas # physical-form types
export AbstractSolid,DNA,dna_sequence,dna_length,topology,strandedness
export Species,H⁺,OH⁻ # chemical-identity types
export ReagentProduct, reagent_products, add_reagent_product!, @reagent_product # where a reagent is obtained
export charge, Dissolution, dissolution, set_dissolution!, dissolutions, by_mass
export Strain, StrainEntry, Taxon, Construct, Marker, Property, Alias, marker_kinds # organism types
export Stock,Empty, Mixture, Solution, Culture, @stock, @stock_str, stock_recipes # Stock types
export Location, GenericLocation, Labware, Well #location types
export Lot, lot, untraced_lot, is_untraced # where a received piece of labware came from
export is_capable, actuatable_attributes, performable_operations, readable_types
export add_species!, add_reagent!, add_product!
export @define_chemistry, SpeciesEntry, ReagentEntry, ReagentProductsEntry, register_acid_base_systems! # data-file species and reagents
export RecipeEntry, RecipeIngredient, FinalVolume, TemplateStep, recipe_stock, recipe_amounts, recipe_problems, recipe_volume # data-file recipes
export @species, @reagent, @attribute, @spc_str, @rgt_str, @org_str, @attr_str # macros for constants
export is_committed, build_location, location_type_name, location_from_type_name, plate_namer, slot, placement, slots, configuration
# chemicals/reagents
export molecular_weight, density, pubchemid , speciesparse, reagentparse, symbol
# Organisms
export orgparse, find_strain, find_construct, strain_value, strain_entry, check_organism_registries
export taxon, aliases, parent_strain, lineage, genotype, constructs, markers, property, property_kinds, selection, agent_species
# Stocks
export solids, liquids, reagents, organisms, volume_estimate, quantity, reagent_display
export total_concentration, pH, net_hydrogen_ion_concentration, atoms
export Composition, composition, mass, molar_amount, volume
# acid/base equilibrium
export AcidBaseSystem, set_acid_base_system!, acid_base_system, acid_base_systems
export AnalyticalSpecies, OpenSystemSpecies, AbstractAnalyticalSpecies, SpeciationResult, speciation, activity_coefficient, Kw, adjust_pH
export ion_parameters, set_ion_parameters!
export set_default_water_correction!, default_water_correction
# locations
export location_id, name, is_locked, unlock!,lock!,toggle_lock!, ancestors, get_all_within, environment,attributes , is_active, activate!, deactivate!, toggle_activity!, rename!
export occupancy, children, children_named
# `parent` is deliberately not exported here -- Base.parent (extended for Location in Location.jl)
# is already visible everywhere by default; exporting it too collides with Base's own unrelated
# `parent` generic (see the comment above Base.parent(x::Location) in Location.jl).
export can_move_into, move_into!, remove_from_parent!
#labware
export shape, vendor, catalog, wells, stocks, add_stock!, well_grid, labware_scene
#wells
export wellcapacity, stock, is_sterile, sterilize!,transfer!, discard!, drain!,deposit!,withdraw!
# dataframe interop
export df_to_stock, stock_to_df, df_to_labware, labware_to_df
# location <-> dict interop (JSON-safe, for tools outside CHESS)
export location_to_dict, dict_to_location, stock_to_dict, dict_to_stock
export lot_to_dict, dict_to_lot, attribute_to_dict, dict_to_attribute, read_to_dict, dict_to_read
export string_to_component, component_to_string, reagent_df, component_df, all_reagents, all_components, concentration
export vc_to_stock, stock_to_vc, q_to_stock, stock_to_q
export registry_summary
# data-file registries
export RegistryEntry, Registry, define_registry!, register!, registry, lookup_entry, has_entry, registered_name, in_library, library_depends_on, entries, content_hash, entry_identity
export RegistryLoadError, DuplicateEntryError, UnknownEntryError, AmbiguousEntryError
export Source, DocumentSource, MeasuredSource, EstimateSource
export entry_origins, entry_warnings, check_library, collision_report, loaded_libraries, LoadedLibrary
public library_schema_version
export load_entry, load_directory, load_library, load_registered_libraries, @library_data, register_family!, family_names
export Material, PropertyOverride, material_property, property_source, max_temperature, min_temperature, short_wavelength_cutoff
export HoldingInterface, Predicate, register_predicate!, check_interface, require_interfaces
# helpers for entry types defined in other packages; reached as CHESSCore.name
public species_value, reagent_value, reagent_chemistry, define_species, define_reagent!, ReagentComposition, AcidBaseSpec
public registry_name, parse_entry, identity_fields, validate, registry_directory, Fields, Group
public read_string, read_quantity, read_table, read_group, read_source, read_reference, fail, parse_quantity
public read_tables, read_integer, read_bool, read_strings
# geometry and fit; generic names (Box, Stack, fit, grid, ...) are reached as CHESSCore.name rather than exported
public Shape, Box, RoundedBox, Cylinder, Frustum, Composite, BoundingBox, bounding_box, dimensions, shape_height
public Footprint, Rect, Disc, footprint, read_shape, parse_shape
public SlotForm, Single, CellGrid, Stack, Slot, cell_centre, slot_centre, validate_slots, row_letters, grid, ring, pile, cell_grid, read_slots
# product entries, facets and instruments; Head, Facet and the facet helpers are reached as CHESSCore.name
export LabwareProduct, HeadProduct, InstrumentProduct, InstrumentConfiguration, Installation
export Optics, Thermal, Gripping, Sealing, WellSpec, PartMaterial
export register_facet!, compatibility_matrix, print_compatibility, physical, product_material, product_property, product_property_source
public Head, Facet, RawFacet, unclaimed_facets, parse_facet, read_choice, facet, facet_source, facet_keys, heads, CompatibilityMatrix, CompatibilityRow
public Occupant, Placement, Fit, holds, clears, cells_covered, pitch_matches, fit, without_geometry_warnings, stack_in, stack_out, cell_count
end # module CHESSCore
