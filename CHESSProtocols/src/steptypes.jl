"""
    abstract type StepType

A versioned step type. The protocol compiler drives each step through five passes, and a step type
defines one method per pass; each method has a default, so a type defines only the passes it needs.
Every pass method takes the step type, the previous pass's result and a [`StepContext`](@ref), and
rejects a step by throwing [`StepError`](@ref) (or by calling [`report!`](@ref)).

| Pass | Method | Input | Result | Default |
|:--|:--|:--|:--|:--|
| parse | `parse_step(st, step, ctx)` | the [`Step`](@ref) | parsed parameters | `step.params` |
| bind | `bind_step(st, parsed, ctx)` | parsed | bound step (roles resolved) | `parsed` |
| expand | `expand_step(st, bound, ctx)` | bound | `nothing` (a leaf) or a vector of child steps | `nothing` |
| verify | `verify_step(st, bound, ctx)` | bound | nothing | no checks |
| lower | `lower_step(st, bound, ctx)` | bound | nothing; calls [`emit!`](@ref) | emits nothing |

A step type with no expansion is a primitive; one whose `expand_step` returns child steps (see
[`child_step`](@ref)) is a composite. Both are the same kind of object. `verify_step` runs after
`expand_step` for every step; `lower_step` runs for leaves only.

A subtype supplies [`step_type_name`](@ref) and [`step_type_version`](@ref). Nothing in the interface
assumes the type is written as Julia methods: [`FunctionStepType`](@ref) holds the passes as stored
functions, and any other backend (for example one built from data) can be another subtype.
"""
abstract type StepType end

"""
    step_type_name(st::StepType) -> String
"""
function step_type_name end

"""
    step_type_version(st::StepType) -> Int

The version of `st`. A change in what a type does is a new version; versions are never edited in place.
"""
function step_type_version end

"""
    parse_step(st::StepType, step::Step, ctx::StepContext)

Parse pass: check `step.params` and return the parsed parameters. No target is needed, so this is the
only pass [`validate_protocol`](@ref) runs.
"""
parse_step(::StepType, step::Step, ctx) = step.params

"""
    bind_step(st::StepType, parsed, ctx::StepContext)

Bind pass: resolve role names to locations with [`resolve_ref`](@ref) and return the bound step. An
unbound role is an error.
"""
bind_step(::StepType, parsed, ctx) = parsed

"""
    expand_step(st::StepType, bound, ctx::StepContext)

Expand pass: return `nothing` for a primitive, or a vector of child steps built with
[`child_step`](@ref). The start state is available through `ctx`, so an expansion can depend on it.
"""
expand_step(::StepType, bound, ctx) = nothing

"""
    verify_step(st::StepType, bound, ctx::StepContext)

Verify pass: check that the step is possible in the state reached so far (capability, capacity,
sterility). Report every problem found.
"""
verify_step(::StepType, bound, ctx) = nothing

"""
    lower_step(st::StepType, bound, ctx::StepContext)

Lower pass: emit the instructions of a leaf step with [`emit!`](@ref).
"""
lower_step(::StepType, bound, ctx) = nothing

"""
    child_step(type, version=1; params...) -> Step

A step produced by `expand_step`. Its ID is assigned by the compiler (`"<parent id>.<k>"`).
"""
child_step(type::AbstractString, version::Integer = 1; params...) =
    Step("", type, version, Dict{String,Any}(string(k) => v for (k, v) in params))

"""
    FunctionStepType(name, version; parse, bind, expand, verify, lower, render)

A [`StepType`](@ref) whose passes are stored functions. Each keyword is `nothing` (use the default) or
a function: `parse(step, ctx)`, and `bind(x, ctx)`, `expand(x, ctx)`, `verify(x, ctx)`,
`lower(x, ctx)` for the later passes, and `render(step, x, rc)` for the document template (see
[`render_step`](@ref); without it the generic rendering is used). Useful for short definitions and for step types assembled from
something other than method definitions.
"""
struct FunctionStepType <: StepType
    name::String
    version::Int
    parse::Union{Function,Nothing}
    bind::Union{Function,Nothing}
    expand::Union{Function,Nothing}
    verify::Union{Function,Nothing}
    lower::Union{Function,Nothing}
    render::Union{Function,Nothing}
end
FunctionStepType(name::AbstractString, version::Integer = 1; parse = nothing, bind = nothing,
        expand = nothing, verify = nothing, lower = nothing, render = nothing) =
    FunctionStepType(String(name), Int(version), parse, bind, expand, verify, lower, render)

step_type_name(st::FunctionStepType) = st.name
step_type_version(st::FunctionStepType) = st.version
parse_step(st::FunctionStepType, step::Step, ctx) = isnothing(st.parse) ? step.params : st.parse(step, ctx)
bind_step(st::FunctionStepType, x, ctx) = isnothing(st.bind) ? x : st.bind(x, ctx)
expand_step(st::FunctionStepType, x, ctx) = isnothing(st.expand) ? nothing : st.expand(x, ctx)
verify_step(st::FunctionStepType, x, ctx) = isnothing(st.verify) ? nothing : st.verify(x, ctx)
lower_step(st::FunctionStepType, x, ctx) = isnothing(st.lower) ? nothing : st.lower(x, ctx)
