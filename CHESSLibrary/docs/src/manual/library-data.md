# Library Data Files

Lab constants are defined as data files, one TOML file per entry, in the `library/` directory of a Julia
package. `CHESSLibrary` is the public library, and its species, reagents, stock recipes, taxa, labware and
instruments are all data files. Attributes and reads are the exception: a library defines them in its source with
[`add_attribute_kind!`](@ref) and [`add_read_kind!`](@ref). The same kinds of constant can be defined in Julia code
for scripts and tests, as [Registering Lab Constants](@extref CHESSCore :doc:`manual/registering-lab-constants`)
describes.

| Constant | In a library | In a script or test | Recalled with |
|---|---|---|---|
| Species | `library/species/` | [`add_species!`](@ref) | `spc"..."` |
| Reagent | `library/reagents/` | [`add_reagent!`](@ref) | `rgt"..."` |
| Stock recipe | `library/recipes/` | [`add_stock!`](@ref) | `stock"..."` |
| Organism | `library/taxa/`, `library/strains/`, `library/constructs/` | data files only | `org"..."` |
| Labware and instruments | product files (see [Locations](@extref CHESSCore :doc:`manual/core-concepts`)) | data files only | `loc"..."` |
| Attribute, read | [`add_attribute_kind!`](@ref), [`add_read_kind!`](@ref) in the package source | the same functions | `attr"..."`, `read"..."` |

DNA needs no entry in a library (see [DNA](@extref CHESSCore :doc:`manual/reagents-species`)).

