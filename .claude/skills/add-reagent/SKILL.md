---
name: add-reagent
description: >
  Add a reagent, or a new supplier product of a reagent, to the lab's CHESS library on a lab scientist's behalf.
  Use when someone wants to add or register a chemical, medium or purchased product in the library.
---

# Adding a reagent to the lab library

The person you are helping is a bench scientist. Ask plain questions, do not show TOML or git unless asked, and do
not ask them to edit a file. `CHESSAuthoring/README.md` describes the computer setup.

`CLI` below means `julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl`, run from the CHESS clone.
`LIBRARY` is the clone of the lab library. Use the folder the user names; if they name none, ask for it.

## Steps

1. Update both clones: `git pull --ff-only` in the CHESS clone and in `LIBRARY`. If either fails, stop and tell
   the person that the clone needs attention from the library maintainer.
2. Ask who they are and for the product: supplier, catalog number and name, or a photo of the label.
3. Search before anything else: `CLI search LIBRARY <catalog number> <name> <PubChem ID>`.
   - The same product is listed: say so and stop.
   - The reagent exists and this is another product of it (same salt, hydrate and state): use `"kind": "product"`.
   - Otherwise it is a new reagent.
4. Research the exact bottle from the vendor page or safety data sheet and PubChem: physical state as supplied,
   salt, hydrate, purity, molecular weight, density.
5. Write the spec to a temporary JSON file outside both clones and run `CLI preview LIBRARY spec.json`.
6. Show the person a short plain summary: what the reagent is taken to be, each looked-up value and its source, and
   anything you are unsure of. Ask them to confirm.
7. Only after they say yes, run `CLI publish LIBRARY spec.json TOKEN`. Tell them it is added, and that other lab
   computers see it after they update.

## How a product maps to a composition

| Product | `composition` |
|---|---|
| Pure neutral molecule | `formula` and `pubchemid` |
| Non-ionic hydrate | `formula` with a hydrate dot, such as `FeSO4·7H2O` |
| Ionic salt or hydrochloride | `species` with coefficients that sum to zero charge, water of hydration as `H2O` |
| Solution or assay-adjusted product | `species` including the solvent, or `opaque` with a `molar_mass` |
| Undefined mixture, polymer or extract | `"opaque": true` |
| Nothing known | leave `composition` out |

Reuse the species that exist (`CLI search`). A new ion goes in `new_species`. A weak acid or base also takes
`acid_base`: the species from most to least protonated (`"@identity"` for a neutral reagent itself) and one `pka`
per step, from a cited source.

## Rules

- Register what is in the bottle, not the generic compound.
- Never write a PubChem ID, density or pKa from memory. Look it up, or leave it out.
- `evidence` lists, one line each, where the composition and values come from. An estimate says it is an estimate.
- If `preview` says the entry may already exist, show the match and ask. Set `not_a_duplicate` to their reason only
  when they say it is a different thing.
- If a command fails, say what it means in plain language. Do not work around the check, edit the files by hand or
  push anything yourself.
- Never put a private reagent into `CHESSLibrary`. Moving an entry to the public library is the maintainer's job.

## Spec

```json
{
  "kind": "reagent",
  "added_by": "Name of the person",
  "name": "magnesium_sulfate_heptahydrate",
  "display_name": "Magnesium Sulfate Heptahydrate",
  "phase": "solid",
  "density": "1.68 g/mL",
  "evidence": ["Composition and molecular weight from the vendor page for M1880."],
  "composition": {"species": [{"name": "Mg²⁺", "coefficient": 1}, {"name": "SO4²⁻", "coefficient": 1}, {"name": "H2O", "coefficient": 7}]},
  "products": [{"supplier": "Sigma-Aldrich", "catalog_number": "M1880", "product_name": "...", "grade": "..."}],
  "new_species": [{"name": "...", "display_name": "...", "charge": 1, "formula": "...", "pubchemid": 1}],
  "acid_base": {"species": ["@identity", "..."], "pka": [4.76]}
}
```

For another product of an existing reagent:

```json
{"kind": "product", "added_by": "Name", "reagent": "glycine", "products": [{"supplier": "...", "catalog_number": "..."}]}
```
