---
name: add-labware-entry
description: >
  Record that a labware has been tested on a liquid-handler instrument, so that the instrument may use it. Use when
  someone says a plate, tube or reservoir works on the Cobra, Mantis, Nimbus, PlateMaster, Tempest or an eight-channel
  head, or wants a labware allowed on an instrument.
---

# Allowing a labware on an instrument

An instrument uses a labware only when the library has an entry for that pair. The entry is added only after a person
has tried the labware on the instrument and confirmed that it works. The person you are helping is a bench
scientist: ask plain questions, do not show TOML or git unless asked. `CHESSAuthoring/README.md` describes the
computer setup.

`CLI` below means `julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl`, run from the CHESS clone.
`LIBRARY` is the library clone that holds the instrument's data, by default the `PourfectoLibrary` folder of the
CHESS clone, or the lab library when the entry is private to the lab.

## Steps

1. Update the clones: `git pull --ff-only` in the CHESS clone and in `LIBRARY`. If either fails, stop and tell the
   person that the clone needs attention from the library maintainer.
2. Ask who they are and which labware and instrument. The labware must already be in a library: search with
   `CLI search LIBRARY <name or catalog number>`. If it is not there, stop and say that the labware has to be added
   first by the library maintainer.
3. If an entry for the pair exists (`CLI search LIBRARY <instrument>_<labware>`), show it and stop. A change to an
   existing entry is a correction (`correct-entry`).
4. Ask whether they have run the labware on the instrument, and if not, stop: the entry is not written until they
   have. Do not accept a guess, a calculation from the plate geometry or "it should fit".
5. Collect, in plain words:
   - what they tested, in one sentence (what was transferred, in which direction, and that all channels reached the
     wells); this becomes the description
   - for aspirating and for dispensing: whether the instrument uses the labware in that direction, how many wells
     lie between neighbouring channels down the rows and along the columns (default 1), and whether the channels
     may hang over the edge of the plate (`v_out`, `h_out`)
   - the height above the bottom, only if it was checked
   - the date of the test
6. Write the spec to a temporary JSON file outside both clones and run `CLI preview LIBRARY spec.json`.
7. Show the person a short plain list of what will be recorded, including the date and their name as the person who
   confirmed it. Ask them to confirm.
8. Only after they say yes, run `CLI publish LIBRARY spec.json TOKEN` with the token from the preview.

## Rules

- The person who confirmed it is the person who ran the test. Never put another name, and never write a source of
  kind `estimate`: `preview` refuses it.
- Do not run `suggest_labware_entry` and record its result. A suggestion from geometry is for a person to try.
- If a command fails, say what it means in plain language. Do not edit files by hand or push anything yourself.

## Spec

```json
{
  "kind": "labware_entry",
  "added_by": "Name of the person",
  "model": "Cobra",
  "labware": "Corning3370",
  "description": "Tested on 2026-12-01: 50 µL of water moved column by column; all eight channels reached the wells.",
  "aspirate": {"archetype": "sliding_window", "v_spacing": 1, "h_spacing": 1},
  "dispense": {"archetype": "sliding_window", "v_spacing": 1, "h_spacing": 1, "v_out": true, "height": "2 mm"},
  "source": {"kind": "measured", "by": "Name of the person", "date": "2026-12-01"}
}
```

Leave out `aspirate` or `dispense` when the instrument does not use the labware that way. `archetype` is
`sliding_window` or `blanket` (every channel reaches the one well, as for a reservoir).
