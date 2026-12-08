"""
    RegistryEntry

Abstract type of the entries held by registries. An entry is an immutable, validated value with a
`name::String` field, its stable name within its registry. A package defines a registry by subtyping
`RegistryEntry` and extending these functions for its type `E`:

- `CHESSCore.registry_name(::Type{E})::Symbol` (required): the registry's name.
- `CHESSCore.parse_entry(::Type{E}, name, fields)` (required): build an entry from the table of a data
  file, read through the helpers `read_string`, `read_quantity`, `read_group`, `read_table`,
  `read_reference` and `fail`.
- `CHESSCore.identity_fields(::Type{E})`: the fields that make up the entry's content hash; defaults to
  every field except `name`.
- `CHESSCore.validate(entry)`: checks the finished entry, throwing `ArgumentError` for an invalid one.
- `CHESSCore.registry_directory(::Type{E})`: the directory name holding the registry's data files in a
  library; defaults to `string(registry_name(E))`.

The registry is created with [`define_registry!`](@ref), which a package other than CHESSCore calls from
its `__init__`.
"""
abstract type RegistryEntry end

# An entry is a named, interned, shared value: deepcopy never duplicates it, so a copied location still holds
# the registered product (compare Attribute and Read kinds).
Base.deepcopy_internal(e::RegistryEntry,::IdDict) = e

# An entry prints as its type and name; its fields are reached through the entry itself.
Base.show(io::IO,e::RegistryEntry) = print(io,nameof(typeof(e)),"(",repr(String(e.name)),")")

"""
    registry_name(E)

The name of the registry whose entries have type `E <: RegistryEntry`.
"""
function registry_name end

"""
    parse_entry(E, name, fields)

Build an entry of type `E` named `name` from the data file table `fields`. Extended by each entry type.
"""
function parse_entry end

"""
    identity_fields(E)

The fields of `E` that enter an entry's [`content_hash`](@ref). Defaults to every field except `name`.
A registry restricts this when some fields do not change what the entry is, as reagent identity ignores
the products a reagent can be bought as.
"""
identity_fields(::Type{E}) where {E<:RegistryEntry} = Tuple(f for f in fieldnames(E) if f !== :name)

"""
    validate(entry)

Check an entry after it is built, throwing `ArgumentError` with the reason if it is invalid. Called when
an entry is registered or loaded.
"""
validate(::RegistryEntry) = nothing

"""
    registry_directory(E)

The directory name, inside a library, that holds the data files of the registry of `E`.
"""
registry_directory(::Type{E}) where {E<:RegistryEntry} = string(registry_name(E))

name(e::RegistryEntry) = e.name

"""
    Registry{E}

The entries of type `E` registered under their names. Obtain one with [`registry`](@ref).
"""
struct Registry{E<:RegistryEntry}
    name::Symbol
    entries::Dict{String,E} # name => entry
    definitions::Dict{String,Dict{String,E}} # name => library => that library's definition
    files::Dict{Tuple{String,String},String} # (library, name) => data file
end

entry_type(::Registry{E}) where {E} = E

const registries = Dict{Symbol,Registry}()
const registry_order = Symbol[] # definition order; libraries load in this order, so entries can refer to earlier registries

"""
    define_registry!(E)

Create the registry of entry type `E <: RegistryEntry` and return it. Defining a registry that already
exists for the same type returns the existing one. Registries live in CHESSCore's state, which a
dependent package's precompilation does not save, so a package other than CHESSCore calls this (and
[`register_family!`](@ref)) from its `__init__`, before it calls [`register_lab`](@ref).
"""
function define_registry!(::Type{E}) where {E<:RegistryEntry}
    rname = registry_name(E)
    if haskey(registries,rname)
        existing = registries[rname]
        existing isa Registry{E} || throw(ArgumentError("a registry named :$rname is already defined for a different entry type"))
        return existing
    end
    reg = Registry{E}(rname,Dict{String,E}(),Dict{String,Dict{String,E}}(),Dict{Tuple{String,String},String}())
    registries[rname] = reg
    push!(registry_order,rname)
    reg
end

"""
    registry(E)
    registry(name::Symbol)

The [`Registry`](@ref) of entry type `E`, or the registry called `name`.
"""
registry(::Type{E}) where {E<:RegistryEntry} = registry(registry_name(E))
function registry(rname::Symbol)
    haskey(registries,rname) || throw(ArgumentError("no registry named :$rname is defined"))
    registries[rname]
