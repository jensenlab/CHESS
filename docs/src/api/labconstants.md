# CHESSLabConstants API Reference

`CHESSLabConstants` is overwhelmingly *data* -- registered reagents, species, strains, location kinds,
instruments, and standard stock recipes, defined via `CHESSCore`'s registration macros (see
[Registering Lab Constants](../manual/registering-lab-constants.md)). The tables below are built
directly from [`registry_summary`](@ref), so they stay in sync with what's actually registered.

## Hand-written functions

```@docs
register_reagent!
register_species!
get_mw_density
get_molecular_formula
audit_pubchem
fetch_pubchem_records
CHESSLabConstants.chemical_cache_path
```

## Reagents

```@eval
using CHESS.CHESSLabConstants, CHESS.CHESSCore, Markdown
Unitful = CHESSCore.Unitful

summary = CHESSCore.registry_summary([CHESSLabConstants])
fmtq(x) = (ismissing(x) || isnothing(x)) ? "--" : (x isa Unitful.Quantity ? "$(round(Unitful.ustrip(x),digits=2)) $(Unitful.unit(x))" : string(x))

rows = ["| Name | Type | Molecular Weight | Density | PubChem ID | Products |", "|---|---|---|---|---|---|"]
for r in sort(collect(summary.reagents); by=x->string(x.name))
    push!(rows, "| `$(r.name)` | $(r.type) | $(fmtq(r.molecular_weight)) | $(fmtq(r.density)) | $(fmtq(r.pubchemid)) | $(isempty(r.products) ? "--" : join(string.(r.products), ", ")) |")
end
Markdown.parse(join(rows, "\n"))
```

## Acid/base systems

```@eval
using CHESS.CHESSLabConstants, CHESS.CHESSCore, Markdown

summary = CHESSCore.registry_summary([CHESSLabConstants])

rows = ["| Reagent | Species (fully-protonated → fully-deprotonated) | pKa |", "|---|---|---|"]
for r in sort(collect(summary.reagents); by=x->string(x.name))
    reagent = getfield(r.module_, r.name)
    sys = CHESSCore.acid_base_system(reagent)
    sys === nothing && continue
    species = join([s.name for s in sys.species], " → ")
    pkas = join(round.(sys.pKa; digits=2), ", ")
    push!(rows, "| `$(r.name)` | $species | $pkas |")
end
Markdown.parse(join(rows, "\n"))
```

## Organisms

Strains registered by the library, from `library/strains/`. See [Organisms & Cultures](../manual/organisms-cultures.md).

```@eval
using CHESS.CHESSLabConstants, CHESS.CHESSCore, Markdown

summary = CHESSCore.registry_summary([CHESSLabConstants])

rows = ["| Name | Display name | Taxon | Scientific name | Parent | Aliases |", "|---|---|---|---|---|---|"]
for o in sort(collect(summary.organisms); by=x->string(x.name))
    push!(rows, "| `$(o.name)` | $(o.display_name) | `$(o.taxon)` | $(o.scientific_name) | $(ismissing(o.parent) ? "--" : o.parent) | $(isempty(o.aliases) ? "--" : join(["$(a.kind) $(a.value)" for a in o.aliases], ", ")) |")
end
Markdown.parse(join(rows, "\n"))
```

## Labware products

```@eval
using CHESS.CHESSLabConstants, CHESS.CHESSCore, Markdown
Unitful = CHESSCore.Unitful

summary = CHESSCore.registry_summary([CHESSLabConstants])
fmtq(x) = (ismissing(x) || isnothing(x)) ? "--" : (x isa Unitful.Quantity ? "$(round(Unitful.ustrip(x),digits=2)) $(Unitful.unit(x))" : string(x))

labware = sort(collect(filter(l -> l.kind == :labware, summary.locations)); by=x->string(x.name))
rows = ["| Name | Vendor | Catalog number | Well capacity |", "|---|---|---|---|"]
for l in labware
    push!(rows, "| `$(l.name)` | $(fmtq(l.vendor)) | $(fmtq(l.catalog_number)) | $(fmtq(l.capacity)) |")
end
Markdown.parse(join(rows, "\n"))
```

## Instruments

```@eval
using CHESS.CHESSLabConstants, CHESS.CHESSCore, Markdown

summary = CHESSCore.registry_summary([CHESSLabConstants])

insts = sort(collect(filter(l -> l.kind == :instrument, summary.locations)); by=x->string(x.name))
rows = ["| Name | Vendor | Catalog number | Acts on its contents |", "|---|---|---|---|"]
for l in insts
    push!(rows, "| `$(l.name)` | $(ismissing(l.vendor) ? "--" : l.vendor) | $(ismissing(l.catalog_number) ? "--" : l.catalog_number) | $(l.is_instrument ? "yes" : "no") |")
end
Markdown.parse(join(rows, "\n"))
```

## Standard stock recipes

```@eval
using CHESS.CHESSLabConstants, CHESS.CHESSCore, Markdown

summary = CHESSCore.registry_summary([CHESSLabConstants])

stocks = sort(collect(filter(s -> s.module_ === CHESSLabConstants, summary.stocks)); by=x->string(x.name))
rows = ["| Name | Type |", "|---|---|"]
for s in stocks
    push!(rows, "| `$(s.name)` | $(s.type) |")
end
Markdown.parse(join(rows, "\n"))
```
