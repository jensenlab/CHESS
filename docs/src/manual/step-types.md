# Step Types

```@meta
CurrentModule = CHESSProtocols
```

`CHESSProtocols` registers 27 step types at version 1 when it loads. [`STEP_TYPES_V1`](@ref) lists them and
[`register_step_types_v1!`](@ref) registers them, skipping any that are already present. Ten are written
as operations or timing marks; seventeen are composites that expand to other steps. Each compiled
protocol records the `name@version` of every type it used, so a later version of a type never changes an
earlier compile. See [Protocols](protocols.md) for the compiler passes and the file format.

## Parameters

Step parameters are JSON values.

- A quantity is a string with a unit, such as `"50 µL"`, `"2.5 g"` or `"1 mol/L"`. A duration uses the
  units `s`, `minute` or `min`, and `hr` or `h`.
- A location is a role name, optionally followed by a path inside it: `"plate"` is the labware and
  `"plate/A1"` is a well. A step that transfers, observes or reads takes a well. A step that moves takes
  labware or a space.
- `class` selects the components an operation acts on: `"liquid"`, `"solid"`, `"organism"` or
  `"solution"`. A solution is the liquids and the solids dissolved in them. Without `class`, an
  operation acts on all components.
- `aseptic` marks a transfer or discard as aseptic. A parameter that is not listed for a type is an
  error, as is a missing required parameter.

[`parse_quantity`](@ref) reads such a string and [`quantity_string`](@ref) writes one, in full precision
so that it reads back exactly.

## Operations

An operation compiles to the instruction of the same name.

| Type | Parameters | Instruction |
|:--|:--|:--|
| `transfer` | `source`, `destination`, `quantity`; optional `class`, `aseptic`, `configuration`, `instrument` | `:transfer` |
| `discard` | `source`, `quantity`; optional `class`, `aseptic`, `instrument` | `:discard` |
| `move` | `child`, `parent`; optional `lock`, `instrument` | `:move` |
| `set_environment` | `location`, `attribute`, `value`; optional `instrument` | `:set_attribute` |
| `activate` | `location`; optional `active` (default true), `instrument` | `:activate` or `:deactivate` |
| `lock` | `location`; optional `locked` (default true), `instrument` | `:lock` or `:unlock` |
| `observe` | `location` with `facet` (`sterile`, `locked` or `active`) and `value`, or with `component` and `quantity`; optional `instrument` | `:observe` |
| `plan_read` | `location`, `read`; optional `unit`, `instrument` | `:plan_read` |

## Timing and marks

Neither of these emits an instruction.

| Type | Parameters | Meaning |
|:--|:--|:--|
| `hold` | `after`; optional `before`, `min`, `max` | A timing constraint. `after` and `before` are step IDs, where a child of a composite has an ID such as `"wash.2"`. Without `before` the constraint applies to the step that follows. |
| `manual_mark` | `text` | A step with no model state, marked done by a person. |

## Composites

A composite expands to child steps, which may expand further. The children of the step with ID `s` have
the IDs `s.1`, `s.2` and so on, and every instruction records the path to its step.

| Type | Parameters | Expansion |
|:--|:--|:--|
| `weigh_in` | `source`, `destination`, `mass`; optional `aseptic` | One transfer by mass. |
| `bring_to_volume` | `destination`, `diluent`, `volume`; optional `aseptic` | One transfer of the target volume minus the volume estimate of the destination. Nothing is transferred when the destination is at the target, and a destination above it is an error. |
| `make_solution` | `vessel`, `solutes` (list of `source` and `mass`), `diluent`, `volume`; optional `initial_volume`, `aseptic` | The initial diluent, a `weigh_in` per solute, then `bring_to_volume`. |
| `dilute_to_concentration` | `source`, `destination`, `diluent`, `reagent`, `concentration`, `volume`; optional `aseptic` | A transfer of the source and a transfer of diluent so that `volume` reaches `concentration`. The concentration is mass per volume, amount per volume or a percentage of a liquid. |
| `serial_dilution` | `source`, `diluent`, `destinations`, `factor`, `volume`; optional `discard_last` (default true), `aseptic` | Diluent into every destination, the source into the first, each destination into the next, and a discard of `volume` from the last. Mixing is not modeled. |
| `titrate` | `vessel`, `titrant`, `cumulative` (list of volumes); optional `read`, `unit`, `instrument`, `read_initial` (default true), `aseptic` | A transfer of the titrant per increment, where each amount is the difference between consecutive cumulative volumes, with a planned read before the first transfer and after each one when `read` is given. |
| `decant` | `vessel`; optional `residual`, `into`, `aseptic` | A discard, or a transfer into `into`, of the solution above the residual volume. Solids stay. |
| `centrifuge` | `instrument`, `time`; optional `speed` | Activate, a hold of at least `time`, deactivate. `speed` is recorded and not modeled. |
| `wash` | `vessel`, `method` (`centrifuge` or `filter`), `medium`, `volume`, `cycles`; optional `residual`, `waste`, `aseptic`; with `centrifuge`: `centrifuge`, `time`, `speed` | Per cycle, a centrifuge step for the centrifuge method, a decant, and a transfer of the medium. |
| `lyophilize` | `vessel`; optional `instrument`, `time`, `aseptic` | Activate the instrument, discard all liquid, hold, deactivate. Without an instrument, only the discard. |
| `inoculate` | `source`, `destination`, `volume`; optional `aseptic` (default true) | One aseptic transfer. |
| `start_culture` | `stock`, `vessel`; optional `volume` (default `"1 µL"`), `workspace`, `storage`, `incubator`, `environment`, `duration`, `aseptic` | Move the stock to `workspace`, transfer, move the stock to `storage`, then set each `environment` entry (`attribute` and `value`) on the incubator, move the vessel in and hold for `duration`. |
| `read_plate` | `plate`, `read`; optional `wells`, `unit`, `instrument` | A `plan_read` per well. |
| `kinetic_read` | `plate`, `read`, `interval`, `count`, `setup`, `reader`; optional `wells`, `unit`; `incubator` for `robotic`; `environment` for `reader_incubation` | Per time point a `read_plate` and a hold of at least `interval` between points. With `robotic`, each point moves the plate to the reader and back to the incubator. With `reader_incubation`, the environment is set on the reader and the plate moves in once. |
| `autoclave` | `vessel`, `autoclave`, `temperature`, `pressure`, `time`; optional `return_to` | Move in, set temperature and pressure, activate, hold, deactivate, move to `return_to`, then observe that the vessel is sterile. |
| `load_deck` | `items` (list of `child`, `parent` and optional `lock`); optional `instrument` | One move per item. |
| `pourcast` | `cast` or `transfers` (list of `source`, `destination`, `quantity`; optional `class`, `configuration`, `aseptic`); optional `name`, `handler`, `program`, `loading` (list of `child`, `parent`; optional `return_to`, `lock`, `slot`, the deck position of the labware) | Three tasks: load the handler (the `loading` moves), run its program, unload (each `return_to` move). With `cast`, the transfers are those of a scheduling result registered under that name; with `transfers`, they are listed in the step. Exactly one of the two is required. The transfers are compiled one per well pair and grouped under the run. |
| `pourcast_run` | `transfers`; optional `name`, `handler`, `program` | The run task of a `pourcast`: the transfers, performed by `handler`. A `pourcast` produces it; it can also be used on its own. |

