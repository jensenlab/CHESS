"""
Add entries to a CHESS library from structured fields, without writing TOML by hand.

An addition is described by a *spec*, a dictionary with a `kind` of `"strain"`, `"reagent"` or `"product"`.
[`preview`](@ref) writes the files into a copy of the library, checks it and returns the summary to confirm with a
token. [`publish`](@ref) takes that token and merges the same files into the library.
"""
module CHESSAuthoring

using Dates, JSON, Pkg, SHA, TOML

export AuthoringError, preview, publish, search, check, collisions, build_catalog, create_library

"An addition that cannot be made; `problems` lists why."
struct AuthoringError <: Exception
    problems::Vector{String}
end
AuthoringError(problem::AbstractString) = AuthoringError([String(problem)])
Base.showerror(io::IO, e::AuthoringError) = print(io, "cannot add the entry:\n  ", join(e.problems, "\n  "))

include("toml.jl")
include("specs.jl")
include("library.jl")
include("publish.jl")
include("template.jl")

end # module
