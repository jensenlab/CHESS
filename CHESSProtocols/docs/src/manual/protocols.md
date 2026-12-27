# Protocols

```@meta
DocTestSetup = :(using CHESS, CHESSProtocols)
```

`CHESSProtocols` holds protocols: documents written at the level of a technician's steps, such as
"dilute stock A into plate 3". A protocol is the source of truth. It is a JSON file, and the compiler
turns its steps into instructions, the operations CHESS can plan and record. This page covers the file
format, step types and their registry, lowering targets, validation, the compiler and the database
target. The compiler core uses `CHESSCore` only and needs no database; the database target is a package
extension that loads with `CHESSDatabase`.

## Terms

- A [`Protocol`](@ref) is a named, revisioned list of steps with the roles they refer to.
- A [`Step`](@ref) has an ID, a step type with a version, and parameters. Step IDs are stable across
  revisions of a protocol.
- A role is a name for something a step uses (a medium, a vessel, a probe). A target binds each role to
  a location when the protocol is compiled. A [`LocRef`](@ref) is a role plus a path of names down the
  labware, written `"plate3/B2"`.
- An [`Instruction`](@ref) is one compiled operation, such as a transfer. A [`SourceRef`](@ref) links an
  instruction back to its step and to the composite expansion it came from.

## File format

A protocol file holds the name, revision, description, declared roles and the ordered steps. Keys are
written in sorted order and the file is indented for reading. [`protocol_filename`](@ref) names one
revision of a protocol, for example `titration.r2.json`, and each revision is a separate file.

[`protocol_hash`](@ref) is the SHA-256 of the canonical compact JSON of the content. It does not
depend on key order, whitespace or the file the protocol was read from.

```jldoctest protocols
julia> p = Protocol("demo", [
           Step("s1", "demo_transfer", 1, Dict("source" => "src/A1", "destination" => "dst/B2", "microliters" => 50)),
       ]; roles = ["src", "dst"]);

julia> q = protocol_from_dict(protocol_dict(p));

julia> q == p && protocol_hash(q) == protocol_hash(p)
true

julia> length(protocol_hash(p))
64
```

[`write_protocol`](@ref) and [`read_protocol`](@ref) write and read the file. Reading throws
[`ProtocolFormatError`](@ref) for malformed JSON or a file without the required fields.

## Step types

A [`StepType`](@ref) has a name, a version and one method for each compiler pass. The passes are parse,
bind, expand, verify and lower. A step type defines only the passes it needs; the others have
defaults. A type whose `expand_step` returns child steps is a composite and a type that returns
`nothing` is a primitive. Both are the same kind of object.

Step types are registered by name and version in a registry. The step types that ship with the package are
described in [Step Types](step-types.md). [`register_step_type!`](@ref) raises
[`DuplicateRegistrationError`](@ref CHESSProtocols.DuplicateRegistrationError) when a name and version are taken. A change to what a type does
is a new version, and a protocol file names the version of each step. Nothing in the registry assumes
a step type is written as Julia methods. [`FunctionStepType`](@ref) holds the passes as functions.

```jldoctest protocols
julia> demo_transfer = FunctionStepType("demo_transfer", 1;
           parse = (step, ctx) -> (
               source = require_role!(ctx, parse_locref(step.params["source"])),
               destination = require_role!(ctx, parse_locref(step.params["destination"])),
               quantity = step.params["microliters"] * u"µL"),
           bind = (x, ctx) -> (resolve(ctx, x.source); resolve(ctx, x.destination); x),
           lower = (x, ctx) -> emit!(ctx, :transfer; source = x.source,
                                     destination = x.destination, quantity = x.quantity));

julia> register_step_type!(demo_transfer);

julia> step_type_versions("demo_transfer")
1-element Vector{Int64}:
 1

julia> register_step_type!(demo_transfer)
ERROR: DuplicateRegistrationError: step type "demo_transfer" version 1 is already registered
```

## Validation

