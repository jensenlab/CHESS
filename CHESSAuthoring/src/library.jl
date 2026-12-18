# Loading a library in a process of its own, and the operations that only read it.

const repository = normpath(joinpath(@__DIR__, "..", ".."))

library_name(library) = TOML.parsefile(joinpath(library, "Project.toml"))["name"]

# The packages of this repository that `library` depends on, directly or through one another.
function repository_dependencies(library)
    found = String[]
    queue = [library]
    while !isempty(queue)
        project = TOML.parsefile(joinpath(popfirst!(queue), "Project.toml"))
        for dep in keys(get(project, "deps", Dict()))
            dir = joinpath(repository, dep)
            isfile(joinpath(dir, "Project.toml")) && !(dir in found) && (push!(found, dir); push!(queue, dir))
        end
    end
    sort!(found)
end

# Where the copy of `library` that is loaded lives, with its environment. Kept between runs, so that only the
# library itself is compiled again.
function workspace(library)
    id = "$(library_name(library))-$(bytes2hex(sha256(realpath(library)))[1:8])"
    joinpath(first(DEPOT_PATH), "chess_authoring", id)
end

# The reason in the output of a worker that failed: the first error CHESSCore gave, or the end of the output.
function load_problem(log)
    reason = match(r"caused by: ArgumentError: ([^\n]*)", log)
    reason === nothing && (reason = match(r"ERROR: (?:LoadError: )?(?:InitError: )?([^\n]*)", log))
    reason === nothing ? String.(last(split(rstrip(log), '\n'), 15)) : [String(reason[1])]
end

# Load a copy of the library with `changes` written into it, and return what the worker reports.
function load_copy(library, changes, mode)
    isfile(joinpath(library, "Project.toml")) || throw(AuthoringError("$library is not a library package"))
    space = workspace(library)
    copy, environment = joinpath(space, "library"), joinpath(space, "environment")
    mkpath(space)
    rm(copy; force=true, recursive=true)
    cp(library, copy)
    for c in changes
        mkpath(dirname(joinpath(copy, c.path)))
        write(joinpath(copy, c.path), c.content)
    end
    output = joinpath(space, "result.json")
    rm(output; force=true)
    packages = vcat(repository_dependencies(library), copy)
    command = `$(Base.julia_cmd()) --startup-file=no $(joinpath(@__DIR__, "worker.jl")) $environment $(library_name(library)) $output $mode $packages`
    errors = IOBuffer()
    if !success(pipeline(command; stdout=errors, stderr=errors))
        throw(AuthoringError(vcat("the library does not load:", load_problem(String(take!(errors))))))
    end
    JSON.parsefile(output)
end

# Entries of the private library that lack what a new entry must record.
existing_warnings(entries, library) =
    ["strain $(e["name"]) has no biosafety level" for e in entries
     if e["kind"] == "strains" && e["library"] == library && e["biosafety_level"] === nothing]

"""
    check(library)

Audit the library package at `library`: load it and run `check_library` on it. Returns warnings about entries that
lack what a new entry must record, or throws [`AuthoringError`](@ref).
"""
function check(library)
    result = load_copy(library, FileChange[], "check")
    result["problem"] === nothing || throw(AuthoringError(result["problem"]))
    sort!(existing_warnings(result["entries"], library_name(library)))
end

searchable(e) = lowercase.(string.(filter(!isnothing, vcat(e["name"], get(e, "display_name", nothing),
    get(e, "pubchemid", nothing), get(e, "aliases", []), [p["catalog_number"] for p in get(e, "products", [])]))))

"""
    search(library, terms)

The entries of `library` and the libraries it loads whose name, display name, alias, catalog number or PubChem ID
contains any of `terms`.
"""
function search(library, terms)
    wanted = lowercase.(filter(!isempty, strip.(terms)))
    entries = load_copy(library, FileChange[], "index")["entries"]
    [e for e in entries if any(t -> any(v -> occursin(t, v), searchable(e)), wanted)]
end

# --- duplicates -------------------------------------------------------------------------------------------------

same(a, b) = a !== nothing && b !== nothing && lowercase(strip(string(a))) == lowercase(strip(string(b)))
product_key(p) = (lowercase(get(p, "supplier", "")), p["catalog_number"] === nothing ? nothing : lowercase(p["catalog_number"]))

kind_of_path = Dict("species" => "species", "reagents" => "reagents", "reagent_products" => "reagent_products",
                    "strains" => "strains", "taxa" => "taxa", "constructs" => "constructs")

# Existing entries that look like what `spec` adds.
function duplicates(spec, changes, entries)
    found = String[]
    say(e, why) = push!(found, "$(e["kind"]) \"$(e["name"])\" of $(e["library"]) $why")
    for c in changes
        c.new || continue
        kind = kind_of_path[splitpath(c.path)[2]]
        name = splitext(basename(c.path))[1]
        table = TOML.parse(c.content)
        for e in entries
            e["kind"] == kind || continue
            kind != "reagent_products" && same(e["name"], name) && say(e, "has this name")
            display = get(table, kind == "taxa" ? "scientific_name" : "display_name", nothing)
            same(get(e, "display_name", nothing), display) &&
                (kind != "species" || e["charge"] == table["charge"]) && say(e, "is also called $display")
            pubchem = kind == "reagents" ? get(get(table, "composition", Dict()), "pubchemid", nothing) :
                kind == "species" ? get(table, "pubchemid", nothing) : nothing
            same(get(e, "pubchemid", nothing), pubchem) && say(e, "has PubChem ID $pubchem")
            for a in get(table, "alias", [])
                any(x -> same(x, a["value"]), get(e, "aliases", [])) && say(e, "has the alias $(a["value"])")
            end
        end
    end
    for p in get(spec, "products", [])
        number = get(p, "catalog_number", nothing)
        number === nothing && continue
        key = (lowercase(get(p, "supplier", "")), lowercase(number))
        for e in entries, q in get(e, "products", [])
            product_key(q) == key && say(e, "lists $(p["supplier"]) $number")
        end
    end
    unique!(found)
end
