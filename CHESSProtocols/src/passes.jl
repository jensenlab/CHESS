const MAX_EXPANSION_DEPTH = 16

"""
    StepContext

What a step type's pass methods receive besides their input: the `protocol`, the `target`
(`nothing` during validation), the `diagnostics` being collected, the current `step`, its composite
`path` and `types`, and the current `pass`. Use [`report!`](@ref), [`resolve_ref`](@ref), [`emit!`](@ref)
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
    emitted::Vector{Int}
end
StepContext(p, target, diag, step, path, types, pass) =
    StepContext(p, target, diag, step, path, types, pass, Int[])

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
    resolve_ref(ctx, ref::LocRef) -> Location

Resolve `ref` against the compile's target ([`resolve_role`](@ref)). Throws [`RoleError`](@ref) if the
role is unbound or the path matches nothing or several locations.
"""
function resolve_ref(ctx::StepContext, ref::LocRef)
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
    push!(ctx.emitted, idx)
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

const PASSES = (:parse, :bind, :expand, :verify, :lower)

"""
    StepRecord

What the compiler kept of one step: the intermediate form after each pass. `step` is the [`Step`](@ref)
(a child step has the ID the compiler gave it), `path` the chain of step IDs from the protocol step down
to it, `type` its `"name@version"`, `passes` the passes it completed in order, and `failed` the pass
that rejected it (`nothing` if none did). `parsed` and `bound` are the results of the parse and bind
passes, `children` the records of the steps its expansion produced (empty for a leaf) and `emitted` the
indices of the instructions it sent to the target (leaves only).
"""
mutable struct StepRecord
    step::Step
    path::Vector{String}
    type::String
    type_found::Bool
    passes::Vector{Symbol}
    failed::Union{Symbol,Nothing}
    parsed::Any
    bound::Any
    children::Vector{StepRecord}
    emitted::Vector{Int}
end
StepRecord(step, path, type) = StepRecord(step, path, type, false, Symbol[], nothing, nothing, nothing, StepRecord[], Int[])

"""
    CompileStamp

What a compile is stamped with: the protocol's name, revision and [`protocol_hash`](@ref), the
`"name@version"` of every step type the compile used (composites and the steps they expanded to), and
the `target` stamp ([`target_stamp`](@ref)). Compiling again with the same protocol, step-type versions
and target stamp gives the same instructions; an old compile is never regenerated from a newer step type.
"""
struct CompileStamp
    protocol_name::String
    protocol_revision::Int
    protocol_hash::String
    step_types::Vector{String}
    target::Dict{String,Any}
end

Base.:(==)(a::CompileStamp, b::CompileStamp) = a.protocol_name == b.protocol_name &&
    a.protocol_revision == b.protocol_revision && a.protocol_hash == b.protocol_hash &&
    a.step_types == b.step_types && a.target == b.target

"""
    Compilation

The result of [`compile`](@ref): the `protocol`, the `target`, the `diagnostics`, one [`StepRecord`](@ref)
per protocol step in `steps`, the pass the compile `stop_after` and the [`CompileStamp`](@ref) in
`stamp`. [`succeeded`](@ref) says whether it compiled without errors through the lower pass.
"""
struct Compilation
    protocol::Protocol
    target::LoweringTarget
    diagnostics::Diagnostics
    steps::Vector{StepRecord}
    stop_after::Symbol
    stamp::CompileStamp
end

"""
    succeeded(c::Compilation) -> Bool

`true` if `c` collected no errors and ran through the lower pass.
"""
succeeded(c::Compilation) = isempty(c.diagnostics) && c.stop_after === :lower

function Base.show(io::IO, c::Compilation)
    print(io, "Compilation(", c.protocol.name, " r", c.protocol.revision, ", ", length(c.steps), " steps, ",
          length(c.diagnostics), " errors, through ", c.stop_after, ")")
end

