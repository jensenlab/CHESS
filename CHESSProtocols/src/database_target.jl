"""
    DatabaseTarget(experiment_id; roles, name=nothing, sequence_id=nothing, time=nothing, enforce=true)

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
    "binding" => Dict{String,Any}(k => v for (k, v) in t.role_ids),
)

"""
    CommitRecord

What [`commit!`](@ref) returns: the database ID and name of the new protocol, the encumbrance ID of every
instruction in the order of [`instructions`](@ref) (`encumbrance_ids[i]` belongs to instruction `i`, and
`trace(target)[i]` names its step), and the [`CompileStamp`](@ref) of the compile.
"""
struct CommitRecord
    protocol_id::Int
    protocol_name::String
    encumbrance_ids::Vector{Int}
    stamp::CompileStamp
end

"""
    commit!(c::Compilation) -> CommitRecord
    commit!(target, c::Compilation) -> CommitRecord

Upload a successful [`Compilation`](@ref) through its target. Only a target that stores compiles
([`DatabaseTarget`](@ref)) supports it. Throws `ArgumentError` if `c` has errors or did not run through
the lower pass, so a compile with errors never reaches a database.
"""
function commit!(c::Compilation)
    succeeded(c) || throw(ArgumentError("only a compile that ran through the lower pass without errors can be committed " *
        "($(length(c.diagnostics)) errors, stopped after $(c.stop_after))"))
    return commit!(c.target, c)
end
commit!(t::LoweringTarget, c::Compilation) = throw(ArgumentError("$(nameof(typeof(t))) does not store compiles"))

function _register_database_target_hint()
    if isdefined(Base.Experimental, :register_error_hint)
        Base.Experimental.register_error_hint(MethodError) do io, exc, argtypes, kwargs
            if exc.f === DatabaseTarget && isnothing(Base.get_extension(CHESSProtocols, :CHESSProtocolsCHESSDatabaseExt))
                print(io, "\nThe database target needs CHESSDatabase: run `using CHESSDatabase` first.")
            end
        end
    end
end
