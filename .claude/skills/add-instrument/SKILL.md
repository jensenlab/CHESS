---
name: add-instrument
description: >
  Add an instrument product, a head or an instrument configuration (a deck of heads and positions) to a CHESS
  library. Use when someone wants to register a new instrument, a new head, or a new configuration of an instrument
  that the libraries already have.
---

# Adding an instrument, head or configuration

The person you are helping is a bench scientist. Ask plain questions, do not show TOML or git unless asked.
`CLI` means `julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl`, run from the CHESS clone. `LIBRARY`
is the library clone: `CHESSLibrary` for generic instruments (incubators, balances, readers), `PourfectoLibrary`
for liquid handlers, or the lab library for the lab's own configurations.

## Steps

1. Update the clones (`git pull --ff-only`). If it fails, stop and tell the person the clone needs the maintainer.
2. Ask who they are and what they add: an instrument product (`kind` `instrument`), a head (`head`) or a
   configuration of an existing instrument (`configuration`). Search first (`CLI search LIBRARY <name>`) and stop
   if it exists.
3. Read a file of the same kind as the model: `library/instruments/`, `library/heads/` or `library/configurations/`
   of `CHESSLibrary` or `PourfectoLibrary`. Collect the facts with where each comes from (`document`, `measured` or
   `estimate`, as for labware). Slot positions that nobody measured are estimates and are marked so.
4. A new liquid handler needs a planner and a writer, not only data. Say so and stop: that is the
   `instrument-compiler` skill.
5. Write the spec to a temporary JSON file outside both clones, run `CLI preview LIBRARY spec.json`, show a short
   plain list with every estimate marked, and ask the person to confirm.
6. Only after they say yes, run `CLI publish LIBRARY spec.json TOKEN`.

## Rules

- Never invent a number or a catalog number. A configuration names heads and an instrument that exist.
- A configuration of a Pourfecto instrument is used for scheduling only after its deck and settings exist. If
  `preview` reports a missing reference, say which and stop.
- If a command fails, say what it means in plain language. Do not edit files by hand or push anything yourself.

## Spec

```json
{
  "kind": "configuration",
  "added_by": "Name of the person",
  "name": "cobra_default",
  "data": {"description": "Jensen lab Cobra with a source and a destination position.", "instrument": "Cobra"}
}
```

`data` holds the fields of the data file as written there.
