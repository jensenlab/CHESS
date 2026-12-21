# Organisms & Cultures

```@meta
DocTestSetup = :(using CHESS)
```

A [`Culture`](@ref) tracks living organisms as well as chemicals. The organism in a stock is a
[`Strain`](@ref), a lab-named organism identified by an internal name such as `EAL_01`. Each
`Strain` in a `Culture` carries a [`Biomass`](@ref CHESSCore.Biomass) quantity.

What is known about an organism is kept apart from the stock component, in the same way that a
[`Reagent`](@ref) is a name and its `ReagentEntry` holds the data. A `Strain` holds only its
name. Its taxon, lineage, genotype, markers and properties are registry entries loaded from the
library of data files, and are looked up by name. A strain with no registered entry is still a valid
component; nothing is known about it.

The organisms in these examples, such as *Examplococcus alpha*, are made up. `CHESSLibrary` holds no
strains, so the examples register theirs first:

```jldoctest organisms
julia> register!(Taxon("Examplococcus_alpha"; scientific_name = "Examplococcus alpha"));

julia> register!(StrainEntry("EAL_01"; taxon = "Examplococcus_alpha", display_name = "Examplococcus alpha 01",
                             aliases = [Alias("XCC", "XCC-0001")]));
```

## Taxa, strains and constructs

Three kinds of registry entry describe organisms.

| Entry | Describes | Key |
|:------|:----------|:----|
| [`Taxon`](@ref) | a kind of organism, such as *Examplococcus alpha*, with default properties | file name |
| [`StrainEntry`](@ref) | a lab-named organism: taxon, parent, genotype, constructs, markers, aliases, properties | internal name |
| [`Construct`](@ref) | a DNA construct, such as a plasmid, that a strain carries | file name |

Only `Strain` is a stock component. Taxa and constructs are reference data. The model records
identity, lineage, genotype and selection. Freezer tubes, boxes, storage dates and optical density at
storage are inventory and are not part of it.

### Taxon

A taxon needs a `scientific_name` and may give an `ncbi_taxon_id`, a `gtdb_name` and default
properties. The NCBI identifier gives access to the ranked lineage, so lineage is not stored. An
isolate with no formal species attaches to the lowest rank that exists, such as a genus, and the
isolate code belongs to the strain. A cell line is a strain of a taxon such as *Homo sapiens*.

```toml
# library/taxa/Examplococcus_alpha.toml
scientific_name = "Examplococcus alpha"
```

### Strain

The file name of a strain is its internal name. A strain needs a `display_name` and a `taxon`, the
file name of a taxon. Everything else is optional: a `parent` strain, a free-text `genotype`, the
`constructs` it carries, `[[marker]]` tables, `creator`, `source`, `notes`, `[[alias]]` tables and
`[properties.*]` tables.

```toml
# library/strains/EAL_01.toml
display_name = "Examplococcus alpha 01"
taxon = "Examplococcus_alpha"

[[alias]]
kind = "XCC"
value = "XCC-0001"
```

### Alias

An alias is a typed alternative identifier: a culture collection number (`ATCC`, `NRRL`, `DSM`,
`NCTC`), a registry identifier such as Cellosaurus, or a lab shorthand. Every alias resolves to its
strain, so `org"XCC-0001"` and `org"EAL_01"` are the same strain. A name or alias identifies only one
strain.

### Lineage

The `parent` of a strain is the strain it was derived from. Following parents gives the lineage,
which ends at a strain with no parent. Registering the entries checks that every parent exists and
that no lineage loops.

### Marker

A marker records a `kind`, the `agent` it concerns, and where it sits. The kind is `resistance` (the
organism grows despite the agent), `auxotrophy` (the organism needs the agent supplied) or `sensitivity`
(the agent counter-selects the organism). The agent is the name of a registered reagent: the selective
agent, or the required nutrient for an auxotrophy. It stands for every species of the reagent's acid-base
family, so a marker naming ampicillin also matches a medium made from a salt of it; see
[`agent_species`](@ref). The location is `chromosome`, the name or alias of a construct, or absent when it
is not known.

