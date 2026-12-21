# The names a library holds, as "directory/name", from its file paths.
_data_names(paths) = Set(String(first(splitext(p))) for p in paths if endswith(p,".toml"))

function _current_names(root::AbstractString)
    paths = String[]
    for dir in readdir(root), file in (isdir(joinpath(root,dir)) ? readdir(joinpath(root,dir)) : String[])
        push!(paths,dir*"/"*file)
    end
    _data_names(paths)
end

# The version and names of the library of the package at `package` as committed at the git ref `ref`.
function _released_names(package::AbstractString,ref::AbstractString)
    git(args) = read(Cmd(`git -c core.quotePath=false $args`;dir=package),String)
    project = TOML.parse(git(["show","$ref:./Project.toml"]))
    paths = split(git(["ls-tree","-r","--name-only",ref,"--","library"]),'\n';keepempty=false)
    (version = VersionNumber(project["version"]),names = _data_names(chopprefix.(paths,"library/")))
end

# The release tags of a library, as the registry's tooling writes them for a package in a subdirectory.
function _release_tags(package::AbstractString,library::AbstractString)
    success(Cmd(`git rev-parse --git-dir`;dir=package)) || return String[]
    String.(split(read(Cmd(`git tag --list $(library*"-v*")`;dir=package),String),'\n';keepempty=false))
end

# How the entries of `library` stand against the libraries it depends on: the problems found, and the names
# those libraries define, as "directory/name".
function _interop_problems(library::AbstractString)
    problems = String[]
    inherited = Set{String}()
    for (rname,reg) in registries, (n,definitions) in reg.definitions
        n_own = get(definitions,library,nothing)
        for (other,entry) in definitions
            (other != library && library_depends_on(library,other)) || continue
            push!(inherited,registry_directory(entry_type(reg))*"/"*n)
            if n_own !== nothing && _definition(n_own) != _definition(entry)
                push!(problems,"$rname \"$n\" differs from the entry of $other; use that entry, or give this one a name of its own")
            end
        end
        if n_own !== nothing
            occursin('/',n) && push!(problems,"$rname \"$n\" has a name containing \"/\"")
            in_library(library) do
                foreach(w -> @warn("$library: $rname \"$n\" $w"),entry_warnings(n_own))
            end
        end
    end
    problems,inherited
end

"""
    check_library(lib::Module; releases)

Validate the loaded library `lib` before a release, throwing `ArgumentError` with every problem:

- `Project.toml` states a `library_schema`;
- its entries refer only to entries of itself, `CHESSCore` and the dependencies its `Project.toml` declares;
- no entry of an earlier release of the same major version has been removed;
- no name removed in an earlier release is used again;
- every recipe's template adds each ingredient and names only ingredients ([`recipe_problems`](@ref));
- no entry differs from the entry of the same name in a library it depends on;
- no entry name contains `/`, which would read as `library/name`.

An entry of an earlier release of the same major version may be removed when a library it depends on defines the
same name, and a name removed in an earlier release may then be defined by that library. A field a new entry must
have and an existing entry lacks (see [`entry_warnings`](@ref)) is a warning.

Loading `lib` has already checked that every reference resolves and that no references form a cycle.
`releases` lists the git refs of earlier releases; by default the tags named `<library>-v<version>`.
"""
function check_library(lib::Module;releases=nothing)
    library = string(nameof(lib))
    lib in labmodules || throw(ArgumentError("$library is not a registered lab library"))
    package = pkgdir(lib)
    package === nothing && throw(ArgumentError("$library is not a package, so it cannot be released"))
    project = TOML.parsefile(joinpath(package,"Project.toml"))
    problems = String[]
    haskey(project,"library_schema") || push!(problems,"Project.toml has no library_schema")

    allowed = Set([library,"CHESSCore",keys(get(project,"deps",Dict()))...])
    references = Set(get(library_references,library,valtype(library_references)()))
    # parents are names, checked after loading rather than looked up
    for E in (Construct,StrainEntry), (n,definitions) in registry(E).definitions
        haskey(definitions,library) || continue
        parent = definitions[library].parent
        ismissing(parent) || push!(references,(from = (registry_name(E),n),to = (registry_name(E),parent)))
    end
    for (from,to) in references
        origins = entry_origins(entry_type(registry(to[1])),to[2])
        isempty(origins) || !isdisjoint(origins,allowed) || push!(problems,
            "$(from[1]) \"$(from[2])\" refers to $(to[1]) \"$(to[2])\" of $(join(origins,", ")), which is not a declared dependency")
    end

    for (n,definitions) in registry(RecipeEntry).definitions
        haskey(definitions,library) || continue
        foreach(p -> push!(problems,"recipe \"$n\": $p"),recipe_problems(definitions[library]))
    end

    interop,inherited = _interop_problems(library)
    append!(problems,interop)

    names = Set{String}()
    for root in _library_dirs(lib)
        union!(names,_current_names(root))
        for dir in readdir(root)
            isdir(joinpath(root,dir)) && !any(r -> registry_directory(entry_type(r)) == dir,values(registries)) &&
                @warn "check_library: $library/$dir was not checked; load the package that defines its registry"
        end
    end
    refs = releases === nothing ? _release_tags(package,library) : releases
    released = sort!([_released_names(package,ref) for ref in refs];by = r -> r.version)
    major = VersionNumber(project["version"]).major
    removed = Set{String}()
    seen = Set{String}()
    for r in released
        union!(removed,setdiff(seen,r.names))
        union!(seen,r.names)
        r.version.major == major && foreach(n -> push!(problems,"$n was released in $(r.version) and has been removed"),setdiff(r.names,names,inherited))
    end
    foreach(n -> push!(problems,"$n was removed in an earlier release and its name is used again"),setdiff(intersect(removed,names),inherited))

    isempty(problems) || throw(ArgumentError("library $library failed its checks:\n  "*join(sort!(unique(problems)),"\n  ")))
    nothing
end
