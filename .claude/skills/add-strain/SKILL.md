---
name: add-strain
description: >
  Add a strain (and, if needed, its species or plasmids) to the lab's CHESS library on a lab scientist's behalf.
  Use when someone wants to add, register or record a strain, isolate or new culture stock in the library.
---

# Adding a strain to the lab library

The person you are helping is a bench scientist. Ask plain questions, do not show TOML or git unless asked, and do
not ask them to edit a file. `CHESSAuthoring/README.md` describes the computer setup.

`CLI` below means `julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl`, run from the CHESS clone.
`LIBRARY` is the clone of the lab library. Use the folder the user names; if they name none, ask for it.

## Steps

1. Update both clones: `git pull --ff-only` in the CHESS clone and in `LIBRARY`. If either fails, stop and tell
   the person that the clone needs attention from the library maintainer.
2. Ask who they are (the lab computer may be shared) and for the strain.
3. Search before anything else: `CLI search LIBRARY <name> <alias> <collection number>`. If the strain is there,
   show it and stop.
4. Collect the required facts:
   - **name**: the lab's internal name, letters, digits and underscores (follow the names already in
     `LIBRARY/library/strains/`)
   - **display_name**: the readable name, for example `Streptococcus mutans UA159`
   - **taxon**: a species the libraries already have (search its scientific name), or `new_taxon`
   - **source**: where the strain came from
   - **creator**: who made or isolated it
   - **biosafety_level**: 1 to 4, with where the value comes from
5. Ask once for the optional facts: parent strain, genotype, plasmids, resistance markers, collection numbers
   (aliases) and notes.
6. Write the spec to a temporary JSON file outside both clones and run `CLI preview LIBRARY spec.json`.
7. Show the person the result as a short plain list of what will be recorded, including every value you looked
   up and where it came from. Ask them to confirm.
8. Only after they say yes, run `CLI publish LIBRARY spec.json TOKEN` with the token from the preview. Tell them
   the strain is added, and that other lab computers see it after they update.

## Rules

- A strain that lacks a required fact is not added. Say what is missing and how they might find it. Never fill in
  source, creator or biosafety level yourself or accept "unknown" for them.
- You may look up a biosafety level (for example the ATCC product sheet or the BMBL) and propose it with its
  source. The person confirms it.
- Never invent a collection number, taxon ID or other identifier.
- If `preview` says the entry may already exist, show the match and ask. Set `not_a_duplicate` to their reason only
  when they say it is a different thing.
- If a command fails, say what it means in plain language. Do not work around the check, edit the files by hand or
  push anything yourself.

## Spec

```json
{
  "kind": "strain",
  "added_by": "Name of the person",
  "name": "EAL_01",
  "display_name": "Examplococcus alpha 01",
  "taxon": "Examplococcus_alpha",
  "source": "A. Colleague, 2026",
  "creator": "ABC",
  "biosafety_level": {"value": 1, "source": {"kind": "document", "document": "ATCC product sheet", "revision": "retrieved 2026-12"}},
  "parent": "EAL_00",
  "genotype": "...",
  "constructs": ["pEX2"],
  "markers": [{"confers": "spectinomycin resistance", "concentration": "400 µg/mL", "location": "chromosome"}],
  "aliases": [{"kind": "ATCC", "value": "..."}],
  "notes": "...",
  "new_taxon": {"name": "Examplococcus_alpha", "scientific_name": "Examplococcus alpha", "ncbi_taxon_id": 1},
  "new_constructs": [{"name": "pEX2", "construct_kind": "plasmid"}]
}
```

Leave out what does not apply. A source is `document` (`document`, `revision`), `measured` (`by`, `date`) or
`estimate` (`origin`).
