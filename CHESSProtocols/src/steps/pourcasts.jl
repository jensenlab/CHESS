# In-memory scheduling results (Pourcasts) that a `pourcast` step reads by name.

"""
    pourcast_transfers(cast) -> Vector{<:NamedTuple}

The transfers of a scheduling result as named tuples `(source, destination, quantity)`, in the order they
are performed. `source` and `destination` are well [`LocRef`](@ref)s whose role is the name of the labware,
and `quantity` is a quantity in the unit the scheduler plans in.

The package that defines a scheduling result type adds the method for it; `Pourfecto` does so for its
`Pourcast` when `CHESSProtocols` is loaded. A type without a method raises a [`StepError`](@ref).
"""
pourcast_transfers(cast) = throw(StepError("no transfers can be read from a $(typeof(cast)); load the package that defines it"))

const POURCASTS = Dict{String,Any}()

"""
    register_pourcast!(name, cast)

Make the in-memory scheduling result `cast` available to `pourcast` steps whose `cast` parameter is `name`.
A name that is already registered is replaced.
"""
function register_pourcast!(name::AbstractString, cast)
    POURCASTS[String(name)] = cast
    return cast
end

"""
    clear_pourcasts!()

Remove every registered scheduling result.
"""
clear_pourcasts!() = (empty!(POURCASTS); nothing)

function _registered_pourcast(name::AbstractString)
    haskey(POURCASTS, name) || throw(StepError("no pourcast named \"$name\" is registered (register_pourcast!)"))
    return POURCASTS[name]
end

"""
    pourcast_steps(cast, roles; id_prefix = "pour") -> Vector{Step}

The `pourcast` steps for a scheduling result that uses several instrument configurations: one step per
configuration and, where a configuration needs more than one deck layout, one per layout. `roles` maps each
role name to the location that `cast` was solved for, so that its labware can be referred to by role.

Each step names the handler role, loads the labware onto its deck positions, lists the transfers of that
layout and returns the labware afterwards. Each loading item has a `slot`, the deck position of the labware, so
that `render_protocol` can draw the deck with the layout of the handler. The package that defines a scheduling result type adds the method
for it; `Pourfecto` does so for its `Pourcast` when `CHESSProtocols` is loaded.
"""
function pourcast_steps end
