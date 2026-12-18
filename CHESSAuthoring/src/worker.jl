# Runs in a fresh Julia process, in an environment of its own: loads the library under test and writes what it
# holds, and with "check" also what check_library says, to a JSON file.
#
#   julia worker.jl ENVIRONMENT LIBRARY_NAME OUTPUT.json index|check PACKAGE_DIR...

using Pkg

environment, library, output, mode = ARGS[1:4]
packages = ARGS[5:end]

Pkg.activate(environment; io=devnull)
isfile(joinpath(environment, "Manifest.toml")) || Pkg.develop([PackageSpec(path=p) for p in packages]; io=devnull)

using CHESSCore
@eval using $(Symbol(library))
any(p -> basename(p) == "PourfectoCore", packages) && @eval using PourfectoCore

include("index.jl")

function collision_text(r)
    if r.kind === :same_name
        "$(r.registry) \"$(r.name)\" is defined by $(join(r.libraries, ", ")), " * (r.identical ? "alike" : "differently")
    else
        "$(join(r.entries, " and ")) share $(r.reason)"
    end
end

result = Dict{String,Any}("entries" => index_entries())
if mode == "check"
    result["problem"] = try
        CHESSCore.check_library(getfield(Main, Symbol(library)))
        nothing
    catch e
        e isa ArgumentError || rethrow()
        e.msg
    end
end
if mode == "check"
    warnings = String[]
    for (rname, reg) in CHESSCore.registries, (n, definitions) in reg.definitions
        haskey(definitions, library) || continue
        CHESSCore.in_library(library) do
            for w in CHESSCore.entry_warnings(definitions[library])
                push!(warnings, "$rname \"$n\" $w")
            end
        end
    end
    result["warnings"] = warnings
    result["collisions"] = [collision_text(r) for r in CHESSCore.collision_report(library=library)]
end
write(output, to_json(result))