A marker has no concentration. The working concentration of an agent is the property
`selection.<agent>` of the taxon or strain, such as `[properties.selection.kanamycin]`, with a `value`
that is a mass concentration (`"50 µg/mL"`) and a source. A taxon holds the typical value for its
organisms and a strain overrides it; [`selection`](@ref) returns the strain's value, then the taxon's.

A strain gets its markers from two places: those declared by its constructs, and the `[[marker]]`
tables in its own file. Markers are not inherited through `parent`. A deletion or a cassette swap can
remove a marker the parent carried, so each strain states the markers it has.

### Construct

A construct is a DNA construct such as a plasmid. It has a `kind`, and optionally a `parent`
construct, an `origin`, a `host_range`, a `sequence`, `[[alias]]` tables and `[[marker]]` tables. `sequence` is a path or
accession of a sequence file. The sequence itself is not held in the entry. The markers of a
construct sit on the construct. An alias is a `kind` and a `value`, as for a strain; it keeps notation
that is unsafe in a file name, and [`find_construct`](@ref) resolves it. A strain's `constructs` list
may use either the name or an alias.

```toml
# library/constructs/pEX2.toml
kind = "plasmid"
parent = "pEX1"
origin = "pEX0"
host_range = "Gram-positive and Gram-negative"
sequence = "sequences/pEX2.gb"

[[marker]]
kind = "resistance"
agent = "spectinomycin"
```

### Properties

Biosafety, growth conditions and doubling time are properties of a taxon or a strain. A property is a
`[properties.<name>]` table with a `value`, an optional `note` and a `[properties.<name>.source]`
table in the format used by the rest of the library: a `kind` of `document`, `estimate` or
`measured`, a `document`, and a `revision`.

```toml
[properties.growth_temperature]
value = "37 °C"

[properties.growth_temperature.source]
kind = "document"
document = "XCC-0001 product sheet"
revision = "2026"
```

The permitted names and the kind of value each takes are listed in [`property_kinds`](@ref).
Quantities are strings with a unit, such as `"37 °C"` or `"45 min"`. `biosafety_level` and
`risk_group` are integers from 1 to 4. `recombinant` is a boolean and applies to strains only.

A property is optional, and an unknown property is absent rather than defaulted. The value on a taxon
is the default for its strains, and a strain's own value overrides it. [`property`](@ref) returns the
strain's value, then the taxon's, and `missing` when neither states it:

```jldoctest organisms
julia> property(org"EAL_01", :biosafety_level)
missing
```

## Looking up strains

[`@org_str`](@ref) recalls a registered strain by internal name or alias, like [`@loc_str`](@ref),
[`@attr_str`](@ref), [`@rgt_str`](@ref), and [`@spc_str`](@ref). [`orgparse`](@ref) is the same
lookup as a function, and [`find_strain`](@ref) is the lookup without trimming. A name that is not
registered raises an error that lists the closest registered names.

```jldoctest organisms
julia> org"EAL_01"
EAL_01

julia> org"XCC-0001"
EAL_01

julia> name(org"EAL_01")
"Examplococcus alpha 01"

julia> taxon(org"EAL_01").scientific_name
"Examplococcus alpha"

julia> [(a.kind, a.value) for a in aliases(org"EAL_01")]
1-element Vector{Tuple{String, String}}:
 ("XCC", "XCC-0001")
```

`show` prints the internal name. `name` returns the display name of a registered strain and
the internal name otherwise.

Other functions read one facet of a strain: [`strain_entry`](@ref) for the whole entry,
[`parent_strain`](@ref), [`lineage`](@ref), [`genotype`](@ref), [`constructs`](@ref) and
[`markers`](@ref). Each returns an empty or `missing` result for a strain that is not registered.