### Scheduling results

A `pourcast` step with `cast` reads an in-memory scheduling result. [`register_pourcast!`](@ref) stores the
result under a name, [`clear_pourcasts!`](@ref) removes all of them, and [`pourcast_transfers`](@ref) turns
a result into the transfers of the step. The package that defines the result type adds the
`pourcast_transfers` method for it: with `Pourfecto` and `CHESSProtocols` both loaded, a `Pourcast` is
read as one transfer per source and target well with a nonzero amount, in the planning unit of the source
(microliters of a liquid, milligrams of a powder). The name of each labware in the `Pourcast` is the role
name, so the protocol declares a role of that name for every source and target labware. The loading of the
labware is listed in the step as `loading` or written as a `load_deck` step. A protocol file holds only the
name, so the scheduling result must be registered before the protocol is compiled.

A scheduling result can also be turned into steps directly. [`pourcast_steps`](@ref)`(result, roles; id_prefix)` returns
one `pourcast` step per instrument and deck layout of the result, each with its `handler`, `loading` and the
`transfers` that layout performs. The `Pourfecto` method needs the lab's roles: the handler of each configuration is the
one role of the configuration's location kind, the labware roles are found by identity, and the labware return to the
`bench` role after the run. Each loading item has a `slot`, the deck position of the labware. Passing `Pourfecto.deck_layout` of the configuration's deck
as the handler's entry in the `layouts` of `render_protocol` draws the deck with each labware in its position. The steps are stored in the protocol file, so the file does not depend on a registered result.

`start_culture` and `autoclave` accept a well for `stock` and `vessel` and move the labware that holds it.

## Example

A flask is filled to 100 mL with a salt solution, then a plate is read in a kinetic series on a reader
with its own incubation:

```julia
steps = [
    Step("medium", "make_solution", 1, Dict(
        "vessel" => "flask/A1", "diluent" => "water/A1", "volume" => "100 mL", "initial_volume" => "90 mL",
        "solutes" => [Dict("source" => "salt/A1", "mass" => "2 g")])),
    Step("growth", "kinetic_read", 1, Dict(
        "plate" => "plate", "read" => "Absorbance", "interval" => "30 minute", "count" => 48,
        "setup" => "reader_incubation", "reader" => "reader",
        "environment" => [Dict("attribute" => "Temperature", "value" => "37 °C")])),
]
protocol = Protocol("growth", steps; roles = ["flask", "water", "salt", "plate", "reader"])
compilation = compile(protocol, MemoryTarget(roles))
```

`compilation.stamp.step_types` lists `kinetic_read@1`, `make_solution@1` and the types they expanded
to, and `instructions(target)` holds the instructions in order.

## Amounts computed from state

A composite that computes an amount reads the state its predecessors left. `bring_to_volume`,
`dilute_to_concentration`, `decant` and `lyophilize` therefore produce different instructions from the
same steps when the start state differs. A solute dissolved in an existing liquid adds no volume to the
volume estimate, so a solid weighed into an empty vessel is subtracted from the amount of diluent and a
solid weighed into a liquid is not.

## Adding a step type

A step type is added by registering a [`FunctionStepType`](@ref) with a new name or a new version; an
existing name and version cannot be replaced. The helpers used by the types above, such as
[`parse_quantity`](@ref), are exported.

A new type should also supply a document template (see [Protocols](protocols.md), "Rendering documents"); without
one, `render_protocol` writes its parameters generically.
