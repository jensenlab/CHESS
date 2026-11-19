# Protocols

```@meta
DocTestSetup = :(using CHESS, CHESSProtocols)
```

`CHESSProtocols` holds protocols: documents written at the level of a technician's steps, such as
"dilute stock A into plate 3". A protocol is the source of truth. It is a JSON file, and the compiler
turns its steps into instructions, the operations CHESS can plan and record. This page covers the file
format, step types and their registry, lowering targets, and validation. The compiler core uses
`CHESSCore` only and needs no database.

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

Step types are registered by name and version in a registry. [`register_step_type!`](@ref) raises
[`DuplicateRegistrationError`](@ref) when a name and version are taken. A change to what a type does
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

A [`MemoryTarget`](@ref) is built from a dictionary of role names to `CHESSCore` locations. It applies
each instruction to those locations, so they end in the planned state, and keeps the ordered
[`instructions`](@ref) and the [`trace`](@ref). A [`FileTarget`](@ref) does the same and also writes a
JSON record: a header with the protocol hash, the step types and versions used and a description of
the start state, followed by the ordered instructions with their kind, arguments, step ID and
composite path. The record is a preview and an archive; importing it into a database compiles the
protocol again against that database's state.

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
