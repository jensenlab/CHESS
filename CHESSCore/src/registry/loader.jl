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
    entry = parse_entry(E,name,r)
    entry isa E || throw(ArgumentError("parse_entry for $E returned a $(typeof(entry))"))
    _check_unused(r)
    try
        validate(entry)
    catch e
        e isa ArgumentError || rethrow()
        throw(RegistryLoadError(file,String[],nothing,e.msg))
    end
    entry
end

"""
    load_directory(E, dir)

Load every `.toml` file in `dir`, in name order, as entries of type `E` and register them. Returns the
registered entries. Unknown-geometry warnings from fit checks made during validation are not shown.
"""
function load_directory(::Type{E},dir::AbstractString) where {E<:RegistryEntry}
    files = sort!(filter(f -> endswith(f,".toml"),readdir(dir;join=true)))
    # validating a configuration fits its installed products; unknown geometry is expected in a library
    without_geometry_warnings() do
        [register!(load_entry(E,f)) for f in files]
    end
end

"""
    load_library(root)

Load a library: a directory holding one sub-directory per registry (named by
[`registry_directory`](@ref), for example `materials/`), each with one TOML file per entry. Registries
load in the order they were defined, so an entry may refer to entries of an earlier registry. Sub-directories
for registries that are not defined (a package that is not loaded) are skipped, as are registries
with no sub-directory.
"""
function load_library(root::AbstractString)
    isdir(root) || throw(ArgumentError("library directory $root does not exist"))
    for rname in registry_order
        E = entry_type(registries[rname])
        dir = joinpath(root,registry_directory(E))
        isdir(dir) && load_directory(E,dir)
    end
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
        isdir(dir) && load_directory(E,dir)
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
    for (root,dirs,files) in walkdir(dir)
        append!(deps,joinpath.(root,dirs))
        append!(deps,joinpath.(root,files))
    end
    mod = __module__
    quote
        $(map(d -> :(Base.include_dependency($d)),deps)...)
        push!($(_library_dirs)($mod),$dir)
        nothing
    end |> esc
end
