# [Defining a New Instrument](@id pourfecto_new_instrument)

```@meta
CurrentModule = PourfectoCore
```

This page is for building support for a liquid handler that Pourfecto does not already include,
typically in an instrument definition kept in a separate package. Forking Pourfecto is not
necessary. A new [`InstrumentModel`](@ref) subtype defined in the new package, together with methods
added to the exported generic functions of Pourfecto (`Mask`, `write_instrument_files`,
`packing_greedy`, and others), is enough. Julia's multiple dispatch allows a package to add a method
to a function from another package when one of the argument types belongs to the new package.

A complete instrument definition has four parts:

1. A data model: an [`InstrumentModel`](@ref) subtype, a [`Head`](@ref), a `Deck`, and a
   [`Configuration`](@ref). [Configurations](@ref pourfecto_configurations) describes them.
2. A [`Mask`](@ref) method, which defines the valid `(well, position, channel)` combinations.
3. Compiler hooks, which turn a solved plan into files that the instrument control software can run.
4. Registration and tests, which make the instrument discoverable and verify it.

The Cobra instrument is a worked example of all four parts. Its source is
`PourfectoCore/src/instruments/Cobra.jl`, and it is a good template to read from start to finish. Cobra
is specific to the Jensen Lab: it has a hardcoded lab file path, a lab-specific plate-name mapping,
and a vendor XML format tied to the SoftLinx installation of the lab. It will not run correctly in
another lab without changes. The caveats are documented on the `Cobra` type.

## Masks

A [`Mask`](@ref) records, for a `(Head, Labware)` pair, which combinations of well, head position,
and channel are physically valid for aspirating and dispensing. If an instrument has no `Mask`
method, the default always returns `false`. This is not an error. It means the instrument cannot
aspirate or dispense from anything yet.

The [`Mask`](@ref) entry in the [API Reference](@ref) gives its fields.

### Labware entries

The mask of a head is built from the labware entries of its instrument model. A
[`LabwareEntry`](@ref) (`labware_entries/` of a library) admits one labware product on one model. Geometry
never admits labware: a labware without an entry is refused, and the deck positions admit only the labware
that has an entry. The entry holds, for each direction (`[aspirate]`, `[dispense]`), the mask archetype and its
options (`v_spacing`, `h_spacing`, `v_out`, `h_out`), an optional `height` for the tip above the labware, and a
`[source]` that says where the entry comes from (for example a measurement on the instrument, a document, or an
estimate that has not been reviewed). An entry that lists only one direction admits only that direction. The
name of an entry is the model and the labware name joined by an underscore, such as `Cobra_WP96`.
The mask and the deck stay consistent because both come from the same entries
([`build_mask_from_rules`](@ref), [`mask_rules_for`](@ref), which the
[conformance test kit](@ref pourfecto_testing_instruments) uses for automatic coverage testing).

Hand-held pipettes (`SingleChannel` and `Human`) are the exception. Their rules are in code and admit every
labware.

### Example: an entry for the Cobra

```toml
description = "WP96 on the Cobra"
model = "Cobra"
labware = "WP96"

[aspirate]
archetype = "sliding_window"

[dispense]
archetype = "sliding_window"
v_out = true # the mask can exit the plate vertically

[source]
kind = "estimate"
origin = "channel pitch and well pitch; not reviewed against the instrument"
```

The Cobra aspirates from and dispenses into the plate with the `:sliding_window` archetype, in which the
channel grid of the head slides across the well grid of the labware. Dispensing can also overhang the plate edge
vertically (`v_out = true`). On a 384-well plate the channels touch only every other row, which the entry
states as `v_spacing = 2`.

### Suggesting entries

[`suggest_labware_entry`](@ref) proposes an entry from the channel pitch of a head and the well pitch of a
labware product, and [`suggest_labware_entries`](@ref) does so for every labware of a library that a model has no
entry for. A suggestion carries an estimate source that says it has not been reviewed. [`labware_entry_toml`](@ref)
renders it as a data file. A person checks the suggestion against the instrument, replaces the source, and adds the
file to the library.

A model with no entries has a trivial mask, one that allows no interface between the head and any
labware. The method `Mask(h::Head{I}, l::Labware)` needs no per-instrument code.

An instrument whose geometry does not fit `:sliding_window` or `:blanket` can call the lower-level
functions directly or use a custom predicate. The fields of `Mask` (`asp`, `disp`, `asp_positions`,
`disp_positions`) are exported accessors for this purpose.

