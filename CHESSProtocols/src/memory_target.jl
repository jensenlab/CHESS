"""
    MemoryTarget(roles::AbstractDict)

A [`LoweringTarget`](@ref) over supplied CHESSCore objects. `roles` maps role names to the root
`Location` each is bound to (for example from `build_location`). Accepted instructions are applied to
those objects in order, so the objects end in the planned state, and the ordered instruction list and
trace are kept. It has no completion source.

Every kind of [`instruction_operation`](@ref) is accepted. A planned read (`:plan_read`) changes nothing
in memory.
"""
struct MemoryTarget <: LoweringTarget
    roles::Dict{String,Location}
    instrs::Vector{Instruction}
    traces::Vector{Union{SourceRef,Nothing}}
end
MemoryTarget(roles::AbstractDict) =
    MemoryTarget(Dict{String,Location}(String(k) => v for (k, v) in roles), Instruction[], Union{SourceRef,Nothing}[])

function resolve_role(t::MemoryTarget, role::AbstractString, path::AbstractVector = String[])
    loc = get(t.roles, String(role), nothing)
    isnothing(loc) && throw(RoleError("role \"$role\" is not bound to a location"))
    walked = String[role]
    for seg in path
        matches = children_named(loc, seg)
        where_ = join(vcat(walked, seg), "/")
        isempty(matches) && throw(RoleError("no location named \"$seg\" under \"$(join(walked, "/"))\" (reference \"$where_\")"))
        length(matches) > 1 && throw(RoleError("\"$seg\" is ambiguous under \"$(join(walked, "/"))\": $(length(matches)) locations match"))
        loc = only(matches)
        push!(walked, seg)
    end
    return loc
end

start_state(t::MemoryTarget) = t.roles
completion_source(::MemoryTarget) = nothing
instructions(t::MemoryTarget) = t.instrs
trace(t::MemoryTarget) = t.traces

_loc(t, x) = (r = parse_locref(x); resolve_role(t, r.role, r.path))

function accept!(t::MemoryTarget, instr::Instruction)
    fun, args, kw = instruction_operation(instr, x -> _loc(t, x))
    fun === :plan_read || fun(args...; kw...)
    push!(t.instrs, instr)
    push!(t.traces, nothing)
    return length(t.instrs)
end

function record_trace!(t::MemoryTarget, index::Integer, source::SourceRef)
    1 <= index <= length(t.instrs) || throw(BoundsError(t.instrs, index))
    t.traces[index] = source
    return nothing
end