function _run_step!(p, target, diag, step, path, types, depth, stop_after, records)
    rec = StepRecord(step, path, last(types))
    push!(records, rec)
    ctx, st = _lookup(p, target, diag, step, path, types, :validate)
    isnothing(st) && (rec.failed = :validate; return)
    rec.type_found = true
    function run(pass, f)
        ok, v = _run_pass(f, ctx, pass)
        ok ? push!(rec.passes, pass) : (rec.failed = pass)
        return ok, v
    end
    ok, rec.parsed = run(:parse, () -> parse_step(st, step, ctx))
    (ok && stop_after !== :parse) || return
    ok, rec.bound = run(:bind, () -> bind_step(st, rec.parsed, ctx))
    (ok && stop_after !== :bind) || return
    ok, children = run(:expand, () -> expand_step(st, rec.bound, ctx))
    ok || return
    function descend()
        if depth >= MAX_EXPANSION_DEPTH
            ctx.pass = :expand
            rec.failed = :expand
            report!(ctx, "composite expansion is nested deeper than $MAX_EXPANSION_DEPTH levels")
            return
        end
        for (k, c) in enumerate(children)
            child = Step(string(step.id, ".", k), c.type, c.version, c.params)
            _run_step!(p, target, diag, child, vcat(path, child.id), vcat(types, _typename(child)), depth + 1,
                       stop_after, rec.children)
        end
    end
    if stop_after === :expand
        isnothing(children) || descend()
        return
    end
    ok, _ = run(:verify, () -> verify_step(st, rec.bound, ctx))
    ok || return
    if isnothing(children)
        stop_after === :verify && return
        ctx.emitted = rec.emitted
        run(:lower, () -> lower_step(st, rec.bound, ctx))
    else
        descend()
    end
    return
end

function _collect_types!(set, records)
    for r in records
        r.type_found && push!(set, r.type)
        _collect_types!(set, r.children)
    end
    return set
end

"""
    compile(p::Protocol, target::LoweringTarget; stop_after=:lower) -> Compilation

Run `p` through the passes parse, bind, expand, verify and lower against `target`, step by step in order,
and collect every error with its step ID and composite path. A step that fails a pass skips its remaining
passes and the run continues with the next step, so one run reports every problem that does not depend
on a failed step.

Each step that succeeds sends its instructions to `target`, so later steps see the state left by earlier
ones, and the compiler keeps the intermediate form of every step after every pass as a
[`StepRecord`](@ref) tree. The result carries the [`CompileStamp`](@ref) of the step-type versions used.

`stop_after` (one of `:parse`, `:bind`, `:expand`, `:verify`, `:lower`) ends each step after that pass.
Passes before `:lower` send nothing to the target, so every step then sees the start state; run with
`stop_after = :lower` against a [`MemoryTarget`](@ref) to check a protocol against the state it builds up.
The compiler core uses no database. Uploading a compile to a database is [`commit!`](@ref).
"""
function compile(p::Protocol, target::LoweringTarget; stop_after::Symbol = :lower)
    stop_after in PASSES || throw(ArgumentError("stop_after must be one of $(join(repr.(PASSES), ", ")), got $(repr(stop_after))"))
    diag = Diagnostics()
    records = StepRecord[]
    seen = Set{String}()
    for step in p.steps
        if isempty(step.id) || step.id in seen
            report!(diag, step.id, [step.id], :validate, isempty(step.id) ? "a step has an empty ID" : "step ID \"$(step.id)\" is used more than once")
            continue
        end
        push!(seen, step.id)
        _run_step!(p, target, diag, step, [step.id], [_typename(step)], 0, stop_after, records)
    end
    stamp = CompileStamp(p.name, p.revision, protocol_hash(p), sort!(collect(_collect_types!(Set{String}(), records))),
                         target_stamp(target))
    return Compilation(p, target, diag, records, stop_after, stamp)
end

"""
    dry_run(p::Protocol, target::LoweringTarget) -> Diagnostics

[`compile`](@ref) `p` against `target` and return the [`Diagnostics`](@ref). With a
[`MemoryTarget`](@ref) the supplied objects are left in the planned state.
"""
dry_run(p::Protocol, target::LoweringTarget) = compile(p, target).diagnostics
