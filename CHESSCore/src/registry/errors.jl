"""
    RegistryLoadError(file, path, field, message)

A registry data file could not be loaded. `file` is the file read, `path` the TOML table path to the
offending value (empty for the top level), `field` the offending key (or `nothing`), and `message`
says what is wrong.
"""
struct RegistryLoadError <: Exception
    file::String
    path::Vector{String}
    field::Union{String,Nothing}
    message::String
end

function Base.showerror(io::IO,e::RegistryLoadError)
    print(io,"Registry Load Error in ",e.file,": ")
    isempty(e.path) || print(io,"[",join(e.path,"."),"] ")
    e.field === nothing || print(io,e.field,": ")
    print(io,e.message)
    nothing
end

"""
    DuplicateEntryError(registry, name, existing_hash, new_hash, existing_origin, new_origin)

`name` is already defined in `registry` with different content. `existing_origin` and `new_origin` name the
library, and the data file where there is one, of each definition. Entries are never edited in place; a changed
specification needs a new name. The tables a lab module fills from code (attribute kinds, read kinds, stock
recipes and chemical properties) report conflicts with this error too, with empty hashes.
"""
struct DuplicateEntryError <: Exception
    registry::Symbol
    name::String
    existing_hash::String
    new_hash::String
    existing_origin::String
    new_origin::String
end

function Base.showerror(io::IO,e::DuplicateEntryError)
    print(io,"Duplicate Entry Error: ",e.registry," entry \"",e.name,"\" is defined differently by ",e.existing_origin,
        " and by ",e.new_origin)
    isempty(e.existing_hash) || print(io," (hash ",first(e.existing_hash,12)," vs ",first(e.new_hash,12),")")
    print(io,". Registered entries are never edited in place; give the changed entry a new name.")
    nothing
end

"""
    UnknownEntryError(registry, name, known)

No entry named `name` exists in `registry`. `known` lists the registered names.
"""
struct UnknownEntryError <: Exception
    registry::Symbol
    name::String
    known::Vector{String}
end

function Base.showerror(io::IO,e::UnknownEntryError)
    print(io,"Unknown Entry Error: no ",e.registry," entry named \"",e.name,"\"")
    if isempty(e.known)
        print(io," (the registry is empty)")
    else
        print(io,"; registered: ",join(first(sort(e.known),20),", "),length(e.known)>20 ? ", ..." : "")
    end
    nothing
end

"""
    AmbiguousEntryError(registry, name, candidates)

`name` is defined differently by several libraries and was used without saying which. `candidates` lists the
`library/name` forms, any of which can be used in its place.
"""
struct AmbiguousEntryError <: Exception
    registry::Symbol
    name::String
    candidates::Vector{String}
end

function Base.showerror(io::IO,e::AmbiguousEntryError)
    print(io,"Ambiguous Entry Error: ",e.registry," entry \"",e.name,"\" is defined differently by several libraries; use ",
        join(e.candidates," or "))
    nothing
end
