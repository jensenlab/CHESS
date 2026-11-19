"""
    LocRef(role, path=String[])

A reference to a location: a protocol role plus the names of the labware children to descend through,
for example `LocRef("plate3", ["B2"])`. A bare name is never a reference, because location names are
not unique (well names repeat across plates). In step parameters a reference is written
`"plate3/B2"` or `{"role": "plate3", "path": ["B2"]}`; see [`parse_locref`](@ref).
"""
struct LocRef
    role::String
    path::Vector{String}
end
LocRef(role::AbstractString, path::AbstractVector = String[]) = LocRef(String(role), String[String(x) for x in path])

"""
    locref_string(ref::LocRef) -> String

The `"role/seg/seg"` form of `ref`.
"""
locref_string(r::LocRef) = join(vcat(r.role, r.path), "/")
Base.show(io::IO, r::LocRef) = print(io, "LocRef(\"", locref_string(r), "\")")
Base.:(==)(a::LocRef, b::LocRef) = a.role == b.role && a.path == b.path

"""
    parse_locref(x) -> LocRef

Parse a location reference from a string (`"plate3/B2"`), a dictionary (`role`, optional `path`) or a
[`LocRef`](@ref). Throws [`StepError`](@ref) if `x` is none of these or has an empty role or segment.
"""
parse_locref(r::LocRef) = r
function parse_locref(s::AbstractString)
    parts = split(s, '/')
    any(isempty, parts) && throw(StepError("malformed location reference \"$s\""))
    return LocRef(parts[1], parts[2:end])
end
function parse_locref(d::AbstractDict)
    role = get(d, "role", nothing)
    role isa AbstractString && !isempty(role) || throw(StepError("a location reference needs a \"role\" string"))
    path = get(d, "path", String[])
    path isa AbstractVector && all(x -> x isa AbstractString && !isempty(x), path) ||
        throw(StepError("a location reference \"path\" must be a list of names"))
    return LocRef(role, path)
end
parse_locref(x) = throw(StepError("a location reference must be a string or an object, got $(typeof(x))"))

"""
    Instruction(kind, args)
    Instruction(kind; args...)

One compiled operation: a `kind` (`:transfer`, `:discard`, `:move`, ...) and its arguments, keyed by
name. Location arguments are [`LocRef`](@ref)s and quantities are Unitful quantities, so an
instruction means the same on every target.
"""
struct Instruction
    kind::Symbol
    args::Dict{String,Any}
end
Instruction(kind::Symbol; args...) = Instruction(kind, Dict{String,Any}(string(k) => v for (k, v) in args))
Base.:(==)(a::Instruction, b::Instruction) = a.kind == b.kind && a.args == b.args

"""
    SourceRef(step_id, path, types)

Where an instruction came from: the ID of the protocol step, the chain of step IDs from that step down
through composite expansions to the step that emitted it, and `types[i]`, the `"name@version"` of the
step type of `path[i]`.
"""
struct SourceRef
    step_id::String
    path::Vector{String}
    types::Vector{String}
end

"""
    abstract type LoweringTarget

What the lower stage compiles to. A target supplies five things, one function each; the compiler does
not know which target it has.

- [`resolve_role`](@ref): a role and labware path to a location, an error on ambiguity.
- [`start_state`](@ref): the state the compile works against.
- [`accept!`](@ref): take an instruction and return its index.
- [`record_trace!`](@ref): note which step (and composite path) an instruction came from.
- [`completion_source`](@ref): where completion of an instruction is known from, or `nothing`.

[`target_stamp`](@ref) optionally describes the state a compile ran against.
[`instructions`](@ref) and [`trace`](@ref) read back the ordered result. [`MemoryTarget`](@ref) and
[`FileTarget`](@ref) are provided, and [`DatabaseTarget`](@ref) when `CHESSDatabase` is loaded.
"""
abstract type LoweringTarget end

_unimplemented(f, t) = throw(ArgumentError("$(nameof(typeof(t))) does not implement $f"))

"""
    resolve_role(target, role, path=String[]) -> Location

The location `path` below the location bound to `role`. Throws [`RoleError`](@ref) if the role is
unbound, a path segment matches no child, or a segment matches several children.
"""
resolve_role(t::LoweringTarget, role, path = String[]) = _unimplemented(:resolve_role, t)

"""
    start_state(target)

The start state of the compile: for the memory and file targets, a `Dict` from role name to the bound
root location.
"""
start_state(t::LoweringTarget) = _unimplemented(:start_state, t)

"""
    accept!(target, instr::Instruction) -> Int

Take `instr` as the next instruction and return its 1-based index. A target that models state applies
the instruction; an instruction it cannot apply throws and is not recorded.
"""
accept!(t::LoweringTarget, instr::Instruction) = _unimplemented(:accept!, t)

"""
    record_trace!(target, index, source::SourceRef)

Record that instruction `index` came from `source`.
"""
record_trace!(t::LoweringTarget, index::Integer, source::SourceRef) = _unimplemented(:record_trace!, t)

"""
    completion_source(target) -> Union{Symbol,Nothing}

Where completion of instructions can be read from (`:ledger` for the database target), or `nothing`
if the target has none, in which case steps show as planned only.
"""
completion_source(t::LoweringTarget) = _unimplemented(:completion_source, t)

"""
    target_stamp(target) -> Dict{String,Any}

What identifies the state `target` compiles against, stored in the [`CompileStamp`](@ref) of a compile.
The default is empty; a database target returns its ledger position and role binding.
"""
target_stamp(t::LoweringTarget) = Dict{String,Any}()

"""
    instructions(target) -> Vector{Instruction}

The accepted instructions in order.
"""
instructions(t::LoweringTarget) = _unimplemented(:instructions, t)

"""
    trace(target) -> Vector{Union{SourceRef,Nothing}}

The [`SourceRef`](@ref) of each accepted instruction, in the same order (`nothing` if none was recorded).
"""
trace(t::LoweringTarget) = _unimplemented(:trace, t)
