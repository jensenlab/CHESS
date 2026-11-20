# The trace of a compile: for each protocol step, which instructions it produced and a hash of its resolved
# content. The database stores these (see the CHESSDatabase extension); nothing here uses a database.

"""
    StepTrace(step_id, position, type, content_hash, instructions)

What a compile produced for one protocol step: its `step_id`, its 1-based `position` in the protocol, its
`type` (`"name@version"`), the [`step_content_hash`](@ref) of its resolved content and the indices of its
instructions in [`instructions`](@ref) order (empty for a step that emits none, such as a hold).
"""
struct StepTrace
    step_id::String
    position::Int
    type::String
    content_hash::String
    instructions::Vector{Int}
end

function _leaf_indices!(out::Vector{Int}, rec::StepRecord)
    isempty(rec.children) ? append!(out, rec.emitted) : foreach(c -> _leaf_indices!(out, c), rec.children)
    return out
end

# an instruction argument as it enters the content hash: a location reference carries the location it is bound to
_hash_arg(x::LocRef, binding) = string(locref_string(x), "@", get(binding, x.role, ""))
_hash_arg(x::Unitful.AbstractQuantity, binding) = string(x)
_hash_arg(x::AbstractDict, binding) = Dict{String,Any}(string(k) => _hash_arg(v, binding) for (k, v) in x)
_hash_arg(x::AbstractVector, binding) = Any[_hash_arg(v, binding) for v in x]
_hash_arg(x::Union{Real,AbstractString,Symbol,Nothing}, binding) = x
_hash_arg(x, binding) = string(x) # reagents, read kinds, organisms: their printed form

"""
    step_content_hash(step::Step, instructions, binding=Dict()) -> String

SHA-256 (hex) of a step's resolved content: the step as written, and the instructions it compiled to with
every location reference followed by the location its role is bound to (`binding`, role name to location
ID). Two compiles give a step the same hash when it asks for the same thing and compiles to the same
operations on the same locations, so a revision can tell an unchanged step from a changed one even when an
earlier step changed the state it works against.
"""
function step_content_hash(step::Step, instrs::AbstractVector{Instruction}, binding::AbstractDict = Dict{String,Any}())
    d = Dict{String,Any}(
        "step" => Dict{String,Any}("id" => step.id, "type" => step.type, "version" => step.version, "params" => step.params),
        "instructions" => Any[Dict{String,Any}("kind" => String(i.kind), "args" => _hash_arg(i.args, binding)) for i in instrs],
    )
    return bytes2hex(sha256(canonical_json(d)))
end

"""
    step_traces(c::Compilation) -> Vector{StepTrace}

The [`StepTrace`](@ref) of every protocol step of `c`, in protocol order. A step that failed has no
instructions; commit only a compile that [`succeeded`](@ref).
"""
function step_traces(c::Compilation)
    instrs = instructions(c.target)
    binding = get(c.stamp.target, "binding", Dict{String,Any}())
    out = StepTrace[]
    for (k, rec) in enumerate(c.steps)
        idx = sort!(_leaf_indices!(Int[], rec))
        push!(out, StepTrace(rec.step.id, k, rec.type, step_content_hash(rec.step, instrs[idx], binding), idx))
    end
    return out
end

"""
    stamp_dict(s::CompileStamp) -> Dict{String,Any}

The JSON-level content of a [`CompileStamp`](@ref).
"""
stamp_dict(s::CompileStamp) = Dict{String,Any}(
    "protocol_name" => s.protocol_name,
    "protocol_revision" => s.protocol_revision,
    "protocol_hash" => s.protocol_hash,
    "step_types" => s.step_types,
    "target" => s.target,
)

"""
    StepProgress(step_id, position, total, done, marked, state)

The progress of one step of a compiled protocol: `total` instructions of which `done` are complete, whether
a person marked the step done (`marked`), and `state`, one of `:not_started`, `:partial` or `:done`. See
[`progress_state`](@ref).
"""
struct StepProgress
    step_id::String
    position::Int
    total::Int
    done::Int
    marked::Bool
    state::Symbol
end

"""
    progress_state(done, total, marked=false) -> Symbol

The state of a step from its instructions: `:done` when every instruction is complete, `:partial` when some
are, `:not_started` when none are. A step with no instructions (a hold, a manual step) is `:done` when it is
`marked` and `:not_started` otherwise. A mark on a step with instructions does not change its state.
"""
function progress_state(done::Integer, total::Integer, marked::Bool = false)
    total == 0 && return marked ? :done : :not_started
    done >= total && return :done
    return done > 0 ? :partial : :not_started
end

"""
    step_progress(protocol_id; sequence_id, time) -> Vector{StepProgress}

Progress of every step of the database protocol `protocol_id`, as of a ledger position (default: now). An
instruction is complete when a ledger entry that is not voided completes its encumbrance, or a real read
completes it by order (planned reads). Needs `CHESSDatabase`.
"""
function step_progress end

"""
    mark_step_done!(protocol_id, step_id; user="", time=now(), done=true)

Record that a person did the step `step_id` of database protocol `protocol_id` (`done=false` withdraws an
earlier mark). Only a step with no instructions can be marked. Marks are appended, so the history is kept and
the newest mark as of a time decides. Needs `CHESSDatabase`.
"""
function mark_step_done! end

"""
    protocol_trace(protocol_id) -> Vector{NamedTuple}

The stored trace of database protocol `protocol_id`: one entry per step in protocol order with its
`step_id`, `type`, `content_hash` and the `encumbrance_ids` and composite `paths` of its instructions.
Needs `CHESSDatabase`.
"""
function protocol_trace end

"""
    protocol_compile(protocol_id) -> Union{NamedTuple,Nothing}

What the database stored for the compile of `protocol_id`: `base_name`, `revision`, `file_hash`, `file_path`,
`stamp` (the [`stamp_dict`](@ref) form), `revises` (the protocol ID of the revision it replaced, or
`nothing`) and `compiled_at`. `nothing` if the protocol was not committed by `commit!`. Needs `CHESSDatabase`.
"""
function protocol_compile end

"""
    protocol_revisions(experiment_id, base_name) -> Vector{NamedTuple}

The committed revisions of protocol `base_name` in the experiment, oldest first, each with `protocol_id`,
`name`, `revision`, `file_hash` and `enforced`. Needs `CHESSDatabase`.
"""
function protocol_revisions end

"""
    file_matches(protocol_id, protocol::Protocol) -> Bool

`true` if `protocol` has the content hash stored for database protocol `protocol_id`, so a file that no
longer matches the compile it was stamped with is detected. Needs `CHESSDatabase`.
"""
function file_matches end

"""
    protocol_dependencies(protocol_id) -> Vector{NamedTuple}

The edges that make database protocol `protocol_id` follow other protocols: one entry per predecessor with
its `predecessor` base name and `kind` (`"after"`). Stored by base name in the experiment, so every
revision of a protocol shares them. Needs `CHESSDatabase`.
"""
function protocol_dependencies end

"""
    execution_gate(protocol_id; sequence_id, time) -> NamedTuple

Whether executing database protocol `protocol_id` is blocked: `blocked` and `waiting_on`, the base names of
the predecessors that are not complete. A predecessor is complete when its newest committed revision exists
and every step of it is `:done` ([`step_progress`](@ref)). A predecessor that was never committed counts as
not complete. The gate only reports; compiling and recording operations are never refused. Needs `CHESSDatabase`.
"""
function execution_gate end
