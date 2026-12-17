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

include("index.jl")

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
write(output, to_json(result))
