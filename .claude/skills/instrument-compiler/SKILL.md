---
name: instrument-compiler
description: Write the Pourfecto compiler for a new liquid handler (configuration, masks, planner, writer) from an instrument intake form, using the action list, the shared check and the ready planners. Use when someone wants to add an instrument to Pourfecto, write a protocol file writer for a vendor format, or build an instrument package outside the repository.
---

# Writing the compiler for a new instrument

Follow the order below. Do not write code before step 1 is done.

The manual page `Pourfecto/docs/src/manual/instruments.md` ("Defining a New Instrument" and "Writing a
compiler with an action list") describes every function named here. Read it instead of guessing a
signature. The design is in `docs/design/compiler-authoring.md`.

## 1. Collect the intake form

Copy `Pourfecto/templates/instrument-intake.md` into the instrument package and fill it in with the lab.

- Ask the lab for an output file exported from the vendor software that is known to run, and for the
  format manual if one exists. Keep both in the package. Read the file before writing a writer.
- Every entry has a status: confirmed, assumed or unknown. Ask the lab about each unknown and each
  assumption that the compiler depends on: volume limits, tip and wash rules, labware names, position
  names, timings. Do not fill a gap with a guess unless you mark it assumed and say what would settle it.
- Keep a list of open questions in the form. Report it to the user when you finish.

## 2. Build the configuration and masks

Define the instrument type, its `Head` (pistons and channels, in µL), its deck and its settings, and the
`Mask` rules for each labware kind a channel can reach. Register the configuration with
`register_instrument!`. Put timings and prices that the form confirms in the settings:
`"tip_change_time"`, `"wash_time"`, `"aspirate_time"`, `"dispense_time"` (seconds per step) and
`"tip_price"`, `"wash_price"` (per channel), and `"max_tip_use"` and `"n_channels"` where they apply.
`cost_summary` and the planners read them.

Run `test_instrument_interface` from `PourfectoCore.TestUtils`.

## 3. Choose the planner

Use a ready planner when the instrument fits one:

- `plan_single_channel`: one channel that aspirates once and dispenses many times.
- `plan_channels`: a column of independent channels. Give it `row_spacing` from the form, and `shared`
  for a source that all channels draw from. Its tip policy is `:tip_change` or `:wash`.

Write the planner by hand when the instrument needs other behavior. Build the list with `action_list` and
`push_action!`: one row per action with a `step`, a `kind` (aspirate, dispense, flush, tip change or
wash), a `channel`, a labware and well name and a volume in µL. Rows with the same step happen at the
same time. Locate wells with the names `well_names(labware)` gives, and number the target wells of the
design in that order.

Define `plan_actions(design, sources, targets, config, slotting; kwargs...)` for the configuration. Keep
`kwargs...` in the signature. Define `check_step(config, rows)` for any hardware rule the shared check
does not know, such as which channels can act together. Define `place_labware` only if where labware
sits within a protocol changes the cost.

Call `check_actions` on the planner output in a test. It verifies delivery of the design, the volume
limits (the minimum included) and channel capacity. Fix the planner until the list passes.

## 4. Write the writer

Define `write_actions(directory, actions, sources, targets, config, slotting; kwargs...)`. It turns the
list into the vendor format: look up the deck position of each labware in `slotting` and the vendor
names from the form, reorder rows as the format needs, and add what the format requires and the list
does not carry (for example padding with zero-volume dispenses).

Compare the file the writer produces for a small design with the known-good exported file, line by
line. The shared check cannot show that a vendor file is correct.

## 5. Test

- A test that runs `pourfecto(...)` with a small problem and `solver_timelimit=5` and compiles it. This
  checks the code path. Put quality measurements in benchmarks.
- `check_actions` on the list of that protocol.
- `test_pourcast_compilation` from `PourfectoCore.TestUtils`.
- Write a small test protocol for the hardware: one source, a few targets, and the smallest and largest
  volumes from the form. Give it to the lab to run before a real experiment, and record the result in
  the form.

## 6. Report

Finish with the open questions still marked unknown or assumed, what the hardware test must show, and
which parts of the format you could not check against a file known to run.
