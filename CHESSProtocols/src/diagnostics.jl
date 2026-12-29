"""
    Diagnostic(step_id, path, pass, message)

One error found while validating or running a protocol. `step_id` is the ID of the protocol step the
error belongs to; `path` is the chain of step IDs from that step down through composite expansions to
the step where the error arose (`["s3"]` for a top-level step, `["s3", "s3.2"]` for the second step
its expansion produced); `pass` is `:validate`, `:parse`, `:bind`, `:expand`, `:verify` or `:lower`.
"""
struct Diagnostic
    step_id::String
    path::Vector{String}
    pass::Symbol
    message::String
end

function Base.show(io::IO, d::Diagnostic)
    print(io, d.pass, " ", join(d.path, " > "), ": ", d.message)
end

"""
    Diagnostics

The ordered errors collected by [`validate_protocol`](@ref) or [`dry_run`](@ref). Empty means no
errors. Iterable and indexable like a vector of [`Diagnostic`](@ref).
"""
struct Diagnostics
    items::Vector{Diagnostic}
end
Diagnostics() = Diagnostics(Diagnostic[])

Base.length(d::Diagnostics) = length(d.items)
Base.isempty(d::Diagnostics) = isempty(d.items)
Base.iterate(d::Diagnostics, s...) = iterate(d.items, s...)
Base.getindex(d::Diagnostics, i) = d.items[i]
Base.eltype(::Type{Diagnostics}) = Diagnostic

function Base.show(io::IO, ::MIME"text/plain", d::Diagnostics)
    if isempty(d)
        print(io, "Diagnostics: no errors")
    else
        print(io, "Diagnostics: ", length(d), length(d) == 1 ? " error" : " errors")
        for x in d.items
            print(io, "\n  ", x)
        end
    end
end

"""
    report!(diagnostics::Diagnostics, step_id, path, pass, message)
    report!(ctx::StepContext, message)

Record an error. With a [`StepContext`](@ref), the step, path and current pass are filled in. A pass
method may call it several times and return normally; the step then counts as failed for that pass.
"""
function report!(d::Diagnostics, step_id::AbstractString, path::AbstractVector{<:AbstractString},
        pass::Symbol, message::AbstractString)
    push!(d.items, Diagnostic(String(step_id), String.(path), pass, String(message)))
    return d
end

Base.:(==)(a::Diagnostic, b::Diagnostic) = a.step_id == b.step_id && a.path == b.path && a.pass == b.pass && a.message == b.message
Base.:(==)(a::Diagnostics, b::Diagnostics) = a.items == b.items
