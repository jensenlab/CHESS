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
    DuplicateEntryError(registry, name, existing_hash, new_hash)

An entry named `name` is already registered in `registry` with different content. Entries are never
edited in place; a changed specification needs a new name.
"""
struct DuplicateEntryError <: Exception
    registry::Symbol
    name::String
    existing_hash::String
    new_hash::String
end

function Base.showerror(io::IO,e::DuplicateEntryError)
    print(io,"Duplicate Entry Error: ",e.registry," entry \"",e.name,"\" is already registered with different content (hash ",
        first(e.existing_hash,12)," vs ",first(e.new_hash,12),"). Registered entries are never edited in place; give the changed entry a new name.")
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