[`validate_protocol`](@ref) checks a protocol against the registered step types without compiling. It
checks that step IDs and role names are unique, that every step's type and version is registered, and
that every step passes its parse pass. It collects all errors as [`Diagnostics`](@ref), each with the
step ID and the composite path.

```jldoctest protocols
julia> bad = Protocol("bad", [
           Step("b1", "demo_transfer", 1, Dict("source" => "src/A1", "destination" => "elsewhere/A1", "microliters" => 5)),
           Step("b2", "no_such_type", 1),
       ]; roles = ["src", "dst"]);

julia> validate_protocol(bad)
Diagnostics: 2 errors
  parse b1: role "elsewhere" is not declared by protocol "bad"
  validate b2: step type "no_such_type" is not registered

julia> isempty(validate_protocol(p))
true
```

## Lowering targets

The lower stage compiles to a [`LoweringTarget`](@ref), which supplies five things:

1. [`resolve_role`](@ref) turns a role and labware path into a location and throws
   [`RoleError`](@ref) for an unbound role, a missing name or an ambiguous name.
2. [`start_state`](@ref) is the state the compile works against.
3. [`accept!`](@ref) takes an instruction and returns its index.
4. [`record_trace!`](@ref) records the step and composite path an instruction came from.
5. [`completion_source`](@ref) says where completion of an instruction is known from, or returns
   `nothing` for a target without one.

A target may also describe the state a compile ran against with [`target_stamp`](@ref), which is
empty by default.

