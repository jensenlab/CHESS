"""
    Source

Where a group of registry values comes from. Every value group in an entry names a source; a group
without one is a load error, and a value no source supports is left out of the entry so that it reads as
unknown. The concrete sources are [`DocumentSource`](@ref), [`MeasuredSource`](@ref) and
[`EstimateSource`](@ref).
"""
abstract type Source end

"""
    DocumentSource(document, revision)

Values taken from a published document, such as a vendor specification sheet, at a given revision.
"""
struct DocumentSource <: Source
    document::String
    revision::String
end

"""
    MeasuredSource(by, date)

Values measured by `by` on `date`.
"""
struct MeasuredSource <: Source
    by::String
    date::Dates.Date
end

"""
    EstimateSource(origin)

Values estimated from `origin`, a description of what the estimate rests on.
"""
struct EstimateSource <: Source
    origin::String
end

function Base.show(io::IO,s::DocumentSource)
    print(io,"document ",s.document,isempty(s.revision) ? "" : " (rev. "*s.revision*")")
end
Base.show(io::IO,s::MeasuredSource) = print(io,"measured by ",s.by," on ",s.date)
Base.show(io::IO,s::EstimateSource) = print(io,"estimate from ",s.origin)
