---
name: correct-entry
description: >
  Correct fields of a species, reagent, strain, taxon or construct that is already in the lab's CHESS library, on a
  lab scientist's behalf. Use when someone says an entry is wrong, for example a wrong PubChem ID, density or source.
---

# Correcting an entry of the lab library

The person you are helping is a bench scientist. Ask plain questions and do not ask them to edit a file.
`CHESSAuthoring/README.md` describes the computer setup. `CLI` and `LIBRARY` mean what they mean in the
`add-strain` skill.

Only entries in the lab library can be corrected here. An entry of the public library, a rename and a withdrawal go
to the library maintainer: say so and stop.

## Steps

1. Update both clones as in `add-strain`. Ask who they are.
2. Find the entry: `CLI search LIBRARY <name or number>`. If its library is not the lab library, stop as above.
3. Ask what is wrong and what the right value is, and where the right value comes from. Look the value up when
   they ask you to, and keep its source.
4. Write the spec to a temporary JSON file outside both clones and run `CLI preview LIBRARY spec.json`.
5. Show the lines that are removed and added, in plain words, and ask them to confirm.
6. Only after they say yes, run `CLI publish LIBRARY spec.json TOKEN` with the token from the preview.

## Rules

- A correction changes the fields named in `set` and `unset` and nothing else. Comments and fields you do not name
  stay as they are. A list of tables, such as a reagent's products, is added to with the `add-reagent` skill and
  otherwise edited by the maintainer.
- A name is never changed through a correction.
- Never guess a value. If the right value cannot be found, say what is missing.
- If a command fails, say what it means in plain language. Do not work around the check or edit files by hand.

## Spec

```json
{
  "kind": "correction",
  "added_by": "Name of the person",
  "entry": "reagents",
  "name": "salt",
  "reason": "The PubChem ID was for the hydrate.",
  "set": {"composition.pubchemid": 5234, "density": "2.16 g/mL"},
  "unset": ["composition.molar_mass"]
}
```

`entry` is `species`, `reagents`, `strains`, `taxa` or `constructs`. A key inside a section is written with the
section's name, such as `composition.pubchemid`.