## Registering strains

Registering a strain means adding a file to `library/strains/`, and likewise for taxa and
constructs. [Registering lab constants](registering-lab-constants.md#Organism-data-files) describes
the loading order and the checks. [`check_organism_registries`](@ref) verifies the references between
entries after a library is loaded.

Entries can also be built in code and registered with `register!`. This is how the examples
below add organisms that are not in the library.

### Integrated modification

A strain derived from a parent by chromosomal integration of a reporter cassette, with a
spectinomycin marker, is written as:

```toml
# library/strains/LAB001.toml
display_name = "EGA 01 S3::P1-reporter"
taxon = "Examplococcus_gamma"
parent = "EGA_01"
creator = "ABC"
genotype = "S3: P1-reporter"

[[marker]]
kind = "resistance"
agent = "spectinomycin"
location = "chromosome"

[properties.selection.spectinomycin]
value = "400 µg/mL"

[properties.selection.spectinomycin.source]
kind = "document"
document = "strains.xlsx"
revision = "strain sheet"

[properties.recombinant]
value = true
note = "Carries an integrated reporter cassette"

[properties.recombinant.source]
kind = "document"
document = "strains.xlsx"
revision = "strain sheet"
```

Integrated cassettes, deletions and promoter swaps are recorded only in the `genotype` text. They
have no construct entry, so strains that share a cassette are related only through that text.

### Plasmid-carrying strain

A strain that carries a plasmid lists the construct instead of repeating its markers. The markers
come from the construct entry:

```toml
# library/strains/EAL_01_pEX2.toml
display_name = "EAL 01 pEX2"
taxon = "Examplococcus_alpha"
parent = "EAL_01"
constructs = ["pEX2"]
genotype = "pEX2: P1:reporter"
```

The same two cases built in code, with a taxon, a plasmid and two strains:

```jldoctest organisms
julia> register!(Taxon("Bacillus_subtilis"; scientific_name = "Bacillus subtilis"));

julia> register!(StrainEntry("BSU_168"; taxon = "Bacillus_subtilis", display_name = "Bacillus subtilis 168"));

julia> register!(Construct("pDemo", "plasmid", missing, missing, missing, missing,
                           [Marker("resistance", "spectinomycin", "pDemo")], missing));

julia> register!(StrainEntry("BSU_168_pDemo"; taxon = "Bacillus_subtilis", parent = "BSU_168",
                             constructs = ["pDemo"], genotype = "pDemo"));

julia> register!(StrainEntry("BSU_168_cat"; taxon = "Bacillus_subtilis", parent = "BSU_168",
                             genotype = "amyE::cat",
                             markers = [Marker("resistance", "chloramphenicol", "chromosome")]));

julia> lineage(org"BSU_168_pDemo")
2-element Vector{Strain}:
 BSU_168_pDemo
 BSU_168

julia> [m.agent for m in markers(org"BSU_168_pDemo")]
1-element Vector{String}:
 "spectinomycin"

julia> [m.agent for m in markers(org"BSU_168_cat")]
1-element Vector{String}:
 "chloramphenicol"

julia> markers(org"BSU_168")
Marker[]
```

`BSU_168` has no markers although both descendants do, and `BSU_168_cat` does not carry the
spectinomycin marker of its sibling: markers follow constructs and explicit entries, not the parent link.

## Database

The database stores a strain as its internal name only. See
[Database architecture](@extref CHESSDatabase :doc:`manual/db-architecture`) for the `Strains` table. [Experiments](@extref CHESSExperiments :doc:`manual/experiments`)
describes how organism columns of a design are matched to strains by name or alias.

## Biomass

Organisms cannot be counted directly. The available measurement is optical density (OD), which is
a concentration. [`Biomass`](@ref CHESSCore.Biomass) is the quantity CHESS tracks for an organism:
an absolute, conserved amount with dimensions of optical density times volume, so dividing biomass by volume gives an OD
reading with no calibration factor. Like a solid's `Mass` or a liquid's `Volume`, `Biomass` is not
tied to the stock's liquid volume, so a `Culture` can have organisms and no liquid (see
[Stocks](stocks.md)).