```@docs
sliding_window_mask
blanket_mask
effective_head_size
```

### Asymmetric aspirate and dispense topology

Most instruments aspirate and dispense with the same channel topology, but some do not. The 8 pistons
of the Tempest share one intake channel while aspirating and fan out to 8 independent nozzles while
dispensing. For these instruments, build the `Head` with the `channel_routing` keyword instead of
the three-argument constructor:

```julia
Head{Tempest}(pistons, aspirate_channels, aspirate_mask, dispense_channels, dispense_mask; channel_routing)
```

The [`Head`](@ref) docstring describes `channel_routing`. The Tempest and Nimbus definitions in
`PourfectoCore/src/instruments/` are worked examples.

## The compiler pipeline

[`compile`](@ref) turns a solved `Pourcast` into protocol files on disk for each instrument
configuration. [Compiling Protocols](@ref pourfecto_compiling) describes running `compile` and
reading its output. This section describes the same pipeline for someone extending it.

```
pourfecto(...) solves a Pourcast
  -> compile(directory, pourcast)
       -> per Configuration: slotting_requirements determines which source/target labware
          pairs must be co-slotted
       -> packing_method (default packing_greedy) produces one or more SlottingDict layouts
       -> for each layout: place_labware rearranges the labware within the layout, then
          plan_actions -> check_actions -> write_actions, or, for an instrument without a
          planner, write_instrument_files(protocol_directory, design, sources, targets,
          config, slotting; kwargs...)
       -> compile_total.csv reports the cost of all protocols
```

There are two ways to write the compiler of an instrument. An instrument that plans its own pipetting
and writes its own files defines `write_instrument_files`. An instrument that can use the shared planners
and checks defines [`plan_actions`](@ref) and [`write_actions`](@ref), described in [Writing a compiler with an
action list](@ref pourfecto_action_list). Both keep working side by side.

### write_instrument_files

`write_instrument_files` is the required extension point for a custom protocol file format:

```julia
write_instrument_files(directory::AbstractString, design::DataFrame,
                        source::Vector{<:Labware}, target::Vector{<:Labware},
                        config::Configuration{YourInstrument},
                        slotting::SlottingDict = slotting_greedy(vcat(source,target), config);
                        kwargs...) -> Nothing
```

Without an override, a generic fallback writes a plain `transfer_table.csv`. An instrument with a
`Configuration` and a `Mask` and no custom compiler code therefore already produces valid, generic
output. Instrument-specific formats, such as the SoftLinx XML of the Cobra, the `.dl.txt` file of the
Mantis, and the `.mdl.txt` file of the Tempest, are optional and are dispatched on
`Configuration{YourInstrument}`.

Existing instruments often move work into a private helper such as `convert_design` inside their
`write_instrument_files` method. The name is a local convention, and Pourfecto does not dispatch on
it.

### packing_greedy

Most instruments do not need to override [`packing_greedy`](@ref). It works with
[`slotting_greedy`](@ref) to handle typical bin-packing slotting. Cobra overrides it because it has
two deck slots and needs exactly one protocol for each source and target pairing, so that every
change of labware pairing starts a new protocol. Override `packing_greedy` only for similarly
unusual slotting constraints.

### place_labware

Packing decides which labware shares a protocol. [`place_labware`](@ref) decides where that labware sits
within the protocol, once the transfer `design` is known. It runs once per protocol, after packing and
before the files are written, and the default returns the slotting unchanged. An instrument whose
cost depends on where labware sits adds a method for its configuration. The four-channel Nimbus places
the tubes of its reagents so that reagents that dispense together share a rack column and the channels
follow the tube positions. A method keeps the same set of labware, returns a valid slotting for the
configuration and does not change which labware is in the protocol.

```@docs
write_instrument_files
packing_greedy
slotting_greedy
place_labware
```

## [Writing a compiler with an action list](@id pourfecto_action_list)

A compiler that returns an **action list** instead of writing files gets the checks, the cost
summary and the planners of Pourfecto, and only has to write the instrument format:

```
design, slotting, configuration
  -> plan_actions (author code, built on the shared planners)
  -> action list
       -> check_actions (shared)
       -> cost_summary (shared)
       -> write_actions (author code) -> .gwl, CSV, XML
```

An instrument adds two methods for its configuration:

```julia
PourfectoCore.plan_actions(design, sources, targets, config::Configuration{YourInstrument},
                       slotting::SlottingDict; kwargs...) -> DataFrame
PourfectoCore.write_actions(directory, actions::DataFrame, sources, targets,
                        config::Configuration{YourInstrument}, slotting::SlottingDict; kwargs...)
```

