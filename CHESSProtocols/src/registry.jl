"""
    const step_type_registry::Dict{Tuple{String,Int},StepType}

Every registered [`StepType`](@ref), keyed by `(name, version)`. Add to it with
[`register_step_type!`](@ref) and look types up with [`get_step_type`](@ref) rather than using it
directly.
"""
const step_type_registry = Dict{Tuple{String,Int},StepType}()

"""
    register_step_type!(st::StepType) -> StepType

Register `st` under its name and version. Raises [`DuplicateRegistrationError`](@ref) if that pair is
already registered; a changed type is a new version, never a replacement. The registry stores whatever
[`StepType`](@ref) it is given and does not look at how its passes are implemented.
"""
function register_step_type!(st::StepType)
    name = step_type_name(st)
    version = step_type_version(st)
    isempty(name) && throw(ArgumentError("a step type needs a nonempty name"))
    version >= 1 || throw(ArgumentError("step type version must be a positive integer, got $version"))
    haskey(step_type_registry, (name, version)) &&
        throw(DuplicateRegistrationError("step type \"$name\" version $version is already registered"))
    step_type_registry[(name, version)] = st
    return st
end

"""
    step_type_versions(name) -> Vector{Int}

The registered versions of step type `name`, ascending (empty if none).
"""
step_type_versions(name::AbstractString) = sort!(Int[v for (n, v) in keys(step_type_registry) if n == name])

"""
    latest_step_version(name) -> Int

The highest registered version of `name`. Throws `ArgumentError` if `name` is not registered.
"""
function latest_step_version(name::AbstractString)
    vs = step_type_versions(name)
    isempty(vs) && throw(ArgumentError("step type \"$name\" is not registered"))
    return last(vs)
end

"""
    get_step_type(name, version) -> StepType

Look up a registered step type. Throws `ArgumentError`, naming the available versions, if there is none.
"""
function get_step_type(name::AbstractString, version::Integer)
    st = get(step_type_registry, (String(name), Int(version)), nothing)
    isnothing(st) || return st
    vs = step_type_versions(name)
    isempty(vs) && throw(ArgumentError("step type \"$name\" is not registered"))
    throw(ArgumentError("step type \"$name\" has no version $version (registered: $(join(vs, ", ")))"))
end
