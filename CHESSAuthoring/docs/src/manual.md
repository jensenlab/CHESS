```@meta
CurrentModule = CHESSAuthoring
```

# Manual

This page follows one addition from a search to a merged entry, then describes the other kinds of spec, the
corrections, and the library-level commands. The examples use invented entries.

## The flow

Every addition takes the same path:

1. [`search`](@ref) finds out whether the entry or product exists.
2. A spec describes the addition.
3. [`preview`](@ref) writes the files into a copy of the library, loads the copy and checks it. Nothing in the
   library changes.
4. The person adding the entry reads the summary and confirms it.
5. [`publish`](@ref) merges exactly the files that were confirmed.

`LIBRARY` below is the folder of a library package that is cloned on the computer. A library package is a
Julia package whose `library/` directory holds the data files of CHESSCore (`species/`, `reagents/`, `strains/`,
`taxa/`, `constructs/`, `labware/`, `instruments/`, `heads/`, `configurations/` and `labware_entries/`).

### Search

An entry is searched by name, display name, alias, catalog number or PubChem ID. The search covers the library
and the libraries it loads, and returns one dictionary per entry:

```julia
using CHESSAuthoring

library = expanduser("~/MyLabLibrary")
search(library, ["X100", "magnesium sulfate"])
```

The same search from the command line prints one JSON object per entry:

```bash
julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl search ~/MyLabLibrary X100 "magnesium sulfate"
```

A product that is listed is not added again. A reagent that exists, with a product that does not, is added to with
a `product` spec. Anything else is new.

### Spec

A spec is a dictionary. The same fields in a JSON file are read by the command line. This spec adds a strain
and the taxon it belongs to:

```julia
spec = Dict{String,Any}(
    "kind" => "strain",
    "added_by" => "A Scientist",
    "name" => "EAL_01",
    "display_name" => "Examplococcus alpha 01",
    "taxon" => "Examplococcus_alpha",
    "creator" => "ABC",
    "source" => "A. Colleague",
    "biosafety_level" => Dict("value" => 1,
        "source" => Dict("kind" => "estimate", "origin" => "the species")),
    "new_taxon" => Dict("name" => "Examplococcus_alpha",
        "scientific_name" => "Examplococcus alpha"),
)
```

A strain needs a name, a display name, a taxon, a source, a creator and a biosafety level with where the value
comes from. A value that carries a source takes a `kind` of `document`, `measured` or `estimate`, so that an
estimate is never taken for a measurement. Genotype, parent, constructs, resistance markers and aliases are
optional.

A spec that lacks fields, or has fields that the package does not know, is refused with every problem listed at once:

```text
cannot add the entry:
  biosafety_level: required
  display_name: required
  taxon: required
  creator: required
  source: required
```

### Preview

`preview` returns the files that the spec writes, a summary text to show, and a token:

```julia
shown = preview(library, spec)
print(shown.summary)
```

```text
New file library/taxa/Examplococcus_alpha.toml:
    # Added by A Scientist.
    scientific_name = "Examplococcus alpha"

New file library/strains/EAL_01.toml:
    # Added by A Scientist.
    display_name = "Examplococcus alpha 01"
    taxon = "Examplococcus_alpha"
    creator = "ABC"
    source = "A. Colleague"

    [properties.biosafety_level]
    value = 1

    [properties.biosafety_level.source]
    kind = "estimate"
    origin = "the species"
```

The summary is built from the files themselves, so it cannot differ from what is merged. The file of a correction is
shown as the lines it loses and gains. `shown.token` is a hash of the file paths and contents.

`preview` refuses an addition when a required field is missing, when the library with the new files does not
load or pass the CHESSCore library check, and when the entry looks like an existing one: the same name, display
name, alias, PubChem ID, or supplier and catalog number. A person who confirms that the entry is a different thing
sets `"not_a_duplicate"` in the spec to the reason, and the preview is run again.

The first preview of a library on a computer takes a few minutes. The library is copied to the Julia depot
and loaded there with the packages it depends on, and later previews compile only the library again.

### Publish

```julia
publish(library, spec, shown.token)
```

`publish` requires a clean clone on `main`. It updates the clone, runs the preview again and compares the token. If
the spec or the library changed since the confirmation, it stops and a new preview is needed, so a person never
confirms one set of files and merges another. It then commits the files with a message such as "Add strain EAL_01" that ends with "Added by A Scientist." and
merges them through a pull request made with `gh`. With `via="push"` the commit is merged locally and pushed. An
addition that passed the check merges by itself, with no second reviewer. Other computers see the entry after they
update their clones.

