"""
    DatabaseTarget(experiment_id; roles, name=nothing, sequence_id=nothing, time=nothing, enforce=true, revises=nothing)

A [`LoweringTarget`](@ref) for a CHESS database: it reconstructs the locations bound to the roles as of
a ledger position, including the planned operations of every protocol enforced at that position (so a
stage compiles against the planned state its predecessors leave), applies instructions to them in
memory, and [`commit!`](@ref) then uploads the compiled instructions as a new protocol of experiment
`experiment_id`, one encumbrance per instruction, in a single `upload_group` transaction.

- `roles` maps role names to a location ID or a `Location` (only its ID is used; the object is not
  changed).
- `name` is the database protocol name; by default `"<protocol name> r<revision>"`, since a protocol
  name is unique within an experiment and each revision is its own database protocol.
- `sequence_id` and `time` are the ledger position the state is reconstructed at; they default to the
  newest position and the current time when the target is built, and are part of the
  [`target_stamp`](@ref), so the same inputs give the same encumbrances.
- `enforce=false` uploads the protocol without enforcing it.
- `revises` is the database protocol ID of an earlier revision of the same protocol in the same experiment.
  `roles`, `sequence_id` and `time` then default to the ones the earlier compile was stamped with, so the
  new revision plans from the same start state as the one it replaces (the earlier revision's own planned
  operations are not in that state, since it was committed after that position). [`commit!`](@ref) then
  carries completed steps over and switches the earlier revision off; see [`commit!`](@ref).

Completion of an instruction comes from the ledger (`completion_source` is `:ledger`). The database
target needs `CHESSDatabase`: load it (`using CHESSDatabase`) to enable the package extension that
builds and commits it. The compiler core does not use it.
"""
struct DatabaseTarget <: LoweringTarget
    experiment_id::Int
    name::Union{String,Nothing}
    role_ids::Dict{String,Int}
    sequence_id::Int
    time::DateTime
    enforce::Bool
    state::MemoryTarget
    revises::Union{Int,Nothing}
end

resolve_role(t::DatabaseTarget, role::AbstractString, path::AbstractVector = String[]) = resolve_role(t.state, role, path)
start_state(t::DatabaseTarget) = start_state(t.state)
accept!(t::DatabaseTarget, instr::Instruction) = accept!(t.state, instr)
record_trace!(t::DatabaseTarget, index::Integer, source::SourceRef) = record_trace!(t.state, index, source)
completion_source(::DatabaseTarget) = :ledger
instructions(t::DatabaseTarget) = instructions(t.state)
trace(t::DatabaseTarget) = trace(t.state)

target_stamp(t::DatabaseTarget) = Dict{String,Any}(
    "target" => "database",
    "experiment_id" => t.experiment_id,
    "name" => t.name,
    "sequence_id" => t.sequence_id,
    "time" => string(t.time),
    "enforce" => t.enforce,
    "revises" => t.revises,
    "binding" => Dict{String,Any}(k => v for (k, v) in t.role_ids),
)

"""
    CommitRecord

What [`commit!`](@ref) returns: the database ID and name of the new protocol, the encumbrance ID of every
instruction in the order of [`instructions`](@ref) (`encumbrance_ids[i]` belongs to instruction `i`, and
`trace(target)[i]` names its step), and the [`CompileStamp`](@ref) of the compile. `revises` is the protocol
this commit replaced (`nothing` for a first revision) and `carried_over` the IDs of the steps whose completion
was carried over from it.
"""
struct CommitRecord
    protocol_id::Int
    protocol_name::String
    encumbrance_ids::Vector{Int}
    stamp::CompileStamp
    revises::Union{Int,Nothing}
    carried_over::Vector{String}
end

"""
    commit!(c::Compilation; file_path=nothing) -> CommitRecord
    commit!(target, c::Compilation; file_path=nothing) -> CommitRecord

Upload a successful [`Compilation`](@ref) through its target. Only a target that stores compiles
([`DatabaseTarget`](@ref)) supports it. Throws `ArgumentError` if `c` has errors or did not run through
the lower pass, so a compile with errors never reaches a database.

The database target also stores the trace in one transaction with the protocol: the protocol's name, revision,
file hash, `file_path` (the path of the protocol file relative to the protocols folder, if given) and compile
stamp, the content hash of every step, and for every step the encumbrances of its instructions. When the
target was built with `revises`, the commit also switches the earlier revision off (unless the new protocol is
not enforced) and gives each step that has the same ID and content hash as in the earlier revision the same
completions, ledger entries and manual mark, step by step and instruction by instruction. Throws
`ArgumentError` if the earlier protocol is in another experiment, has another base name or has a revision
number that is not lower.
"""
function commit!(c::Compilation; kwargs...)
    succeeded(c) || throw(ArgumentError("only a compile that ran through the lower pass without errors can be committed " *
        "($(length(c.diagnostics)) errors, stopped after $(c.stop_after))"))
    return commit!(c.target, c; kwargs...)
end
commit!(t::LoweringTarget, c::Compilation; kwargs...) = throw(ArgumentError("$(nameof(typeof(t))) does not store compiles"))

function _register_database_target_hint()
    if isdefined(Base.Experimental, :register_error_hint)
        Base.Experimental.register_error_hint(MethodError) do io, exc, argtypes, kwargs
            if exc.f === DatabaseTarget && isnothing(Base.get_extension(CHESSProtocols, :CHESSProtocolsCHESSDatabaseExt))
                print(io, "\nThe database target needs CHESSDatabase: run `using CHESSDatabase` first.")
            end
        end
    end
end