end

# The state of a library load: the files not read yet, so that a reference loads its target first, and the
# entries being read, to report cycles.
struct LoadContext
    library::String
    pending::Dict{Tuple{Symbol,String},String} # (registry, name) => file
    stack::Vector{Tuple{Symbol,String}}
end
LoadContext(library::AbstractString) = LoadContext(String(library),Dict{Tuple{Symbol,String},String}(),Tuple{Symbol,String}[])

const load_context = Base.ScopedValues.ScopedValue{Union{Nothing,LoadContext}}(nothing)

# library => the references its entries made while they loaded
const library_references = Dict{String,Set{@NamedTuple{from::Tuple{Symbol,String},to::Tuple{Symbol,String}}}}()

# Run when an entry is added to its registry, for state derived from it.
on_register(::RegistryEntry) = nothing

# Every field but the name, compared between the definitions of two libraries.
_definition(e::E) where {E<:RegistryEntry} = join(["$f="*canonical(getfield(e,f)) for f in fieldnames(E) if f !== :name],";")

_origin_text(library,file) = isempty(file) ? library : "$library ($file)"

"""
    register!(entry)

Validate `entry` and add it to its registry, recording the library it comes from: the one being loaded, or
`"session"` for an entry registered from code.

Registering a name that is already registered changes nothing when the definitions agree: the same
[`content_hash`](@ref) within one library, and every field the same between two libraries. Otherwise it throws
[`DuplicateEntryError`](@ref), which names both origins. No library takes priority. Returns the registered entry.
"""
function register!(entry::E) where {E<:RegistryEntry}
    reg = registry(E)
    validate(entry)
    context = load_context[]
    library = context === nothing ? "session" : context.library
    file = context === nothing ? "" : get(context.pending,(reg.name,entry.name),"")
    existing = get(reg.entries,entry.name,nothing)
    if existing === nothing
        reg.entries[entry.name] = entry
        reg.definitions[entry.name] = Dict(library => entry)
        reg.files[(library,entry.name)] = file
        on_register(entry)
        return entry
    end
    definitions = get!(() -> Dict{String,E}(),reg.definitions,entry.name)
    own = get(definitions,library,nothing)
    if own !== nothing
        content_hash(own) == content_hash(entry) || _duplicate(reg,library,file,own,library,file,entry)
        return existing
    end
    for (other,definition) in definitions
        _definition(definition) == _definition(entry) ||
            _duplicate(reg,other,get(reg.files,(other,entry.name),""),definition,library,file,entry)
    end
    definitions[library] = entry
    reg.files[(library,entry.name)] = file
    existing
end

_duplicate(reg,old_library,old_file,old,new_library,new_file,new) = throw(DuplicateEntryError(reg.name,new.name,
    content_hash(old),content_hash(new),_origin_text(old_library,old_file),_origin_text(new_library,new_file)))

"""
    entry_origins(E, name)

The libraries that define the entry of type `E` named `name`, sorted. Empty when no entry has that name.
"""
function entry_origins(::Type{E},name::AbstractString) where {E<:RegistryEntry}
    reg = registry(E)
    haskey(reg.entries,name) ? sort!(collect(keys(reg.definitions[name]))) : String[]
end

"""
    lookup_entry(E, name)

The entry of type `E` registered as `name`. Throws [`UnknownEntryError`](@ref) if there is none.
"""
function lookup_entry(::Type{E},name::AbstractString) where {E<:RegistryEntry}
    reg = registry(E)
    _resolve_reference(reg.name,String(name))
    haskey(reg.entries,name) || throw(UnknownEntryError(reg.name,String(name),collect(keys(reg.entries))))
    reg.entries[name]
end

# During a library load, read the referenced file first if it is still pending, and record the reference.
function _resolve_reference(rname::Symbol,name::String)
    context = load_context[]
    (context === nothing || isempty(context.stack)) && return nothing
    from = context.stack[end]
    push!(get!(valtype(library_references),library_references,context.library),(from = from,to = (rname,name)))
    haskey(context.pending,(rname,name)) && _load_pending!(context,(rname,name))
    nothing
end

"""
    entries(E)

The entries registered for entry type `E`, sorted by name.
"""
entries(::Type{E}) where {E<:RegistryEntry} = [e for (_,e) in sort!(collect(registry(E).entries);by=first)]