When two computers add the same name before either has updated, the second `publish` is refused. It names the entry that
exists, so the person can see whether it is the same thing or choose another name.

## Kinds of spec

| `kind` | Writes | Required fields |
|---|---|---|
| `strain` | `library/strains/NAME.toml`, and a taxon, construct or alias if new | `name`, `display_name`, `taxon`, `source`, `creator`, `biosafety_level` |
| `reagent` | `library/reagents/NAME.toml`, and any `new_species` | `name`, `display_name`, `phase`, `evidence` |
| `product` | A supplier product of an existing reagent | `reagent`, `products` |
| `correction` | Changed fields of an existing entry | `entry`, `name`, `reason`, `set` or `unset` |
| `labware` | `library/labware/NAME.toml` | `name`, `data` |
| `instrument`, `head`, `configuration` | `library/instruments/`, `library/heads/` or `library/configurations/` | `name`, `data` |
| `labware_entry` | The record that a labware was tested on an instrument model | `model`, `labware`, `description`, `source` |

Every spec also takes `added_by`, the name of the person, which is recorded in the commit message and in the
header comment of a new file. The fields of each kind are listed in the skill for it, described under Skills below.

### Reagents

A reagent is registered as the product in the bottle, not as the generic compound. Its `composition` maps the
product onto species:

| Product | `composition` |
|---|---|
| Pure neutral molecule | `formula` and `pubchemid` |
| Non-ionic hydrate | `formula` with a hydrate dot, such as `FeSO4·7H2O` |
| Ionic salt | `species` with coefficients that sum to zero charge, water of hydration as `H2O` |
| Solution or assay-adjusted product | `species` including the solvent, or `opaque` with a `molar_mass` |
| Undefined mixture, polymer or extract | `"opaque": true` |

A reagent whose species do not exist yet lists them in `new_species`, and a weak acid or base takes `acid_base`
with the species from most to least protonated and one `pka` per step. This spec adds a hydrated salt with one
product:

```julia
spec = Dict{String,Any}(
    "kind" => "reagent",
    "added_by" => "A Scientist",
    "name" => "magnesium_sulfate_heptahydrate",
    "display_name" => "Magnesium Sulfate Heptahydrate",
    "phase" => "solid",
    "density" => "1.68 g/mL",
    "evidence" => ["Composition from the vendor page."],
    "composition" => Dict("species" => [
        Dict("name" => "Mg²⁺", "coefficient" => 1),
        Dict("name" => "SO4²⁻", "coefficient" => 1),
        Dict("name" => "H2O", "coefficient" => 7)]),
    "products" => [Dict("supplier" => "Example Supply", "catalog_number" => "X100")],
)
```

```text
New file library/reagents/magnesium_sulfate_heptahydrate.toml:
    # Added by A Scientist.
    # Composition from the vendor page.
    display_name = "Magnesium Sulfate Heptahydrate"
    phase = "solid"
    density = "1.68 g/mL"

    [composition]
    species = [
      { name = "Mg²⁺", coefficient = 1 },
      { name = "SO4²⁻", coefficient = 1 },
      { name = "H2O", coefficient = 7 },
    ]

    [[product]]
    supplier = "Example Supply"
    catalog_number = "X100"
```

`evidence` lists, one line each, where the composition and values come from. A PubChem ID, density or pKa is
written only with a source and is otherwise left out. Another product of an existing reagent is a smaller spec:

```julia
Dict{String,Any}("kind" => "product", "added_by" => "A Scientist", "reagent" => "glycine",
    "products" => [Dict("supplier" => "Example Supply", "catalog_number" => "G200")])
```

### Labware, instruments and labware entries

The `labware`, `instrument`, `head` and `configuration` kinds carry the fields of the data file under `data`,
written as the file has them, and the package checks only that the library loads. The file takes its name from
`name`, so `data` leaves `name` out:

```julia
Dict{String,Any}("kind" => "configuration", "added_by" => "A Scientist", "name" => "example_default",
    "data" => Dict("description" => "A source position and a destination position.", "instrument" => "Example"))
```