The unit `OD` is one of the units that CHESS adds to Unitful. [`JensenLabUnits`](@ref) defines `OD`,
the relative fluorescence unit `RFU`, `X` for an unspecified concentration such as 2X media, and
`xg` for relative centrifugal force. It is loaded with `CHESSCore`.

Multiplying a `Biomass` quantity by a [`Strain`](@ref) writes an inoculum, as multiplying a quantity by
a `Reagent` builds a `Mixture` or `Solution`:

```jldoctest organisms
julia> inoculum = 1u"OD*mL" * org"EAL_01"
0 mL Culture (0 reagent(s))
 Organisms  Name                    Biomass     OD
───────────────────────────────────────────────────────
 EAL_01     Examplococcus alpha 01  1.00 mL OD  Inf OD
```

The inoculum has no liquid, so its total quantity is 0 mL and its OD, biomass divided by liquid
volume, shows as infinite until it is mixed into a liquid.

## Promoting a Stock to a Culture

Adding a quantified `Strain` to any `Stock` promotes it to a `Culture`. The example uses the
saline from [Stocks](stocks.md). `Biomass` is conserved under mixing, subtraction, and scaling, like
solids and liquids, so diluting or mixing a culture dilutes or combines its organisms:

```jldoctest organisms
julia> saline = 1u"mL" * rgt"water" + 5u"g" * rgt"sodium_chloride";

julia> culture = saline + inoculum
1.00 mL Culture (2 reagent(s))
 Organisms  Name                    Biomass     OD
────────────────────────────────────────────────────────
 EAL_01     Examplococcus alpha 01  1.00 mL OD  1.00 OD

 Solids           Name             Amount  Concentration
─────────────────────────────────────────────────────────
 sodium_chloride  Sodium Chloride  5.00 g    5.00 g mL⁻¹

 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  1.00 mL          100 %

julia> diluted = 10u"mL" * culture # dilute to 10 mL total; biomass scales with it
10.0 mL Culture (2 reagent(s))
 Organisms  Name                    Biomass     OD
────────────────────────────────────────────────────────
 EAL_01     Examplococcus alpha 01  10.0 mL OD  1.00 OD

 Solids           Name             Amount  Concentration
─────────────────────────────────────────────────────────
 sodium_chloride  Sodium Chloride  50.0 g    5.00 g mL⁻¹

 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  10.0 mL          100 %
```

The `OD` column above is the culture's current optical density, `Biomass / quantity(culture)`,
where `quantity(::Stock)` is the total liquid volume. It is derived on demand and never stored on
the `Strain`.

### Components of a culture

[`all_reagents`](@ref) lists the solid and liquid reagents of a stock and leaves out its organisms.
[`all_components`](@ref) lists every [`StockComponent`](@ref), which is the reagents and the organisms, so it is the
function to use when the organisms should be counted:

```jldoctest organisms
julia> all_reagents(culture)
2-element Vector{Reagent}:
 sodium_chloride
 water

julia> all_components(culture)
3-element Vector{StockComponent}:
 sodium_chloride
 water
 EAL_01
```

### Removing organisms

Subtraction removes organism biomass as it does solids and liquids (see
[The non-negativity constraint](stocks.md)). Centrifuging off a supernatant or autoclaving a stock
is subtraction of an explicitly constructed `Stock`:

```jldoctest organisms
julia> sterilized = culture - inoculum # remove exactly this much biomass; no organisms left
1.00 mL Solution (2 reagent(s))
 Solids           Name             Amount  Concentration
─────────────────────────────────────────────────────────
 sodium_chloride  Sodium Chloride  5.00 g    5.00 g mL⁻¹

 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  1.00 mL          100 %
```
