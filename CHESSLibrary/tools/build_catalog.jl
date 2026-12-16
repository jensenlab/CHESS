# Build a searchable reference of library data as one self-contained HTML file.
#
#   julia CHESSLibrary/tools/build_catalog.jl -o OUTPUT.html [LIBRARY_DIR ...]
#
# An OUTPUT ending in .js gets only the data, as docs/make.jl uses it for the catalog page of the manual.
#
# CHESSLibrary and PourfectoLibrary of this repository are always loaded. Each LIBRARY_DIR is a further library
# package (the directory holding its Project.toml), such as a checkout of a lab's private library.
#
# A page that includes a library from outside this repository holds private data: the script refuses to write it
# inside a git working tree. Do not commit or publish it.
#
# The packages are loaded into a temporary environment, so the first run takes a few minutes.

using Pkg, TOML

const repo = realpath(joinpath(@__DIR__, "..", ".."))

function usage(message)
    println(stderr, message, "\n\nusage: julia CHESSLibrary/tools/build_catalog.jl -o OUTPUT.html [LIBRARY_DIR ...]")
    exit(1)
end

function parse_args(args)
    output = nothing
    extra = String[]
    i = 1
    while i <= length(args)
        if args[i] in ("-o", "--output")
            i < length(args) || usage("$(args[i]) needs a path")
            output = abspath(expanduser(args[i+1]))
            i += 2
        else
            dir = abspath(expanduser(args[i]))
            isfile(joinpath(dir, "Project.toml")) && isdir(joinpath(dir, "library")) ||
                usage("$(args[i]) is not a library package: it needs a Project.toml and a library/ directory")
            push!(extra, realpath(dir))
            i += 1
        end
    end
    output === nothing && usage("give the output file with -o")
    output, extra
end

# Whether `path` would be inside a git working tree.
function in_git_tree(path)
    dir = dirname(path)
    while !isdir(dir)
        dir = dirname(dir)
    end
    dir = realpath(dir)
    while true
        ispath(joinpath(dir, ".git")) && return true
        parent = dirname(dir)
        parent == dir && return false
        dir = parent
    end
end

const output, extra_libraries = parse_args(ARGS)
isempty(extra_libraries) || !in_git_tree(output) ||
    usage("$output is inside a git working tree, and the page would hold another library's data; choose a path outside it")

const library_dirs = unique(vcat(joinpath.(repo, ["CHESSLibrary", "PourfectoLibrary"]), extra_libraries))
const library_names = [TOML.parsefile(joinpath(dir, "Project.toml"))["name"] for dir in library_dirs]

Pkg.activate(temp=true; io=devnull)
Pkg.develop([PackageSpec(path=p) for p in vcat(joinpath.(repo, ["CHESSCore", "PourfectoCore"]), library_dirs)]; io=devnull)

using CHESSCore
# PourfectoCore defines the registries of the Pourfecto kinds of entry.
using PourfectoCore
for name in library_names
    @eval using $(Symbol(name))
end

include(joinpath(@__DIR__, "catalog", "rows.jl"))

const tables = catalog_tables(Dict(zip(library_names, library_dirs)))
write_catalog(output, tables, library_names)
foreach(t -> println(rpad(t.title, 26), length(t.rows)), tables)
println("\nwrote $output")