A [`MemoryTarget`](@ref) is built from a dictionary of role names to `CHESSCore` locations. It applies
each instruction to those locations, so they end in the planned state, and keeps the ordered
[`instructions`](@ref) and the [`trace`](@ref). A [`FileTarget`](@ref) does the same and also writes a
JSON record: a header with the protocol hash, the step types and versions used and a description of
the start state, followed by the ordered instructions with their kind, arguments, step ID and
composite path. The record is a preview and an archive; importing it into a database compiles the
protocol again against that database's state. A [`DatabaseTarget`](@ref) reconstructs its state from a
database and uploads the result; see [Database target](#Database-target).

## Dry run

[`dry_run`](@ref) runs every step through the five passes against a target and collects all errors
as [`Diagnostics`](@ref). A step that fails a pass skips its remaining passes, and the run continues with
the next step. Each step that succeeds sends its instructions to the target, so later steps see the
state left by earlier ones.

```jldoctest protocols
julia> src = build_location(loc"WP96", "source plate");

julia> dst = build_location(loc"WP96", "target plate");

julia> deposit!(src["A1"], 300u"µL" * rgt"water");

julia> target = MemoryTarget(Dict("src" => src, "dst" => dst));

julia> dry_run(p, target)
Diagnostics: no errors

julia> [(i.kind, s.step_id) for (i, s) in zip(instructions(target), trace(target))]
1-element Vector{Tuple{Symbol, String}}:
 (:transfer, "s1")

julia> stock(dst["B2"])
50.0 μL Solution (1 reagent(s))
 Liquids  Name   Amount   Concentration
────────────────────────────────────────
 water    water  50.0 μL          100 %
```

A step that fails reports its ID and the pass that rejected it. A composite step also reports the path
through its expansion, for example `["s2", "s2.1"]`.

## Compile

[`compile`](@ref) is [`dry_run`](@ref) with the result kept. It runs each step through the passes in
order and returns a [`Compilation`](@ref) with the diagnostics, the target, a [`CompileStamp`](@ref) and
one [`StepRecord`](@ref) per protocol step. [`succeeded`](@ref) is `true` when the compile ran through
the lower pass without errors.

A [`StepRecord`](@ref) is the intermediate form of a step: its parsed parameters (`parsed`), its bound
form (`bound`), the records of the steps its expansion produced (`children`), the passes it completed
(`passes`), the pass that rejected it (`failed`) and the indices of the instructions it emitted
(`emitted`). The records form a tree that follows the composite expansion.

`stop_after` ends each step after one pass (`:parse`, `:bind`, `:expand`, `:verify` or `:lower`). A
compile that stops before `:lower` sends nothing to the target, so every step then sees the start state
and not the state left by earlier steps.

The stamp holds the protocol name, revision and hash, the `name@version` of every step type the compile
used (a composite and the steps it expanded to), and the [`target_stamp`](@ref). A step type's behavior
changes only in a new version, and a protocol file names the version of each step, so the stamp says
which rules produced a set of instructions. A stored compile is never regenerated from a newer step type;
compiling again is an explicit new compile.

```jldoctest protocols
julia> plate_a = build_location(loc"WP96", "plate a");

julia> plate_b = build_location(loc"WP96", "plate b");

julia> deposit!(plate_a["A1"], 300u"µL" * rgt"water");

julia> c = compile(p, MemoryTarget(Dict("src" => plate_a, "dst" => plate_b)));

julia> c
Compilation(demo r1, 1 steps, 0 errors, through lower)

julia> succeeded(c)
true

julia> c.stamp.step_types
1-element Vector{String}:
 "demo_transfer@1"

julia> (c.steps[1].passes, c.steps[1].emitted)
([:parse, :bind, :expand, :verify, :lower], [1])

julia> c.steps[1].parsed.quantity
50 μL
```

### Verification

Verification is the dry run. Every step runs against the state its predecessors left, and every problem
is collected as a [`Diagnostic`](@ref) with the step ID, the composite path and the pass:

- a step type's `parse_step` and `bind_step` report malformed parameters, undeclared roles and roles
  the target does not bind;
- a step type's `verify_step` checks the state reached so far (for example that a well is sterile);
- applying an instruction to the state checks capacity, available amount, locks and occupancy, and
  an `instrument` argument is checked against the instrument's `performable_operations`.

A step that fails skips its remaining passes, and the compile continues with the next step. A compile
with any diagnostic cannot be committed.

## Instructions

An [`Instruction`](@ref) names an operation and its arguments. [`instruction_operation`](@ref) maps it to
the `CHESSCore` operation, so a memory target applies it and a database target records it as an
encumbrance.

| Kind | Arguments | Operation |
|:--|:--|:--|
| `:transfer` | `source`, `destination`, `quantity`; optional `aseptic`, `class`, `configuration`, `instrument` | `transfer!` |
| `:discard` | `source`, `quantity`; optional `aseptic`, `class`, `instrument` | `discard!` |
| `:move` | `child`, `parent`; optional `lock`, `instrument` | `move_into!` |
| `:lock`, `:unlock`, `:activate`, `:deactivate` | `location`; optional `instrument` | `lock!`, `unlock!`, `activate!`, `deactivate!` |
| `:set_attribute` | `location`, `attribute`; optional `instrument` | `set_attribute!` |
| `:observe` | `location` with `component` and `quantity`, or with `facet` and `value`; optional `instrument` | `observe!` |
| `:plan_read` | `location`, `read`; optional `unit`, `instrument` | planned read |

Locations are [`LocRef`](@ref)s. `class` is `:liquid`, `:solid`, `:organism` or `:solution` and selects
one class of component. A planned read changes nothing in memory.

## Database target

`DatabaseTarget` needs `CHESSDatabase`. Loading it (`using CHESSDatabase`, or `using CHESS`) loads the
package extension that builds and commits the target.

`DatabaseTarget(experiment_id; roles)` binds each role to a location ID or `Location` of a connected
database and reconstructs those locations as of a ledger position (`sequence_id` and `time`, by default
the newest position and the current time). The reconstruction includes the planned operations of every
protocol enforced at that position, so a protocol compiles against the planned state its predecessors
leave. Compiling applies the instructions to those reconstructed copies in memory; the objects passed
as roles are not changed.

[`commit!`](@ref) uploads a successful compile as a new protocol of the experiment, with one encumbrance
per instruction, in a single `upload_group` transaction. It reconstructs the state again at the
stamped position, because `encumber` applies each operation to the objects it is given. If anything
fails, no protocol and no encumbrance remain. A compile with errors, or one that stopped before the
lower pass, is refused.

- The database protocol is named `"<name> r<revision>"` unless `name` is given, because protocol names
  are unique within an experiment and each revision of a protocol is its own database protocol.
- `enforce = false` uploads the protocol without enforcing it, so reconstructions that include
  encumbrances do not see it.
- The ledger position, the role binding and the experiment are in the [`target_stamp`](@ref), so the same
  protocol, step-type versions and stamp give the same encumbrances.
- Completion of an instruction comes from the ledger (`completion_source` is `:ledger`). The compiler
  does not complete an encumbrance. The caller links it to the ledger entry of the real operation, after
  which it is no longer replayed (see [Completing an encumbrance](@ref)).
- The [`CommitRecord`](@ref) returned by `commit!` holds the protocol ID and the encumbrance ID of every
  instruction in order, alongside [`trace`](@ref), which names the step of each instruction. The
  database stores neither the stamp nor this mapping.
- The upload applies the instructions to the state at the stamped position. If the ledger changed
  after that position, the compile does not see the change; the ledger records what happened when the
  operations are performed.

```jldoctest protocols
julia> path = joinpath(mktempdir(), "lab.db");

julia> create_db(path);

julia> connect_SQLite(path)

julia> exp_id = upload_experiment("demo experiment", "docs");

julia> db_src = generate_location(loc"WP96", "source plate");

julia> db_dst = generate_location(loc"WP96", "target plate");

julia> upload(observe!, db_src["A1"], rgt"water", 300u"µL");

julia> db_target = DatabaseTarget(exp_id; roles = Dict("src" => db_src, "dst" => db_dst));

julia> completion_source(db_target)
:ledger

julia> compiled = compile(p, db_target)
Compilation(demo r1, 1 steps, 0 errors, through lower)

julia> record = commit!(compiled);

julia> (record.protocol_name, length(record.encumbrance_ids))
("demo r1", 1)

julia> volume_estimate(stock(db_dst["B2"]))  # the objects passed as roles are unchanged
0 mL

julia> planned = reconstruct_location(CHESSCore.location_id(db_dst); encumbrances = true);

julia> reconstruct_contents!(vec(Well[w for w in children(planned)]); encumbrances = true)

julia> volume_estimate(stock(planned["B2"]))
50.0 μL
```

## Trace, progress and revisions

`commit!` stores, in the same transaction as the protocol, a trace that links each protocol step to the
encumbrances of its instructions. Four tables hold it, created when first needed:

| Table | One row per | Holds |
|:------|:------------|:------|
| `ProtocolCompiles` | committed protocol | base name, revision, protocol file hash, optional file path, compile stamp as JSON, the protocol it revised |
| `ProtocolStepLinks` | protocol step | step ID, position, step type, content hash of the step |
| `ProtocolInstructionLinks` | instruction | step ID, order within the step, encumbrance ID, composite path |
| `ProtocolStepMarks` | manual mark | step ID, done or withdrawn, time, user |

`protocol_trace` reads the links of a database protocol, `protocol_compile` reads its stamp, and
`file_matches` compares a protocol file with the hash stored at the compile, so a file that changed after the
compile is detected.

### Progress

`step_progress` derives the state of every step from the completion of its instructions: `:not_started`,
`:partial` (some instructions complete) or `:done`. An instruction is complete when a ledger entry that is not
voided completes its encumbrance, or when a real read completes a planned read by order. The database's own
`get_protocol_status` counts a repeated completion row twice, so step progress does not use it. A position (`sequence_id` and `time`) gives the
progress as of an earlier state.

A step that compiles to no instruction, such as a timing hold, has nothing to derive progress from.
`mark_step_done!` records that a person did it. Marks are appended with a time and a user, the newest mark
decides, and `done = false` withdraws one. A mark on a step with instructions is refused.

### Revisions

A revision is a new database protocol. Editing a protocol file produces revision `n + 1`, which is
compiled with `DatabaseTarget(experiment_id; revises = protocol_id)` and committed as a protocol named
`"<name> r<n+1>"` in the same experiment. The target takes the role binding and the ledger position from the
compile it revises, so the new revision plans from the same start state. `commit!` then switches the earlier
protocol off with an enforcement entry (reconstructions as of earlier times still see it) unless the new
protocol is not enforced.

A step with the same ID and the same content hash in both revisions keeps its completion: each of its
encumbrances is completed by the same ledger entries as the matching encumbrance of the earlier revision,
and its manual marks are copied. The content hash covers the step as written and the instructions it
compiled to, with every location reference followed to the location its role is bound to. A step that
changed, or a new step, starts without completion. `protocol_revisions` lists the revisions of a protocol
in an experiment.

## Stages and dependencies

An experiment with several stages has one protocol file per stage. A protocol lists the protocols it follows
in the optional `after` field, by protocol name:

```json
{"format": "chess-protocol", "format_version": 1, "name": "inoculation", "revision": 1,
 "after": ["overnight culture", "wash"], "steps": []}
```

Compiling is never blocked by `after`: a stage compiles against the state the earlier stages leave, so the
whole experiment can be planned in advance. Executing a stage waits until the stages it follows are complete.

Without a database, `compile_directory` reads the protocol files of a directory, uses the highest revision of
each protocol, puts the stages in dependency order with `stage_order` and compiles them in turn against the same
roles. A name in `after` that no file defines, a protocol given twice and a cycle are errors.

With a database, `commit!` stores each `after` entry as one row of `ProtocolDependencies` (experiment, protocol
name, predecessor name and a kind, currently `"after"`). The edges belong to the protocol name, so all revisions
share them, and a committed enforced revision replaces the edges of the earlier one. A cycle is refused at
commit. `protocol_dependencies` lists the edges of a protocol. `execution_gate` reports whether a protocol is
blocked and which predecessors it waits for; a predecessor is complete when every step of its newest
committed revision is done. The gate only reports. It does not refuse a compile or a ledger entry.

## Rendering documents

`render_protocol(p; format=:markdown)` writes a protocol as a procedure for a person to follow, in markdown or,
with `format=:text`, in plain text. The header gives the name, the revision, the description, the protocols the
stage follows (`after`) and the roles. The steps follow as a numbered list, each with its ID and a sentence
from its step type, and a step with several parts lists them beneath it: the weighings of a solution, the
additions of a titration, the transfers of a pourcast.

```julia
println(render_protocol(read_protocol("titration.r1.json"); format = :text))
```

```
3. [titr] Titrate a/A1 with acid/A1.
   - Read PAbsorbance on reader before the first addition.
   - Add titrant up to a total of 0.5 mL, then read PAbsorbance.
```

The document is rendered from the parsed steps, so it needs no target, no database and no compile. A composite
is shown as written, not as the steps it expands to, because its expansion depends on the state at compile
time. A step whose type is not registered or whose parameters do not parse is shown generically and marked
`[invalid: reason]`.

`progress` adds the state of each step. It takes the `StepProgress` values that `step_progress` returns (a
vector, or a dictionary by step ID); the renderer does not read a database itself, and steps without an entry
show no state.

```julia
render_protocol(p; progress = step_progress(protocol_id))
```

### Templates

A step type supplies its template as a `render_step` method, or as the `render` keyword of
`FunctionStepType`: a function of the step, its parsed parameters and a `RenderContext`, returning a
`RenderedStep` (a sentence and optional detail lines). `render_loc`, `render_quantity` and `render_code` format
the parts. All 28 version 1 types have a template. A type without one is rendered generically as
`type (version n): name = value, ...`. `has_render_template` tells whether a type has its own, and
`render_protocol(p; strict = true)` throws for a type that does not, so a package can require templates.

## Protocols from recipes

A stock recipe describes how the lab prepares a stock in batches: the amounts of one batch, a final volume reached
with a diluent, other recipes as ingredients, and the steps that make it. A recipe is a physical procedure that the
lab carries out, so it belongs with protocols and with a lab's library. CHESSCore needs only the stock itself, which
[`add_stock!`](@extref CHESSCore :doc:`manual/stocks`) names.

Recipes are data files in a library package, one file in its `recipes/` directory for each recipe, so that the lab keeps
one shared definition that every script and protocol scales to the volume it needs. The file name is the recipe
name. Loading the library registers the recipe for `stock"..."`, so `stock"lb_1000mL"` is the recipe
`CHESSLibrary/library/recipes/lb_1000mL.toml`. Every recipe in a library is recalled by `stock"..."`, including recipes
that other recipes use as ingredients.

```toml
description = "Todd-Hewitt broth with yeast extract."

[final_volume]
diluent = "water"
volume = "350 mL"

[[ingredient]]
reagent = "thb"
amount = "12.95 g"

[[ingredient]]
reagent = "yeast_extract"
amount = "1.75 g"
```

The amounts are those of one batch. An ingredient is a reagent, with a mass (a volume for a liquid), or another
recipe, with a volume of the stock that recipe makes. A recipe states one of two things about its volume:

- Without `[final_volume]`, the batch is the amounts added.
- With `[final_volume]`, the stock is brought to `volume` with the liquid reagent `diluent`. The amount of diluent is
  not written. [`recipe_stock`](@extref CHESSCore.recipe_stock) adds the volume that the other ingredients leave, using
  [`volume_estimate`](@extref CHESSCore.volume_estimate).

[`recipe_stock`](@extref CHESSCore.recipe_stock) builds the [`Stock`](@extref CHESSCore.Stock) of a recipe, scaled by a number of batches or to a volume, and
[`recipe_amounts`](@extref CHESSCore.recipe_amounts) lists the amounts to add:

```julia-repl
julia> recipe = CHESSCore.lookup_entry(RecipeEntry, "thy_350mL");

julia> recipe_stock(recipe, 1u"L")
1.00 L Solution (3 reagent(s))
```

### Templates

A recipe that needs special handling lists the steps that make it, in order, as `[[template]]` entries. A step names
the type of a step (see [Step types](step-types.md)) and the ingredients it adds. It never carries an amount, which the
recipe gives once. A step can carry a `note` for the technician, and `[template.params]` for the step type's other
parameters.

```toml
[[template]]
step = "make_solution"
ingredients = ["thb", "agar"]
note = "Stir while heating."

[[template]]
step = "autoclave"
[template.params]
temperature = "121 °C"
pressure = "1.1 atm"
time = "20 minute"
```

Every ingredient must be added by some step, and a step names only ingredients of the recipe. [`recipe_problems`](@extref CHESSCore.recipe_problems)
lists the faults of a template, and `check_library` rejects a library with a recipe that has any. A recipe without a
template needs no handling beyond adding the ingredients in order and bringing the stock to volume.

### Making a protocol

A recipe holds the amounts of one batch, so a protocol for making the stock is
generated from it. [`recipe_protocol`](@ref) takes a recipe and a batch, either a number of batches or the volume of
stock wanted, and returns a [`Protocol`](@ref) with every amount scaled to the batch:

```julia
julia> p = recipe_protocol("thy_350mL", 1u"L");

julia> [(s.type, get(s.params, "source", "")) for s in p.steps]
3-element Vector{Tuple{String, String}}:
 ("weigh_in", "thb")
 ("weigh_in", "yeast_extract")
 ("bring_to_volume", "")
```

The protocol declares a role for the vessel (`vessel`), for each ingredient and for the diluent. Each is bound to a
well when the protocol is compiled. A recipe with no template adds its ingredients in the order listed and brings the
stock to volume. The steps of a recipe's template become protocol steps, and the amounts are filled in from the recipe.