`kwargs...` carries the keyword arguments given to `pourfecto` and `compile`; a method must accept it,
and passes on the ones it knows. The planner can call a ready planner, [`plan_single_channel`](@ref) for
one channel that aspirates once and dispenses many times or [`plan_channels`](@ref) for a column of
independent channels, or build the list itself with [`action_list`](@ref) and [`push_action!`](@ref).

An action list is a flat table with one row per action. Rows with the same `step` happen at the same
time, and a writer reorders rows as its format needs. A location is the name of a labware and a well;
the writer looks up the deck position of the labware in the slotting and any vendor names. A blowout to
waste is a dispense into the waste labware, which the check does not count as delivery.

[`compile`](@ref) checks every list with [`check_actions`](@ref) before the writer runs. The check
verifies that the design is delivered, that each aspirate and dispense is within the volume limits of the
piston of its channel (the minimum volume included) and that no channel exceeds its capacity or takes up a
second source before it is emptied. A rule that depends on the hardware, such as the spacing of channels,
is checked by a method of [`check_step`](@ref), which receives the rows of one step. The check cannot show
that a vendor file is correct, so keep an example file known to run and test a small protocol on the
hardware.

[`cost_summary`](@ref) counts tips, washes, aspirations and dispense steps of a list. When the settings
of the configuration give `"tip_change_time"`, `"wash_time"`, `"aspirate_time"` or `"dispense_time"`
(seconds per step) or `"tip_price"` or `"wash_price"` (per channel), it totals time and price.
`compile` writes the counts of all protocols, with the number of protocols and manual labware loads of
each instrument, to `compile_total.csv`.

The helpers of the planners are exported for authors who need only a part. [`split_oversized`](@ref)
keeps every shot above `minimum`, so a 990 µL transfer on a channel of 980 µL becomes 965 and 25 µL
rather than 980 and 10 µL.

```@docs
action_list
push_action!
validate_actions
plan_actions
write_actions
action_problems
check_actions
check_step
cost_summary
compile_total
plan_single_channel
plan_channels
```

## Registering an instrument

```@docs
register_instrument!
```

Call `register_instrument!` once for each `Configuration`, usually at the top level of the package
module right after the `Configuration` is built. If the settings read `Preferences.jl` or other
state at load time, such as the lab-specific file path that `cobra_path` supplies (see
[`set_cobra_path!`](@ref)), do so in the `__init__()` function of the package, which runs on every
load.

## [Testing an instrument](@id pourfecto_testing_instruments)

`PourfectoCore.TestUtils` is a submodule of reusable conformance checks. The test suite of Pourfecto runs
the same checks on built-in instruments. `using PourfectoCore.TestUtils` loads them in another
test suite.

**Tier 1** needs no solver and is safe for any CI:

```julia
using Pourfecto, PourfectoCore.TestUtils

@test test_instrument_interface(my_config)
```

It runs `test_mask_coverage`, which checks the `Mask` against the `mask_rules_for` table by brute
force if the table exists, and `test_json_roundtrip`, which checks that the `Configuration` survives
JSON serialization and deserialization.

**Tier 2** needs a real solve:

```julia
pc = pourfecto(source_labware, target_labware, [my_config]; optimizer=SCIP.Optimizer)
test_pourcast_compilation("My Instrument Compilation", pc)
```

It compiles the solved `Pourcast` into a temporary directory and checks that the expected output
structure exists. This verifies that `write_instrument_files` produces files, which the mask and
deck checks do not. The test does not run a solver itself, so one must already be configured. SCIP is
a free solver that works here. It is a dependency of `PourfectoCore`, and `using SCIP` also needs it in the active
environment (see [Installation](../index.md#Installation)). [Choosing a solver](@ref pourfecto_choosing_a_solver)
compares SCIP, HiGHS, and Gurobi.

```@docs
PourfectoCore.TestUtils.test_instrument_interface
PourfectoCore.TestUtils.test_mask_coverage
PourfectoCore.TestUtils.test_json_roundtrip
PourfectoCore.TestUtils.test_pourcast_compilation
```

## Example: Cobra

`PourfectoCore/src/instruments/Cobra.jl` covers all four parts: the piston, head, deck, and settings,
labware entries, a `packing_greedy` override, and a `write_instrument_files` implementation that
writes vendor XML. Its module docstring lists which parts are specific to the Jensen Lab and would
change for another lab or another Cobra deployment.