A library package exists for definitions that a lab shares and reuses: each lab member and script loads the same
entries, a change is made once and kept in version control, and several libraries can be loaded together. The
authoring tools of [CHESSAuthoring](@extref CHESSAuthoring :doc:`index`) write, correct, and check a library's data
files, and [Generating data files](#Generating-data-files) describes the helpers that draft them from PubChem.

## Libraries

A library is a Julia package that holds mostly data files. A lab keeps its own data in a package that depends on
`CHESSLibrary`, so that loading the lab package loads both. `@library_data` declares the product and organism
directories, and `@define_chemistry` defines a constant for every species, reagent and recipe file:

```julia
module MyLabLibrary
using CHESSCore, CHESSLibrary
CHESSCore.@library_data "../library"
CHESSCore.@define_chemistry "../library"
function __init__()
    CHESSCore.register_lab(MyLabLibrary)
    CHESSCore.register_acid_base_systems!(MyLabLibrary)
end
end
```

An entry may refer to any entry of its own library or of a library it depends on. A reagent can be composed of
species from another library. References are resolved across the whole library, so file names do not matter. A
missing reference or a cycle of references is an error that names the file. `entry_origins` returns the
libraries that define an entry, and `loaded_libraries` lists the loaded libraries with their versions and content
hashes.

The `Project.toml` of a library states the version of its data format as `library_schema = 1`. A CHESS that
reads an older format refuses to load it.

[`check_library`](@ref) validates a loaded library before a release. It checks that the library refers only to
itself and to its declared dependencies, and that no name of an earlier release has been removed or used again.

## Reagent and species data files

The species and reagents of `CHESSLibrary` are data files, one TOML file per entry, in
`CHESSLibrary/library/species/` and `CHESSLibrary/library/reagents/`. The file name is the label the
constant is bound to, so `reagents/boric_acid.toml` defines `CHESSLibrary.boric_acid`. A species file gives a
`display_name`, a `charge`, one of `formula`, `molar_mass` or `opaque = true`, and optionally a `pubchemid` and an
`[ion_parameters]` group with the ion size `a` in Ångströms, the parameter `b` and their source. A
reagent file gives a `display_name`, a `phase` (`solid`, `liquid` or `gas`), an optional `density`, and these groups:

- `[composition]` gives one of `formula`, `molar_mass`, `opaque = true` or `species`, with an optional `pubchemid`.
  `species` is a list of `{ name = "Na⁺", coefficient = 1 }` tables naming species of the library, and is the
  dissolution of the reagent. `by_mass = true` reads the coefficients as mass fractions, `molar_mass` stores a given
  molar mass for a list of species, and `store_molar_mass = false` stores none. A reagent without a `[composition]`
  group has no known chemistry.
- `[[product]]` gives a purchasable product of the reagent: `supplier` and optionally `catalog_number`,
  `product_name`, `manufacturer_number`, `grade` and `notes`.
- `[acid_base]` gives the species of the reagent's [`AcidBaseSystem`](@ref) from fully protonated to fully
  deprotonated, and the `pka` of each step. `"@identity"` stands for the single species of the reagent itself, and
  `"@identity:other_reagent"` for that of another reagent when two reagents share a system.

The identity of a reagent is its phase, name, molar mass and density, as before. A file with an unknown key, a species
that is not in the library or a `pka` list of the wrong length is an error that names the file, the group and the key.
`CHESSLibrary/test/chemistry_baseline.txt` records every species, reagent, dissolution, product and acid/base
system, and a test compares the loaded library with it.

## Products added by a library

A library adds products to a reagent from another library with a file in its `library/reagent_products/`
directory. The file name is the label of the reagent, and the file lists products as a reagent file does:

```toml
# library/reagent_products/urea.toml
[[product]]
supplier = "Sigma-Aldrich"
catalog_number = "U5128"
```

The products add to those already listed, and [`reagent_products`](@ref) returns all of them. The reagent keeps
its definition. The library must declare the defining library as a dependency.

## Generating data files

`CHESSLibrary` has functions that help write the data of a lab module. They are used while the module is
being written and are not needed to use registered constants. [`draft_reagent`](@ref) and
[`draft_species`](@ref) return the text of the data file of a constant, ready to save as
`library/reagents/<label>.toml` or `library/species/<label>.toml`. Neither registers anything or writes a file.

For a reagent or a species, the function looks up the elemental formula, molecular weight, and
density in a local cache. If the cache has no entry, it fetches them from PubChem with
[`get_molecular_formula`](@ref) and [`get_mw_density`](@ref) and stores them in the cache. The lookup
needs a PubChem ID and a network connection. The returned file gives the formula in place of a
molar mass, so the weight is derived from atomic masses (see [Reagents & Species](@extref CHESSCore :doc:`manual/reagents-species`)).
A species has no density, so the fetched density is discarded. PubChem writes the charge of an ion as a
suffix of its formula, and `draft_species` removes it after checking that it agrees with the
charge given. When PubChem's formula cannot be used, because its charge disagrees or it cannot be read
as an elemental formula, the function warns and the file keeps the stored molar mass.

```julia
using CHESSLibrary

print(draft_reagent(CHESSCore.Solid, "boric_acid", "Boric Acid", 7628))
# display_name = "Boric Acid"
# phase = "solid"
# density = "1.435 g/mL"
#
# [composition]
# formula = "BH3O3"
# pubchemid = 7628

print(draft_species("Na⁺", "Na+", 1, 923))
# display_name = "Na+"
# charge = 1
# formula = "Na"
# pubchemid = 923
```

PubChem describes the compound of the ID it is given, so the ID must be that of the form actually
weighed out when the reagent is a single compound. A hydrate or a salt that dissolves into ions needs a
`species` composition in place of the single formula the function returns, and each species in it carries its
own PubChem ID. A compound with no PubChem entry,
such as a rich-media broth, is registered without a PubChem ID. The file then has no `[composition]`
group, or `opaque = true` when `draft_reagent` is called with `opaque=true` for an undefined mixture.
[`get_molecular_formula`](@ref) takes a PubChem ID and returns the formula as PubChem writes it, and
[`get_mw_density`](@ref) returns the molecular weight in g/mol and the density in g/mL.

## Checking PubChem IDs

A species keeps the PubChem ID of its compound, and a wrong ID is easy to write: an ID that is off by a
digit, or one that names a derivative of the compound, still returns a plausible record.
[`audit_pubchem`](@ref) compares every registered species with the record at its ID and returns the
differences as a table. It reports an ID that PubChem does not have, a charge or isotope labelling that
differs, a formula or molar mass that differs, and a PubChem title with no word that starts with the same
five letters as a word of the species' name. A species may have the formula of the compound's protonation
state: the same elements apart from hydrogen, and a charge that differs by the number of hydrogens that
differ. The audit accepts that and lists it as information, so that an acid/base chain whose species share
one ID is not reported as a conflict. Other species that share an ID are reported too, and species with
no ID are listed when asked for.

```julia
using CHESSLibrary

findings = audit_pubchem()
```

The audit fetches each distinct ID once, in batches with a pause between requests. When PubChem answers
that there are too many requests, the audit stops instead of retrying, because repeated requests extend the
block. [`fetch_pubchem_records`](@ref) fills a dictionary as it goes, so passing the same dictionary to
the next call continues where the first stopped and fetches nothing it already holds:

```julia
records = Dict{Int,Union{CHESSLibrary.PubChemRecord,Nothing}}()
findings = audit_pubchem(; records)   # may stop early with a PubChemThrottled error
findings = audit_pubchem(; records)   # later: fetches only what is missing
```

A formula check cannot find an ID that was copied together with its formula from the wrong compound. Read
the `pubchem_title` column for any species that was added by a lookup.

To record many PubChem IDs at once, `CHESSLibrary/tools/apply_species_cids.jl` reads a CSV file with the
columns `label`, `decision`, and `cid`, and adds the ID of every row whose decision is `cid` to the
species file of that label as `pubchemid`. It makes a dry run unless it is given `--write`, never changes a file that
already has an ID, and with `--audit` checks the changed species with `audit_pubchem`.

## Organism data files

Organisms are data files, one TOML file per entry, in three directories of a library:
`library/taxa/`, `library/strains/` and `library/constructs/`. `CHESSLibrary` holds taxa and no strains; the
strains in these examples are made up. The file name is the name of the entry, so
`strains/EAL_01.toml` defines the strain `EAL_01`, which is recalled with `org"EAL_01"`. The library loads
the directories together, and `register_lab` then calls `check_organism_registries`, which reports every
parent, taxon or construct that does not exist and every lineage that loops.

A taxon is a kind of organism and needs a `scientific_name`. It may give an `ncbi_taxon_id`, a `gtdb_name` and
default `[properties.*]` tables:

```toml
# library/taxa/Examplococcus_alpha.toml
scientific_name = "Examplococcus alpha"
```

A strain is a lab-named organism. It needs a `display_name` and the `taxon` it belongs to, the file name of a taxon.
It may give a `parent` strain, a free-text `genotype`, the `constructs` it carries, `[[marker]]` tables, `creator`,
`source`, `notes`, and `[[alias]]` tables. An alias is a `kind` and a `value`, such as a culture collection number,
and resolves to the strain: `org"XCC-0001"` is `org"EAL_01"`. A name or alias may identify only one strain.

```toml
# library/strains/EAL_01.toml
display_name = "Examplococcus alpha 01"
taxon = "Examplococcus_alpha"

[[alias]]
kind = "XCC"
value = "XCC-0001"
```

A construct, such as a plasmid, gives a `kind` and optionally a `parent`, `origin`, `host_range`, `sequence`,
`[[alias]]` tables and `[[marker]]` tables. A marker gives a `kind` (`resistance`, `auxotrophy` or `sensitivity`) and
the `agent`, the name of a registered reagent; its `location` is `chromosome`, a construct, or left out when unknown.
The working concentration of an agent is the property `selection.<agent>` of a taxon or strain. Only facts that a source supports are recorded: an unknown property or identifier is left out,
never given a default. A `[properties.*]` table gives a `value`, an optional `note` and a `[properties.*.source]` table
in the same format as the sources of other library data. The names and value types of properties are listed in
`property_kinds`.

To register an organism, add a file to the directory and rebuild the module; there is no code to edit. The fields of
each entry type are described under `StrainEntry`, `Taxon` and `Construct`.

## Works with

- **CHESSDatabase** records the libraries that were loaded when a database was written, using the versions and
  content hashes of `loaded_libraries`. See [Database architecture](@extref CHESSDatabase :doc:`manual/db-architecture`),
  which also describes how the locations and stocks built from registered constants are stored.
- **CHESSProtocols** turns the stock recipes of `library/recipes/` into protocols. See
  [Protocols from recipes](@extref CHESSProtocols :doc:`manual/protocols`).
