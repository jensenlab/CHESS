"""
    load_entry(E, file)

Read the entry of type `E` from the TOML `file` without registering it. The entry's name is the file's
name without `.toml`. Throws [`RegistryLoadError`](@ref) naming the file, table path and field of the
first problem.
"""
function load_entry(::Type{E},file::AbstractString) where {E<:RegistryEntry}
    file = String(file)
    isfile(file) || throw(RegistryLoadError(file,String[],nothing,"cannot read file: it does not exist"))
    table = try
        TOML.parsefile(file)
    catch e
        e isa TOML.ParserError || rethrow()
        throw(RegistryLoadError(file,String[],nothing,"invalid TOML: "*sprint(showerror,e)))
    end
    name = first(splitext(basename(file)))
    r = Fields(file,table)
    if haskey(table,"name")
        read_string(r,"name") == name || fail(r,"name","must equal the file name \"$name\" (or be omitted)")
    end
    _apply_family(registry_name(E),r)
    entry = try
        parsed = parse_entry(E,name,r)
        parsed isa E || error("parse_entry for $E returned a $(typeof(parsed))")
        _check_unused(r)
        validate(parsed)
        parsed
    catch e
        e isa Union{ArgumentError,UnknownEntryError} || rethrow()
        throw(RegistryLoadError(file,String[],nothing,e isa ArgumentError ? e.msg : sprint(showerror,e)))
    end
    entry
end

"""
    library_schema_version

The version of the library data format this CHESSCore reads. A library states its own as `library_schema` in
its `Project.toml`.
"""
const library_schema_version = 1

# The name and schema version in the `Project.toml` beside the library directory `root`.
function _library_project(root::AbstractString)
    file = joinpath(dirname(rstrip(abspath(root),'/')),"Project.toml")
    isfile(file) ? TOML.parsefile(file) : Dict{String,Any}()
end

_library_name(root::AbstractString) = get(_library_project(root),"name",abspath(root))

function _check_schema(root::AbstractString,library::AbstractString)
    v = get(_library_project(root),"library_schema",library_schema_version)
    v isa Integer || throw(ArgumentError("library $library: library_schema in Project.toml must be an integer"))
    v <= library_schema_version || throw(ArgumentError(
        "library $library uses data schema $v, and this CHESSCore reads schema $library_schema_version; update CHESS"))
    nothing
end

# Read the pending file of `key` and register its entry.
function _load_pending!(context::LoadContext,key::Tuple{Symbol,String})
    file = context.pending[key]
    if key in context.stack
        cycle = [context.stack[findfirst(==(key),context.stack):end]; key]
        throw(RegistryLoadError(file,String[],nothing,"reference cycle: "*join(("$r \"$n\"" for (r,n) in cycle)," -> ")))
    end
    push!(context.stack,key)
    try
        register!(load_entry(entry_type(registry(key[1])),file))
        delete!(context.pending,key)
    finally
        pop!(context.stack)
    end
    nothing
end

"""
    LoadedLibrary(name, version, hash)

A library loaded in this session. `version` is the `version` in the library's `Project.toml` (`nothing` if it
has none) and `hash` is the SHA-256 of the files of its data directory, so two sessions that load the same
data agree on it. See [`loaded_libraries`](@ref).
"""
struct LoadedLibrary
    name::String
    version::Union{Nothing,VersionNumber}
    hash::String
end

const _loaded_libraries = Dict{String,LoadedLibrary}()

"""
    loaded_libraries()

The libraries loaded in this session, sorted by name. `CHESSDatabase` logs them when it writes.
"""
loaded_libraries() = sort!(collect(values(_loaded_libraries));by = l -> l.name)

# The hash of every file under the library data directory `root`: relative paths and contents, in path order.
function _library_hash(root::AbstractString)
    files = String[]
    for (dir,_,names) in walkdir(root)
        append!(files,joinpath.(dir,names))
    end
    ctx = SHA.SHA256_CTX()
    for file in sort!(files)
        SHA.update!(ctx,codeunits(relpath(file,root)))
        SHA.update!(ctx,UInt8[0])
        SHA.update!(ctx,read(file))
        SHA.update!(ctx,UInt8[0])
    end
    bytes2hex(SHA.digest!(ctx))
end

function _record_library(library::AbstractString,root::AbstractString)
    v = get(_library_project(root),"version",nothing)
    version = v isa AbstractString ? tryparse(VersionNumber,v) : nothing
    _loaded_libraries[String(library)] = LoadedLibrary(String(library),version,_library_hash(root))
    nothing
end

# library => the libraries its Project.toml declares as dependencies
const _library_dependencies = Dict{String,Set{String}}()

"""
    library_depends_on(library, other)

Whether the loaded library `library` declares `other` as a dependency, directly or through another library.
"""
function library_depends_on(library::AbstractString,other::AbstractString)
    seen = Set{String}()
    todo = String[library]
    while !isempty(todo)
        l = pop!(todo)
        l in seen && continue
        push!(seen,l)
        for d in get(_library_dependencies,l,Set{String}())
            d == other && return true
            push!(todo,d)
        end
    end
    false
end

"""
    in_library(f, library)

Run `f()` as the library `library` reads its own entries: a short name that libraries define differently
resolves to the definition of `library`, else of one it depends on.
"""
in_library(f,library::AbstractString) = Base.ScopedValues.with(f,load_context =>
    LoadContext(library;dependencies=get(_library_dependencies,String(library),Set{String}())))

