# Registering Lab Constants

```@meta
DocTestSetup = :(using CHESS)
```

Six macros register lab constants: [`@attribute`](@ref), [`@species`](@ref), [`@reagent`](@ref), [`@organism`](@ref), and
[`@stock`](@ref). Each defines a constant in the calling module and records it in a registry so
that it can be found by name. The pattern follows
[Unitful.jl](https://github.com/PainterQubits/Unitful.jl), which registers units and dimensions
with `@unit` and `@dimension` and recalls them with `u"..."`. This page describes the shared
machinery using a small lab module:

```jldoctest registering
julia> module MyLab
       using CHESS
       @attribute Turbidity u"percent"
       @organism EC_K12 "Escherichia" "coli" "K-12"
       @reagent ethanol "ethanol" Liquid 46.07u"g/mol" 0.789u"g/mL" 702
       end;

julia> CHESSCore.register_lab(MyLab);
```

## Per-module registries and the central merge

Each registration macro keeps a private dictionary scoped to the module that calls it. For
example, `@attribute` stores every attribute kind it defines in a dictionary kept in hidden storage
that user code cannot reference by accident. The central `attribute_kinds` registry of `CHESSCore`
is a dictionary of the same kind, scoped to `CHESSCore`. Labware, instruments, and heads are not
registered by macros; they are product entries described in [Products](core-concepts.md).

[`CHESSCore.register_lab(lab_module)`](@ref) connects the two. It adds `lab_module` to
`CHESSCore.labmodules` and, unless `lab_module` is `CHESSCore`, merges the module's registries into
the central ones: `chemprops`, `orgprops`, `attribute_kinds`, `read_kinds`, and
`stock_recipes`. Reagents have no central registry (see [`registry_summary`](@ref) below). A lab
module can therefore be developed and tested alone, because its own dictionary works before
`register_lab` is called, and is merged into the shared namespace once, typically from the module's
`__init__`.

## Duplicate registration

[`@attribute`](@ref), [`@read`](@ref), and [`@stock`](@ref) throw
`ArgumentError` when a name is registered twice, checked against the central registry. `MyLab`
already registered `Turbidity`, so registering it again fails:

```jldoctest registering
julia> @attribute Turbidity u"percent"
ERROR: ArgumentError: Attribute kind Turbidity already exists
```

[`@organism`](@ref), [`@reagent`](@ref), and [`@species`](@ref) have no such check. Registering a
name again with these macros rebinds it to the new value without a warning.

## Namespaces

A lab module can register hundreds of constants, and loading it should not add all of them to the
namespace of the loading code. None of the six macros exports the names it defines. The constant
exists in the module, and `names` lists it only when called with `all=true`. Each macro has a
paired string macro that looks a name up safely: `@attr_str`, `@read_str`, `@spc_str`,
`@rgt_str`, `@org_str`, and `@stock_str`.

## How the string macros resolve a name

All string macros use the same lookup:

1. Search the lab modules visible to the caller. When the code runs, this list is built from
   `CHESSCore.labmodules`, keeping only modules that the calling module has itself loaded.
   Registering a lab module globally is not enough on its own.
2. If nothing matches, try charge-symbol candidates, in which ASCII `+` and `-` are converted to
   Unicode superscripts (see [Reagents & Species](reagents-species.md)).
3. If the name exists in a globally registered lab module that is not visible to the caller, an
   error names the module that must be loaded:

   ```jldoctest registering
   julia> module OtherModule
          using CHESS
          turbidity() = attr"Turbidity"
          end
   ERROR: LoadError: ArgumentError: Symbol `Turbidity` was found in the globally registered lab module MyLab
   but was not in the provided list of lab modules CHESSCore, CHESSLabConstants.

   (Consider `using MyLab` in your module?)
   ```
4. If the name does not exist anywhere, a typo-tolerant "did you mean" search runs against the
   visible modules.

If a name resolves in more than one visible module, the last registered one wins, and a warning is
logged if the values differ.

## Browsing registered constants

[`registry_summary`](@ref) collects every registered constant into one `NamedTuple`, keyed by
category. It is the fastest way to see what a lab module such as `CHESSLabConstants` defines:

```jldoctest registering
julia> registry_summary([CHESSCore, MyLab]).reagents
1-element Vector{NamedTuple}:
 (module_ = MyLab, name = :ethanol, type = Liquid, molecular_weight = 46.07 g mol⁻¹, density = 0.789 g mL⁻¹, pubchemid = 702, products = ReagentProduct[])
```

With no arguments, `registry_summary()` covers every lab module registered globally. Unlike the
string macros, it is not limited to modules visible to the caller. The `organisms`, `locations`,
`attributes`, and `reads` entries come from the central registries. The `reagents`, `species`,
and `stocks` entries are found by scanning each module's names and filtering by type, because
reagents and species have no central registry and `stock_recipes` holds only stocks registered
with `@stock`.

## Reagent and species data files

The species and reagents of `CHESSLabConstants` are data files, one TOML file per entry, in
`CHESSLabConstants/library/species/` and `CHESSLabConstants/library/reagents/`. The file name is the label the
constant is bound to, so `reagents/boric_acid.toml` defines `CHESSLabConstants.boric_acid`. A species file gives a
`display_name`, a `charge`, one of `formula`, `molar_mass` or `opaque = true`, and optionally a `pubchemid`. A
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
`CHESSLabConstants/test/chemistry_baseline.txt` records every species, reagent, dissolution, product and acid/base
system, and a test compares the loaded library with it.

## Generating data files

`CHESSLabConstants` has three functions that help write the data of a lab module. They are used while the module is
being written and are not needed to use registered constants. [`register_reagent!`](@ref) and
[`register_species!`](@ref) return the text of the data file of a constant, ready to save as
`library/reagents/<label>.toml` or `library/species/<label>.toml`. [`register_organism!`](@ref) returns an
`@organism` line to paste into the source of the module. None of them registers anything or writes a file.

For a reagent or a species, the function looks up the elemental formula, molecular weight, and
density in a local cache. If the cache has no entry, it fetches them from PubChem with
[`get_molecular_formula`](@ref) and [`get_mw_density`](@ref) and stores them in the cache. The lookup
needs a PubChem ID and a network connection. The returned file gives the formula in place of a
molar mass, so the weight is derived from atomic masses (see [Reagents & Species](reagents-species.md)).
A species has no density, so the fetched density is discarded. PubChem writes the charge of an ion as a
suffix of its formula, and `register_species!` removes it after checking that it agrees with the
charge given. When PubChem's formula cannot be used, because its charge disagrees or it cannot be read
as an elemental formula, the function warns and the file keeps the stored molar mass. For an
organism, the function does not look anything up. It records the genus, species, strain, and optional
ATCC ID and notes in the cache.

```julia
using CHESSLabConstants

print(register_reagent!(CHESSCore.Solid, "boric_acid", "Boric Acid", 7628))
# display_name = "Boric Acid"
# phase = "solid"
# density = "1.435 g/mL"
#
# [composition]
# formula = "BH3O3"
# pubchemid = 7628

print(register_species!("Na⁺", "Na+", 1, 923))
# display_name = "Na+"
# charge = 1
# formula = "Na"
# pubchemid = 923

register_organism!("SMU_UA159", "Streptococcus", "mutans", "UA159"; atcc_id = "700610", notes = "wild type")
# "@organism SMU_UA159 \"Streptococcus\" \"mutans\" \"UA159\""
```

PubChem describes the compound of the ID it is given, so the ID must be that of the form actually
weighed out when the reagent is a single compound. A hydrate or a salt that dissolves into ions needs a
`species` composition in place of the single formula the function returns, and each species in it carries its
own PubChem ID. A compound with no PubChem entry,
such as a rich-media broth, is registered without a PubChem ID. The file then has no `[composition]`
group, or `opaque = true` when `register_reagent!` is called with `opaque=true` for an undefined mixture.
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
using CHESSLabConstants

findings = audit_pubchem()
```

The audit fetches each distinct ID once, in batches with a pause between requests. When PubChem answers
that there are too many requests, the audit stops instead of retrying, because repeated requests extend the
block. [`fetch_pubchem_records`](@ref) fills a dictionary as it goes, so passing the same dictionary to
the next call continues where the first stopped and fetches nothing it already holds:

```julia
records = Dict{Int,Union{CHESSLabConstants.PubChemRecord,Nothing}}()
findings = audit_pubchem(; records)   # may stop early with a PubChemThrottled error
findings = audit_pubchem(; records)   # later: fetches only what is missing
```

A formula check cannot find an ID that was copied together with its formula from the wrong compound. Read
the `pubchem_title` column for any species that was added by a lookup.

To record many PubChem IDs at once, `CHESSLabConstants/tools/apply_species_cids.jl` reads a CSV file with the
columns `label`, `decision`, and `cid`, and adds the ID of every row whose decision is `cid` to the
species file of that label as `pubchemid`. It makes a dry run unless it is given `--write`, never changes a file that
already has an ID, and with `--audit` checks the changed species with `audit_pubchem`.

[Database Architecture](db-architecture.md) describes how CHESSDatabase stores the locations and
stocks built from registered constants.
