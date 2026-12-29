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
    dependencies::Set{String} # the libraries this one declares as dependencies
end
LoadContext(library::AbstractString;dependencies=Set{String}()) = LoadContext(String(library),
    Dict{Tuple{Symbol,String},String}(),Tuple{Symbol,String}[],Set{String}(dependencies))

const load_context = Base.ScopedValues.ScopedValue{Union{Nothing,LoadContext}}(nothing)

# library => the references its entries made while they loaded
const library_references = Dict{String,Set{@NamedTuple{from::Tuple{Symbol,String},to::Tuple{Symbol,String}}}}()

"""
    entry_warnings(entry)

Problems of `entry` that do not stop it loading, as texts: a field a new entry must have and this one lacks.
[`check_library`](@ref) reports them as warnings. Defaults to none; an entry type extends it.
"""
entry_warnings(::RegistryEntry) = String[]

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
[`content_hash`](@ref) within one library, and every field the same between two libraries. Two libraries that
define one name differently both load, and the registry holds each as `library/name` ([`lookup_entry`](@ref)).
Two definitions of one name within a library throw [`DuplicateEntryError`](@ref), which names both origins.
Returns the registered entry.
"""
function register!(entry::E) where {E<:RegistryEntry}
    reg = registry(E)
    validate(entry)
    context = load_context[]
    library = context === nothing ? "session" : context.library
    file = context === nothing ? "" : get(context.pending,(reg.name,entry.name),"")
    name = entry.name
    definitions = get(reg.definitions,name,nothing)
    if definitions === nothing
        reg.entries[name] = entry
        reg.definitions[name] = Dict(library => entry)
        reg.files[(library,name)] = file
        on_register(entry)
        return entry
    end
    own = get(definitions,library,nothing)
    if own !== nothing
        content_hash(own) == content_hash(entry) || _duplicate(reg,library,file,own,library,file,entry)
        return _group_entry(reg,name,library)
    end
    reg.files[(library,name)] = file
    definitions[library] = entry
    # an entry with the same definition as one already loaded joins it
    for (other,definition) in definitions
        other == library && continue
        if _definition(definition) == _definition(entry)
            return _group_entry(reg,name,library)
        end
    end
    # a differing definition: every definition is held as library/name
    if haskey(reg.entries,name)
        first_entry = pop!(reg.entries,name)
        groups = _definition_groups(definitions,exclude=library)
        reg.entries[_qualified(first(first(groups)),name)] = first_entry
    end
    reg.entries[_qualified(library,name)] = entry
    on_register(entry)
    entry
end

_qualified(library,name) = string(library,"/",name)

# The libraries of `definitions` grouped by definition, each group's libraries sorted, the groups ordered by
# their first library.
function _definition_groups(definitions;exclude=nothing)
    groups = Dict{String,Vector{String}}()
    for (lib,d) in definitions
        lib == exclude && continue
        push!(get!(() -> String[],groups,_definition(d)),lib)
    end
    sort!([sort!(g) for g in values(groups)];by=first)
end

# The registered entry that stands for the definition `library` made of `name`.
function _group_entry(reg::Registry,name::AbstractString,library::AbstractString)
    haskey(reg.entries,name) && return reg.entries[name]
    definitions = reg.definitions[name]
    mine = _definition(definitions[library])
    for (lib,d) in definitions
        _definition(d) == mine && haskey(reg.entries,_qualified(lib,name)) && return reg.entries[_qualified(lib,name)]
    end
    error("no registered entry for $(reg.name) \"$name\" of $library")
end

_duplicate(reg,old_library,old_file,old,new_library,new_file,new) = throw(DuplicateEntryError(reg.name,new.name,
    content_hash(old),content_hash(new),_origin_text(old_library,old_file),_origin_text(new_library,new_file)))

# The library and name of `library/name`, or nothing for a short name.
function _split_qualified(name::AbstractString)
    i = findfirst('/',name)
    i === nothing ? nothing : (String(name[1:prevind(name,i)]),String(name[nextind(name,i):end]))
end

# The qualified names of the distinct definitions of `name`, one per group of libraries.
_candidates(reg::Registry,name::AbstractString) =
    sort!([_qualified(g[1],name) for g in _definition_groups(reg.definitions[name])])

"""
    entry_origins(E, name)

