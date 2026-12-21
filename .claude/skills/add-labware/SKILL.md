---
name: add-labware
description: >
  Add a labware product (plate, tube, reservoir, bottle) to a CHESS library from its vendor sheet or a measurement. Use
  when someone wants to register new labware, or a labware that the libraries do not have.
---

# Adding a labware product

The person you are helping is a bench scientist. Ask plain questions, do not show TOML or git unless asked.
`CHESSAuthoring/README.md` describes the computer setup. `CLI` means
`julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl`, run from the CHESS clone. `LIBRARY` is the clone
the labware goes to: the `CHESSLibrary` folder of the CHESS clone for labware that other labs may use, otherwise the
lab library.

## Steps

1. Update the clones (`git pull --ff-only`). If it fails, stop and tell the person the clone needs the maintainer.
2. Ask who they are and what labware (vendor, catalog number, what it is). Search first:
   `CLI search LIBRARY <catalog number> <name>`. If it is there, show it and stop.
3. Find the facts and where each comes from. Read an existing file of the same shape in
   `LIBRARY/library/labware/` (for a plate `Corning3370.toml`, for a tube `Conical15.toml`) as the model. A value is:
   - from a vendor sheet or drawing (`document`: its name and the date it was read),
   - measured by a person (`measured`: who and when), or
   - an estimate (`estimate`: say what it is based on).
   Ask the person to measure what the sheet does not give (outer size, well depth, diameters). Mark the rest as
   estimates and say which they are. Never invent a number, and never write a number as measured that nobody
   measured.
4. Use only holding interfaces and materials that exist (`CLI search LIBRARY <name>`). If one is missing, stop and
   say that the maintainer has to add it.
5. Write the spec to a temporary JSON file outside both clones and run `CLI preview LIBRARY spec.json`.
6. Show a short plain list of what will be recorded, with every estimate marked. Ask the person to confirm.
7. Only after they say yes, run `CLI publish LIBRARY spec.json TOKEN`.

## Rules

- If `preview` says the labware may exist, show the match and ask. Set `not_a_duplicate` to their reason only when
  they say it is different.
- If a command fails, say what it means in plain language. Do not edit files by hand or push anything yourself.
- This does not allow the labware on an instrument. That is the `add-labware-entry` skill, after a test.

## Spec

`data` holds the fields of the data file as they are written there; the other files of `LIBRARY/library/labware/` show
every field. Each group of values (`body`, `layout`, `well`, `materials.body`, `supply`) has its own `source`.

```json
{
  "kind": "labware",
  "added_by": "Name of the person",
  "name": "Conical15",
  "data": {
    "vendor": "Corning",
    "catalog_number": "430791",
    "product_name": "15 mL PP centrifuge tube",
    "interfaces": ["Conical15Bore"],
    "body": {"shape": {"kind": "cylinder", "diameter": "17.5 mm", "height": "118.5 mm"},
             "source": {"kind": "measured", "by": "Name", "date": "2026-12-08"}},
    "layout": {"slots": [{"name": "A1", "x": "8.75 mm", "y": "8.75 mm", "fused": true}],
               "source": {"kind": "estimate", "origin": "one well at the axis of the tube"}},
    "well": {"capacity": "15000 µL", "shape": {"kind": "cylinder", "diameter": "15 mm", "height": "117 mm"},
             "source": {"kind": "estimate", "origin": "capacity from the vendor page; inner size estimated"}}
  }
}
```