Dimensions are given with units and each group of measurements has a `source` of kind `document`, `measured` or
`estimate`. A new liquid handler needs a planner and a writer in addition to data files, and that is not an
addition that this package makes.

A `labware_entry` records that a labware has been tried on an instrument model. It is written only with a
`source` that names the person who tested it, because an instrument uses a labware only when the library has an
entry for that pair.

### Corrections

A correction changes the fields that it names and leaves the rest of the file as it is, including comments and
unknown fields:

```julia
Dict{String,Any}("kind" => "correction", "added_by" => "A Scientist", "entry" => "reagents",
    "name" => "salt", "reason" => "The PubChem ID was for the hydrate.",
    "set" => Dict("composition.pubchemid" => 5234, "density" => "2.16 g/mL"),
    "unset" => ["composition.molar_mass"])
```

`entry` is `species`, `reagents`, `strains`, `taxa` or `constructs`. A key inside a section is written with the
section's name. A list is replaced as a whole, a missing section is added, and a new top-level key is placed above
the sections. Entries cannot be renamed or removed, and a list of tables, such as the products of a reagent, is
added to with a `product` spec and not corrected.

## Skills

The six skills in `.claude/skills/` of the repository put the flow above into a conversation with a bench scientist.
Each runs the commands of `chess-author.jl` and follows the same steps:

1. Update the CHESS clone and the library clone.
2. Ask who the person is and what the product or strain is.
3. Search first, and stop if the entry exists.
4. Research the facts and their sources, for example the vendor page, a safety data sheet or PubChem.
5. Write the spec to a temporary file outside both clones and run `preview`.
6. Explain the summary in plain words, with each looked-up value, its source and anything that is an estimate.
7. Run `publish` with the token only after the person confirms.

The skills share these rules, which the package also enforces where it can:

- A looked-up value carries its source, an estimate is marked as an estimate, and an unknown value is left out.
- A strain that lacks a source, creator or biosafety level is not added until the value is found.
- A duplicate warning is shown to the person, and `not_a_duplicate` is set only to their stated reason.
- If a command fails, the skill reports what it means and does not edit files by hand or push anything itself.

| Skill | Differs in |
|---|---|
| `add-reagent` | Maps the bottle to a composition; a new supplier product of an existing reagent is a `product` spec |
| `add-strain` | Asks once for the optional facts: parent, genotype, plasmids, markers and collection numbers |
| `add-labware` | Reads a data file of a similar product first and marks unmeasured dimensions as estimates |
| `add-instrument` | Stops for a new liquid handler, which needs more than data |
| `add-labware-entry` | Requires that a person tried the labware on the instrument |
| `correct-entry` | Shows the lines removed and added, and never renames |

Entries that a scientist adds or corrects go into the lab's own library. Moving an entry to the public library,
renaming it or withdrawing it is done by the library maintainer.

## Checking a library

[`check`](@ref) loads the library and runs the CHESSCore library check. It throws [`AuthoringError`](@ref) when the
library does not pass, and returns warnings for the entries that lack what a new entry must record, such as an
older strain without a source. Those entries are warnings and not failures:

```julia
check(library)
```

[`collisions`](@ref) is a report and never fails. It lists the names that several libraries define, alike or
differently, and the entries of different names that share a PubChem ID, or a supplier and catalog number:

```julia
foreach(println, collisions(library))
```

## Catalog

[`catalog`](@ref) builds one HTML page that searches the library and the public libraries together. A page that holds
a library from outside the repository is private data, so the package refuses to write it inside a git working tree:

```julia
catalog(expanduser("~/library-catalog.html"), library)
```

An output path that ends in `.js` receives only the data.

## Creating a library

[`create_library`](@ref) writes a new library package into an empty directory: its `Project.toml`, a module with
`@library_data` and `@define_chemistry`, the directories of `library/`, a test that loads the library and runs the
library check, a README and a continuous-integration workflow. `depends` names the libraries of the repository that
it builds on:

```julia
create_library(expanduser("~/MyLabLibrary"), "MyLabLibrary"; depends=["CHESSLibrary"])
```

The `[sources]` of the new `Project.toml` point to the repository by a relative path, so the clone of the library and the
CHESS clone are expected side by side. From the command line:

```bash
julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl create ~/MyLabLibrary MyLabLibrary CHESSLibrary
```

See [Registering Lab Constants](@extref CHESSCore :doc:`manual/registering-lab-constants`) for the data files
that a library holds.