The libraries that define the entry of type `E` named `name`, sorted. `name` is a short name, which gives the
libraries of every definition, or `library/name`, which gives the libraries that define the same as `library`.
Empty when no entry has that name.
"""
function entry_origins(::Type{E},name::AbstractString) where {E<:RegistryEntry}
    reg = registry(E)
    q = _split_qualified(name)
    if q === nothing
        haskey(reg.definitions,name) ? sort!(collect(keys(reg.definitions[name]))) : String[]
    else
        library,short = q
        definitions = get(reg.definitions,short,nothing)
        (definitions === nothing || !haskey(definitions,library)) && return String[]
        mine = _definition(definitions[library])
        sort!([lib for (lib,d) in definitions if _definition(d) == mine])
    end
end

"""
    lookup_entry(E, name)

The entry of type `E` registered as `name`. `name` is a short name, or `library/name` for the definition of
`library`. Throws [`UnknownEntryError`](@ref) if there is none.

When libraries define a short name differently, an entry read from a data file resolves it to the definition of its
own library, else of a library it declares as a dependency. Any other use of the short name throws
[`AmbiguousEntryError`](@ref), which lists the `library/name` forms.
"""
function lookup_entry(::Type{E},name::AbstractString) where {E<:RegistryEntry}
    reg = registry(E)
    name = String(name)
    q = _split_qualified(name)
    short = q === nothing ? name : q[2]
    _resolve_reference(reg.name,short,q === nothing ? nothing : q[1])
    definitions = get(reg.definitions,short,nothing)
    if q !== nothing
        (definitions === nothing || !haskey(definitions,q[1])) &&
            throw(UnknownEntryError(reg.name,name,sort!(collect(keys(reg.entries)))))
        return _group_entry(reg,short,q[1])
    end
    definitions === nothing && throw(UnknownEntryError(reg.name,name,collect(keys(reg.entries))))
    haskey(reg.entries,name) && return reg.entries[name]
    context = load_context[]
    if context !== nothing
        haskey(definitions,context.library) && return _group_entry(reg,name,context.library)
        near = sort!([lib for lib in keys(definitions) if lib in context.dependencies])
        groups = unique(_definition(definitions[lib]) for lib in near)
        length(groups) == 1 && return _group_entry(reg,name,first(near))
    end
    throw(AmbiguousEntryError(reg.name,name,_candidates(reg,name)))
end

"""
    registered_name(E, name)

The name the registry of `E` holds the entry of `name` (a short name or `library/name`) under: the short name when
one library or several agreeing ones define it, else the `library/name` of the first library that defines it.
Throws like [`lookup_entry`](@ref).
"""
function registered_name(::Type{E},name::AbstractString) where {E<:RegistryEntry}
    reg = registry(E)
    found = lookup_entry(E,name)
    for (key,e) in reg.entries
        e === found && return key
    end
    String(name)
end

"""
    has_entry(E, name)

Whether `name` (a short name or `library/name`) names an entry of type `E`, including a short name that several
libraries define differently.
"""
function has_entry(::Type{E},name::AbstractString) where {E<:RegistryEntry}
    reg = registry(E)
    q = _split_qualified(name)
    q === nothing ? haskey(reg.definitions,String(name)) :
        haskey(get(reg.definitions,q[2],Dict{String,E}()),q[1])
end

# During a library load, read the referenced file first if it is still pending, and record the reference.
function _resolve_reference(rname::Symbol,name::String,library=nothing)
    context = load_context[]
    (context === nothing || isempty(context.stack)) && return nothing
    from = context.stack[end]
    push!(get!(valtype(library_references),library_references,context.library),(from = from,to = (rname,name)))
    (library === nothing || library == context.library) && haskey(context.pending,(rname,name)) &&
        _load_pending!(context,(rname,name))
    nothing
end

"""
    entries(E)

The entries registered for entry type `E`, sorted by name.
"""
entries(::Type{E}) where {E<:RegistryEntry} = [e for (_,e) in sort!(collect(registry(E).entries);by=first)]
