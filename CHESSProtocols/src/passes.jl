const MAX_EXPANSION_DEPTH = 16

"""
    StepContext

What a step type's pass methods receive besides their input: the `protocol`, the `target`
(`nothing` during validation), the `diagnostics` being collected, the current `step`, its composite
`path` and `types`, and the current `pass`. Use [`report!`](@ref), [`resolve`](@ref), [`emit!`](@ref)
and [`require_role!`](@ref) rather than the fields.
"""
mutable struct StepContext
    protocol::Protocol
    target::Union{LoweringTarget,Nothing}
    diagnostics::Diagnostics
    step::Step
    path::Vector{String}
    types::Vector{String}
    pass::Symbol
end

report!(ctx::StepContext, message::AbstractString) =
    report!(ctx.diagnostics, first(ctx.path), ctx.path, ctx.pass, message)

"""
    require_role!(ctx, ref)

Throw [`StepError`](@ref) unless the role of `ref` (a [`LocRef`](@ref)) is declared by the protocol.
"""
function require_role!(ctx::StepContext, ref::LocRef)
    any(r -> r.name == ref.role, ctx.protocol.roles) ||
        throw(StepError("role \"$(ref.role)\" is not declared by protocol \"$(ctx.protocol.name)\""))
    return ref
end

"""
    resolve(ctx, ref::LocRef) -> Location

Resolve `ref` against the compile's target ([`resolve_role`](@ref)). Throws [`RoleError`](@ref) if the
role is unbound or the path matches nothing or several locations.
"""
function resolve(ctx::StepContext, ref::LocRef)
    isnothing(ctx.target) && throw(StepError("no target is available in the $(ctx.pass) pass"))
    return resolve_role(ctx.target, ref.role, ref.path)
end

"""
    emit!(ctx, kind; args...) -> Int

From `lower_step`: send an instruction to the target and record the trace to the current step. Returns
the instruction's index.
"""
function emit!(ctx::StepContext, kind::Symbol; args...)
    ctx.pass === :lower || throw(StepError("instructions can only be emitted in the lower pass"))
    isnothing(ctx.target) && throw(StepError("no target to emit to"))
    idx = accept!(ctx.target, Instruction(kind; args...))
    record_trace!(ctx.target, idx, SourceRef(first(ctx.path), copy(ctx.path), copy(ctx.types)))
    return idx
end

# Run `f` as `pass`. A thrown error becomes a diagnostic; the pass fails if it threw or reported.
function _run_pass(f, ctx::StepContext, pass::Symbol)
    ctx.pass = pass
    before = length(ctx.diagnostics)
    try
        v = f()
        return (length(ctx.diagnostics) == before, v)
    catch e
        e isa InterruptException && rethrow()
        report!(ctx, e isa StepError ? e.msg : sprint(showerror, e))
        return (false, nothing)
    end
end

_typename(s::Step) = string(s.type, "@", s.version)

function _lookup(p, target, diag, step, path, types, pass)
    ctx = StepContext(p, target, diag, step, path, types, pass)
    ok, st = _run_pass(ctx, pass) do
        try
            get_step_type(step.type, step.version)
        catch e
            e isa ArgumentError ? throw(StepError(e.msg)) : rethrow()
        end
    end
    return ok ? (ctx, st) : (ctx, nothing)
end

function _validate_step!(p, diag, step)
    path = [step.id]
    types = [_typename(step)]
    ctx, st = _lookup(p, nothing, diag, step, path, types, :validate)
    isnothing(st) && return
    _run_pass(() -> parse_step(st, step, ctx), ctx, :parse)
    return
end

"""
    validate_protocol(p::Protocol) -> Diagnostics

Check `p` against the registered step types without compiling: step IDs are nonempty and unique, role
names are nonempty and unique, every step's type and version is registered, and every step passes its
type's parse pass. All errors are collected. Composite steps are not expanded, since that needs a state.
"""
function validate_protocol(p::Protocol)
    diag = Diagnostics()
    p.revision >= 1 || report!(diag, "", String[], :validate, "revision must be a positive integer, got $(p.revision)")
    seen_roles = Set{String}()
    for r in p.roles
        isempty(r.name) && report!(diag, "", String[], :validate, "a role has an empty name")
        r.name in seen_roles && report!(diag, "", String[], :validate, "role \"$(r.name)\" is declared more than once")
        occursin('/', r.name) && report!(diag, "", String[], :validate, "role \"$(r.name)\" must not contain \"/\"")
        push!(seen_roles, r.name)
    end
    seen = Set{String}()
    for step in p.steps
        if isempty(step.id)
            report!(diag, "", String[], :validate, "a step of type \"$(step.type)\" has an empty ID")
            continue
        end
        step.id in seen && report!(diag, step.id, [step.id], :validate, "step ID \"$(step.id)\" is used more than once")
        push!(seen, step.id)
        _validate_step!(p, diag, step)
    end
    return diag
end

function _run_step!(p, target, diag, step, path, types, depth)
    ctx, st = _lookup(p, target, diag, step, path, types, :validate)
    isnothing(st) && return
    ok, parsed = _run_pass(() -> parse_step(st, step, ctx), ctx, :parse)
    ok || return
    ok, bound = _run_pass(() -> bind_step(st, parsed, ctx), ctx, :bind)
    ok || return
    ok, children = _run_pass(() -> expand_step(st, bound, ctx), ctx, :expand)
    ok || return
    ok, _ = _run_pass(() -> verify_step(st, bound, ctx), ctx, :verify)
    ok || return
    if isnothing(children)
        _run_pass(() -> lower_step(st, bound, ctx), ctx, :lower)
        return
    end
    if depth >= MAX_EXPANSION_DEPTH
        ctx.pass = :expand
        report!(ctx, "composite expansion is nested deeper than $MAX_EXPANSION_DEPTH levels")
        return
    end
    for (k, c) in enumerate(children)
        child = Step(string(step.id, ".", k), c.type, c.version, c.params)
        _run_step!(p, target, diag, child, vcat(path, child.id), vcat(types, _typename(child)), depth + 1)
    end
    return
end

"""
    dry_run(p::Protocol, target::LoweringTarget) -> Diagnostics

Run `p` through all passes (parse, bind, expand, verify, lower) against `target`, step by step in
order, and collect every error with its step ID and composite path. A step that fails a pass skips its
remaining passes and the run continues with the next step, so one run reports every problem that does
not depend on a failed step. Instructions of the steps that succeed are accepted by the target, so
later steps see the planned state; with a [`MemoryTarget`](@ref) the supplied objects are left in that
state. The compiler core uses no database.
"""
function dry_run(p::Protocol, target::LoweringTarget)
    diag = Diagnostics()
    seen = Set{String}()
    for step in p.steps
        if isempty(step.id) || step.id in seen
            report!(diag, step.id, [step.id], :validate, isempty(step.id) ? "a step has an empty ID" : "step ID \"$(step.id)\" is used more than once")
            continue
        end
        push!(seen, step.id)
        _run_step!(p, target, diag, step, [step.id], [_typename(step)], 0)
    end
    return diag
end