# Load the data directories `dirs` (pairs of entry type and directory) of one library. Every file is known
# before the first is read, so an entry may refer to any other entry of the library.
function _load_directories(library::AbstractString,dirs;record::Bool=true)
    deps = isempty(dirs) ? String[] : String.(keys(get(_library_project(dirname(first(dirs)[2])),"deps",Dict())))
    context = LoadContext(library;dependencies=deps)
    _library_dependencies[String(library)] = Set{String}(deps)
    order = Tuple{Symbol,String}[]
    record && foreach(root -> _record_library(library,root),unique(dirname(dir) for (_,dir) in dirs))
    for (E,dir) in dirs
        _check_schema(dirname(dir),library)
        for file in sort!(filter(f -> endswith(f,".toml"),readdir(dir;join=true)))
            key = (registry_name(E),String(first(splitext(basename(file)))))
            context.pending[key] = file
            push!(order,key)
        end
    end
    # validating a configuration fits its installed products; unknown geometry is expected in a library
    without_geometry_warnings() do
        Base.ScopedValues.with(load_context => context) do
            for key in order
                haskey(context.pending,key) && _load_pending!(context,key)
            end
        end
    end
    [_group_entry(registry(r),n,library) for (r,n) in order]
end

"""
    load_directory(E, dir; library)

Load every `.toml` file in `dir` as entries of type `E` and register them. Returns the registered entries, in
file name order. `library` is recorded as their origin; by default it is the name in the `Project.toml` of the
package holding the library directory. Unknown-geometry warnings from fit checks made during validation are not
shown. The library is not recorded in [`loaded_libraries`](@ref): `dir` need not be part of a library
directory, and the library hash covers every file next to it.
"""
function load_directory(::Type{E},dir::AbstractString;library::AbstractString=_library_name(dirname(dir))) where {E<:RegistryEntry}
    Vector{E}(_load_directories(library,[(E,String(dir))];record=false))
end

"""
    load_library(root; library)

Load a library: a directory holding one sub-directory per registry (named by
[`registry_directory`](@ref), for example `materials/`), each with one TOML file per entry. References are
resolved across the whole library, so file names and load order do not matter; a missing reference or a cycle of
references is an error naming the file. Entries may also refer to libraries loaded earlier. Sub-directories for
registries that are not defined (a package that is not loaded) are skipped, as are registries with no
sub-directory.
"""
function load_library(root::AbstractString;library::AbstractString=_library_name(root))
    isdir(root) || throw(ArgumentError("library directory $root does not exist"))
    dirs = Tuple{DataType,String}[]
    for rname in registry_order
        E = entry_type(registries[rname])
        dir = joinpath(root,registry_directory(E))
        isdir(dir) && push!(dirs,(E,dir))
    end
    _load_directories(library,dirs)
    nothing
end

"""
    load_registered_libraries(E)

Load the data directory of the registry of `E` from every registered lab module's library. A package that
defines a registry after the lab module registered (so the module's library load skipped it) calls this
from its `__init__` once the registry is defined.
"""
function load_registered_libraries(::Type{E}) where {E<:RegistryEntry}
    for m in labmodules, root in _library_dirs(m)
        dir = joinpath(root,registry_directory(E))
        isdir(dir) && load_directory(E,dir;library=string(nameof(m)))
    end
    nothing
end

# Each lab module keeps the library directories it declares in its own constant, like `_chemprops`;
# `register_lab` reads them.
function _library_dirs(m::Module)
    name = Symbol("#JLIMS_library_dirs")
    if isdefined(m,name)
        getproperty(m,name)
    else
        Core.eval(m,:(const $name = String[]))
    end
end

# `register_lab` reads the tables a lab module keeps in hidden constants and creates one that is missing, which is an
# error while another package precompiles and loads the module as a dependency (the module is closed). A library of data
# files only, one that defines no reagents or attributes of its own, would have none, so the macro creates them all.
function _declare_lab_tables(m::Module)
    _chemprops(m); _dissolutions(m); _reagent_products(m); _attributekinds(m); _readkinds(m); _stockrecipes(m)
    nothing
end

"""
    @library_data relative_path

Declare, in a lab module, the library directory at `relative_path` (relative to the file containing the
macro call). [`register_lab`](@ref) loads it with [`load_library`](@ref). The directory and every file in
it are declared as precompile dependencies of the module, so editing, adding or removing a data file
recompiles the module.

```julia
module MyLab
using CHESSCore
CHESSCore.@library_data "../library"
function __init__()
    CHESSCore.register_lab(MyLab)
end
end
```
"""
macro library_data(relative_path)
    relative_path isa AbstractString || throw(ArgumentError("@library_data takes a literal path string"))
    dir = normpath(joinpath(dirname(String(__source__.file)),relative_path))
    isdir(dir) || throw(ArgumentError("@library_data: $dir does not exist"))
    deps = String[dir]
    project = joinpath(dirname(rstrip(dir,'/')),"Project.toml")
    isfile(project) && push!(deps,project)
    for (root,dirs,files) in walkdir(dir)
        append!(deps,joinpath.(root,dirs))
        append!(deps,joinpath.(root,files))
    end
    mod = __module__
    quote
        $(map(d -> :(Base.include_dependency($d)),deps)...)
        push!($(_library_dirs)($mod),$dir)
        $(_declare_lab_tables)($mod)
        nothing
    end |> esc
end
